-- Read-only readiness checks. All columns must return true on the development project.
with app_tables as (
 select schemaname,tablename,rowsecurity, format('%I.%I',schemaname,tablename) as rel
 from pg_tables where schemaname in ('public','mosaic_private')
), functions as (
 select n.nspname,p.oid,p.prosecdef,p.proconfig
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('public','mosaic_private')
)
select
 (select count(*) filter(where schemaname='public')>=28 and count(*) filter(where schemaname='mosaic_private')>=6
  and bool_and(rowsecurity and not has_table_privilege('anon',rel,'select,insert,update,delete'))
  from app_tables) as rls_and_grants,
 (select bool_and(not has_table_privilege('authenticated',rel,'select,insert,update,delete')
  and exists(select from pg_policies p where p.schemaname=t.schemaname and p.tablename=t.tablename
   and p.permissive='RESTRICTIVE' and p.cmd='ALL' and p.roles @> array['authenticated','anon']::name[]))
  from app_tables t where schemaname='mosaic_private') as private_guards,
 (select count(*)=2 and bool_and(not public) from storage.buckets where id in ('avatars','room-files')) as private_buckets,
 (select count(*)=2 from pg_publication_tables where pubname='supabase_realtime'
  and schemaname='public' and tablename in ('room_messages','media_queue')) as publication,
 (select bool_and(not has_function_privilege('anon',oid,'execute') and (not prosecdef or nspname='mosaic_private')
  and coalesce('search_path=""'=any(proconfig),false)) from functions) as function_hygiene,
 (select bool_and(not has_function_privilege('authenticated',sig,'execute')
  and has_function_privilege('service_role',sig,'execute'))
  from unnest(array['public.expire_room_disconnects()','public.disconnect_room(uuid,uuid,uuid)',
   'public.queue_command(uuid,uuid,uuid,bigint,text,bigint)','public.notification_targets(uuid)',
   'public.claim_expired_files()','public.complete_file_cleanup(uuid)',
   'public.voice_revocations()','public.complete_voice_revocation(uuid)']) sig) as worker_isolation;
