"""PostgREST in production, an explicit isolated SQLite option for local QA."""
import json
import sqlite3
from contextlib import contextmanager
from datetime import date, datetime, timezone
from functools import lru_cache

import httpx
from fastapi import HTTPException

from app.config import settings

RUNS = "research_runs"
REPORTS = "research_reports"
PUBLICATIONS = "research_publications"
OPEN = {"running", "queued", "review", "failed"}
MANIFEST = "slug,run_id,name,state,lat,lon,expires_on,published_at"


def now():
    return datetime.now(timezone.utc).isoformat()


def conflict():
    raise HTTPException(409, "Already submitted or changed by another reviewer. Refresh and try again.")


def require_row(row):
    if not row:
        raise HTTPException(404, "Record not found.")
    return row


def supabase_headers(key, token=None):
    headers = {"apikey": key}
    if token or key.startswith("eyJ"):
        headers["Authorization"] = "Bearer " + (token or key)
    return headers


def base_url():
    url = (settings.supabase_url or "").rstrip("/")
    if not url.startswith(("https://", "http://127.0.0.1:", "http://localhost:")):
        raise HTTPException(503, "Configure the backend Supabase URL.")
    return url


class SupabaseStore:
    async def request(self, method, path, **kwargs):
        key = settings.supabase_service_role_key
        if not key:
            raise HTTPException(503, "Configure the backend Supabase service key.")
        headers = {**supabase_headers(key), "Prefer": "return=representation"}
        async with httpx.AsyncClient(timeout=20) as client:
            try:
                response = await client.request(method, base_url() + "/rest/v1/" + path,
                                                headers=headers, **kwargs)
                if response.status_code == 409:
                    conflict()
                response.raise_for_status()
                return response.json()
            except (httpx.HTTPError, ValueError) as exc:
                raise HTTPException(503, "Check the research migration and Supabase connection.") from exc

    async def list(self, table, *, manifest=False, filters=None):
        params = {k: "eq." + v for k, v in (filters or {}).items()}
        params["order"] = "published_at.desc" if table == PUBLICATIONS else "created_at.desc"
        if manifest:
            params["select"] = MANIFEST
        rows = []
        while True:
            batch = await self.request("GET", table, params={**params, "limit": 100, "offset": len(rows)})
            rows.extend(batch)
            if len(batch) < 100:
                return rows

    async def get(self, table, identifier):
        field = "slug" if table == PUBLICATIONS else "id"
        rows = await self.request("GET", table, params={field: "eq." + identifier, "limit": 1})
        return require_row(rows[0] if rows else None)

    async def insert(self, table, row):
        return (await self.request("POST", table, json=row))[0]

    async def save(self, table, row):
        saved = await self.request("PATCH", table, params={"id": "eq." + row["id"],
                                   "version": "eq." + str(row["version"])},
                                   json={**row, "updated_at": now(), "version": row["version"] + 1})
        return saved[0] if saved else conflict()

    async def publish(self, row, publication, actor):
        if not await self.request("POST", "rpc/publish_research",
                                  json={"p_id": row["id"], "p_version": row["version"],
                                        "p_actor": actor, "p_publication": publication}):
            conflict()

    async def reserve(self, bucket, limit):
        return await self.request("POST", "rpc/reserve_research_usage",
                                  json={"p_bucket": bucket, "p_limit": limit})


class LocalStore:
    """Dev and tests only. Keep transactions short, never across network I/O."""
    def __init__(self, filename):
        self.filename = filename
        with self.transaction() as db:
            db.execute("create table if not exists records(kind text, id text, data text, primary key(kind,id))")
            db.execute("create table if not exists usage(bucket text primary key, day text, requests int)")

    @contextmanager
    def transaction(self):
        db = sqlite3.connect(self.filename)
        try:
            with db:
                db.execute("begin immediate")
                yield db
        finally:
            db.close()

    @staticmethod
    def _get(db, table, identifier):
        row = db.execute("select data from records where kind=? and id=?", (table, identifier)).fetchone()
        return json.loads(require_row(row)[0])

    async def get(self, table, identifier):
        with self.transaction() as db:
            return self._get(db, table, identifier)

    async def list(self, table, *, manifest=False, filters=None):
        with self.transaction() as db:
            rows = [json.loads(r[0]) for r in db.execute("select data from records where kind=? order by rowid desc", (table,))]
            rows = [r for r in rows if all(r[k] == v for k, v in (filters or {}).items())]
            return [{k: r[k] for k in MANIFEST.split(",")} for r in rows] if manifest else rows

    async def insert(self, table, row):
        with self.transaction() as db:
            for (value,) in db.execute("select data from records where kind=?", (table,)):
                old = json.loads(value)
                if table == RUNS and old["slug"] == row["slug"] and old["status"] in OPEN:
                    conflict()
                if table == REPORTS and all(old[k] == row[k] for k in ("user_id", "trip_id", "subject", "topic")):
                    conflict()
            row = {"version": 1, "created_at": now(), "updated_at": now(), **row}
            db.execute("insert into records values(?,?,?)", (table, row["id"], json.dumps(row)))
            return row

    def _save(self, db, table, row):
        old = self._get(db, table, row["id"])
        if old["version"] != row["version"]:
            conflict()
        saved = {**row, "version": row["version"] + 1, "updated_at": now()}
        db.execute("update records set data=? where kind=? and id=?", (json.dumps(saved), table, row["id"]))
        return saved

    async def save(self, table, row):
        with self.transaction() as db:
            return self._save(db, table, row)

    async def publish(self, row, publication, actor):
        with self.transaction() as db:
            if self._get(db, RUNS, row["id"])["status"] != "review":
                conflict()
            self._save(db, RUNS, {**row, "status": "published", "data": {**row["data"], "published_by": actor}})
            db.execute("insert or replace into records values(?,?,?)", (
                PUBLICATIONS, row["slug"], json.dumps({**publication, "published_at": now()})))

    async def reserve(self, bucket, limit):
        day = date.today().isoformat()
        with self.transaction() as db:
            row = db.execute("select requests from usage where bucket=? and day=?", (bucket, day)).fetchone()
            count = row[0] if row else 0
            if count >= limit:
                return False
            db.execute("insert or replace into usage values(?,?,?)", (bucket, day, count + 1))
            return True


@lru_cache
def get_store():
    if settings.research_local_db:
        if settings.is_production:
            raise HTTPException(503, "Local research storage is disabled in production.")
        return LocalStore(settings.research_local_db)
    return SupabaseStore()
