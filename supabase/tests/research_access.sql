-- Run only against a disposable database after applying the migrations.
begin;
insert into public.research_runs (id,slug,destination,status,data)
 values ('11111111-1111-1111-1111-111111111111','sample','Sample','review','{}');

set local role service_role;
do $$
declare
  rid uuid := '11111111-1111-1111-1111-111111111111';
  snapshot jsonb := jsonb_build_object('slug','sample','run_id',rid,
    'name','Sample','state','Example','expires_on',current_date+7,'document','{}'::jsonb);
begin
  assert public.reserve_research_usage('test',1);
  assert not public.reserve_research_usage('test',1);
  assert not public.publish_research(rid,2,rid,snapshot);
  assert public.publish_research(rid,1,rid,snapshot);
  assert not public.publish_research(rid,1,rid,snapshot);
  assert (select status='published' from public.research_runs where id=rid);
end $$;

set local role anon;
do $$
begin
  assert (select count(*) = 1 from public.research_publications where slug='sample');
  assert not has_table_privilege(current_user, 'public.research_runs', 'SELECT');
  assert not has_table_privilege(current_user, 'public.research_reports', 'SELECT');
  assert not has_table_privilege(current_user, 'public.research_publications', 'INSERT');
  assert not has_function_privilege(current_user, 'public.publish_research(uuid,int,uuid,jsonb)', 'EXECUTE');
end $$;
reset role;
update public.research_publications set expires_on = current_date where slug='sample';
set local role authenticated;
do $$
begin
  assert (select count(*) = 0 from public.research_publications where slug='sample');
  assert not has_table_privilege(current_user, 'public.research_runs', 'UPDATE');
  assert not has_table_privilege(current_user, 'public.research_reports', 'INSERT');
  assert not has_function_privilege(current_user, 'public.reserve_research_usage(text,int)', 'EXECUTE');
end $$;
rollback;
