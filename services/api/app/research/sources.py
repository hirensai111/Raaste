"""Provider discovery is separate from page retrieval and editorial judgement."""
import asyncio
import ipaddress
import re
import socket
import unicodedata
from html.parser import HTMLParser
from urllib.parse import parse_qsl, urlencode, urljoin, urlsplit, urlunsplit
from urllib.robotparser import RobotFileParser

import httpx

from app.config import settings

AGENT = "RaasteResearch"
MAX_BYTES = 1_500_000


def agent_name() -> str:
    contact = settings.research_contact.strip()
    return f"{AGENT}/1.0 ({contact})" if contact else f"{AGENT}/1.0"


def normalized(text: str) -> str:
    return " ".join(unicodedata.normalize("NFKC", text).casefold().split())


def canonical(url: str) -> str:
    """Only public HTTPS site names, never credentials or custom ports."""
    try:
        p = urlsplit(url)
        if (len(url) > 1500 or p.scheme != "https" or not p.hostname
                or p.port not in (None, 443) or p.username is not None
                or not re.fullmatch(r"[a-z0-9.-]+\.[a-z]{2,}", p.hostname)
                or "\\" in url or any(ord(c) < 32 for c in url)):
            return ""
        query = urlencode([(k, v) for k, v in parse_qsl(p.query, keep_blank_values=True)
                           if not k.lower().startswith("utm_")])
        return urlunsplit(("https", p.hostname, p.path or "/", query, ""))
    except ValueError:
        return ""


def authority(url: str) -> bool:
    host = urlsplit(url).hostname or ""
    trusted = {v.strip().lower() for v in settings.research_trusted_hosts.split(",") if v.strip()}
    return host.endswith((".gov.in", ".nic.in")) or host in trusted


def site(url: str) -> str:
    host = urlsplit(url).hostname or ""
    parts = host.split(".")
    count = 3 if ".".join(parts[-2:]) in {"co.in", "org.in", "gov.in", "nic.in", "co.uk"} else 2
    return ".".join(parts[-count:])


class VisibleText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.skip = 0
        self.chunks = []
        self.hrefs = []

    def handle_starttag(self, tag, attrs):
        if not self.skip and tag == "a" and len(self.hrefs) < 2000:
            href = dict(attrs).get("href")
            if href:
                self.hrefs.append(href)
        if tag in ("script", "style", "template", "noscript", "svg"):
            self.skip += 1

    def handle_endtag(self, tag):
        if tag in ("script", "style", "template", "noscript", "svg") and self.skip:
            self.skip -= 1

    def handle_data(self, data):
        if not self.skip:
            self.chunks.append(data)


async def _download(url: str) -> tuple[int, str, str]:
    # Resolve once. Connect to that exact IP with the original TLS hostname.
    p = urlsplit(url)
    host = p.hostname
    addresses = await asyncio.get_running_loop().getaddrinfo(host, 443, type=socket.SOCK_STREAM)
    ips = [ipaddress.ip_address(row[4][0]) for row in addresses]
    if not ips or any(not ip.is_global or ip.is_multicast or ip.is_reserved
                      or getattr(ip, "ipv4_mapped", None) for ip in ips):
        raise ValueError("Non-public address")
    ip = min(ips, key=lambda i: i.version)
    target = p._replace(netloc=str(ip) if ip.version == 4 else f"[{ip}]").geturl()
    headers = {"Host": host, "User-Agent": agent_name(), "Accept-Encoding": "identity"}
    async with httpx.AsyncClient(timeout=7, trust_env=False) as client:
        async with client.stream("GET", target, headers=headers,
                                 extensions={"sni_hostname": host}) as response:
            if response.is_redirect:
                return response.status_code, "", response.headers.get("location", "")
            if response.status_code != 200:
                return response.status_code, "", ""
            if response.headers.get("Content-Encoding", "identity").lower() != "identity":
                raise ValueError("Encoded body")
            mime = response.headers.get("Content-Type", "").split(";")[0].strip().lower()
            if mime not in {"text/html", "application/xhtml+xml", "text/plain"}:
                raise ValueError("Unsupported page")
            body = bytearray()
            async for chunk in response.aiter_raw():
                if len(body) + len(chunk) > MAX_BYTES:
                    raise ValueError("Page too large")
                body.extend(chunk)
            return 200, body.decode(response.encoding or "utf-8", "replace"), ""


class Pages:
    """One cache per run. No persistence of complete third-party pages."""
    def __init__(self):
        self.semaphore = asyncio.Semaphore(4)
        self.host_locks = {}
        self.pages = {}
        self.links = {}
        self.search_cache = {}
        self.robots = {}

    async def _read(self, url):
        original = url
        for _ in range(3):
            if not url:
                break
            host = urlsplit(url).netloc
            async with self.host_locks.setdefault(host, asyncio.Lock()):
                if host not in self.robots:
                    status, body, _ = await _download(f"https://{host}/robots.txt")
                    if status not in (200, 404, 410):
                        return ""
                    rules = RobotFileParser()
                    rules.parse(body.splitlines())
                    self.robots[host] = rules
                if not self.robots[host].can_fetch(AGENT, url):
                    return ""
                status, body, redirect = await _download(url)
                if status == 200:
                    parser = VisibleText()
                    parser.feed(body)
                    self.links[original] = list(dict.fromkeys(
                        candidate for href in parser.hrefs
                        if (candidate := canonical(urljoin(url, href)))
                    ))
                    return normalized(" ".join(parser.chunks))
                if not redirect:
                    break
                next_url = canonical(urljoin(url, redirect))
                if site(next_url) != site(url) or authority(next_url) != authority(url):
                    break
                url = next_url
        return ""

    async def read(self, url):
        async with self.semaphore:
            if url not in self.pages:
                try:
                    self.pages[url] = await asyncio.wait_for(self._read(url), 18)
                except (ValueError, OSError, httpx.HTTPError, TimeoutError, LookupError):
                    self.pages[url] = ""
            return self.pages[url]


async def places_signal(subject: str, city: str) -> dict:
    """Only retain a check result and place ID, never copy listing content."""
    if not settings.research_check_places or not settings.google_maps_api_key:
        return {}
    try:
        async with httpx.AsyncClient(timeout=10) as client:
            result = await client.post(
                "https://places.googleapis.com/v1/places:searchText",
                headers={"X-Goog-Api-Key": settings.google_maps_api_key,
                         "X-Goog-FieldMask": "places.id,places.businessStatus,places.displayName"},
                json={"textQuery": f"{subject}, {city}, India", "pageSize": 3, "regionCode": "IN"},
            )
            result.raise_for_status()
            options = [p for p in result.json().get("places", [])
                       if normalized(p.get("displayName", {}).get("text", "")) == normalized(subject)]
            if len(options) != 1:
                return {"signal": "Check branch"}
            place = options[0]
            return {"place_id": place["id"], "signal": (
                "Check status" if place.get("businessStatus") != "OPERATIONAL" else "Name matched"
            )}
    except (httpx.HTTPError, ValueError, KeyError):
        return {"signal": "Check unavailable"}
