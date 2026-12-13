-- Drafts and moderation are private to the API. The app reads only published data.
create table public.research_runs (
  id uuid primary key,
  slug text not null,
  destination text not null,
  status text not null check (status in ('queued','running','review','failed','published','discarded')),
  version integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  data jsonb not null
);
create unique index research_one_open_run on public.research_runs(slug)
  where status in ('queued','running','review','failed');
create index research_queue on public.research_runs(status, updated_at);

create table public.research_publications (
  slug text primary key,
  run_id uuid not null references public.research_runs(id),
  name text not null,
  state text not null,
  lat double precision,
  lon double precision,
  expires_on date not null,
  document jsonb not null,
  published_at timestamptz not null default now()
);

create table public.research_reports (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  trip_id uuid not null references public.saved_trips(id) on delete cascade,
  destination text not null,
  subject text not null,
  topic text not null check (topic in ('fare','wait','diet','closure','tip')),
  answer text not null check (length(answer) between 1 and 400),
  status text not null check (status in ('pending','accepted','rejected')),
  version integer not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  reviewer uuid,
  unique(user_id, trip_id, subject, topic)
);

create table public.research_usage (
  bucket text primary key,
  requests integer not null,
  day date not null
);

alter table public.research_runs enable row level security;
alter table public.research_publications enable row level security;
alter table public.research_reports enable row level security;
alter table public.research_usage enable row level security;
revoke all on public.research_runs, public.research_publications, public.research_reports,
  public.research_usage from public, anon, authenticated;
grant select, insert, update on public.research_runs, public.research_publications,
  public.research_reports, public.research_usage to service_role;
grant select on public.research_publications to anon, authenticated;
create policy current_destination_guides on public.research_publications for select
  to anon, authenticated using (expires_on > current_date);

-- Compare-and-swap and replace the complete guide in a single transaction.
create function public.publish_research(p_id uuid, p_version int, p_actor uuid, p_publication jsonb)
returns boolean language plpgsql security invoker set search_path = '' as $$
declare
  current_slug text;
begin
  update public.research_runs
  set status='published', version=version+1, updated_at=now(),
      data=data || jsonb_build_object('published_by',p_actor)
  where id=p_id and version=p_version and status='review'
  returning slug into current_slug;
  if not found then return false; end if;
  if p_publication->>'slug' is distinct from current_slug
     or (p_publication->>'run_id')::uuid is distinct from p_id
     or (p_publication->>'expires_on')::date <= current_date then
    raise exception 'Invalid publication';
  end if;
  insert into public.research_publications(slug,run_id,name,state,lat,lon,expires_on,document)
  values (current_slug, p_id, p_publication->>'name', p_publication->>'state',
          (p_publication->>'lat')::double precision,(p_publication->>'lon')::double precision,
          (p_publication->>'expires_on')::date,p_publication->'document')
  on conflict(slug) do update set
    run_id=excluded.run_id, name=excluded.name, state=excluded.state,
    lat=excluded.lat, lon=excluded.lon, expires_on=excluded.expires_on,
    document=excluded.document, published_at=now();
  return true;
end;
$$;

create function public.reserve_research_usage(p_bucket text, p_limit int)
returns boolean language plpgsql security invoker set search_path = '' as $$
begin
  if p_limit < 1 then return false; end if;
  insert into public.research_usage(bucket, requests, day) values(p_bucket,1,current_date)
  on conflict(bucket) do update set
    requests=case when public.research_usage.day=current_date
      then public.research_usage.requests + 1 else 1 end, day=current_date
  where public.research_usage.day <> current_date or public.research_usage.requests < p_limit;
  return found;
end;
$$;
revoke execute on function public.publish_research(uuid,int,uuid,jsonb),
  public.reserve_research_usage(text,int) from public, anon, authenticated;
grant execute on function public.publish_research(uuid,int,uuid,jsonb),
  public.reserve_research_usage(text,int) to service_role;
