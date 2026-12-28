-- Optional development operations, never part of a migration or CI deployment.
-- Prepare disabled jobs atomically. Requires pg_cron, pg_net and Vault.
-- No job starts until an operator explicitly enables it in Supabase Cron.
begin;
do $setup$
declare
 job bigint;
begin
 if not exists(select from pg_extension where extname='pg_cron')
  or not exists(select from pg_extension where extname='pg_net')
  or not exists(select from pg_extension where extname='supabase_vault') then
  raise exception 'Required scheduler services are unavailable';
 end if;
 if exists(select from cron.job where jobname in ('mosaic-departures','mosaic-files','mosaic-voice')) then
  raise exception 'Existing Mosaic schedule detected. Review it without overwriting jobs.';
 end if;
 if has_table_privilege('authenticated','net.http_request_queue','select')
  or has_table_privilege('anon','net.http_request_queue','select')
  or has_table_privilege('authenticated','vault.decrypted_secrets','select')
  or has_table_privilege('anon','vault.decrypted_secrets','select') then
  raise exception 'Unsafe access to scheduler credentials';
 end if;

 job:=cron.schedule('mosaic-departures','* * * * *','select public.expire_room_disconnects()');
 perform cron.alter_job(job,active:=false);

 job:=cron.schedule('mosaic-files','*/15 * * * *',$task$
  select net.http_post(
   url:='https://axtmeyundmvaunyfxkjt.supabase.co/functions/v1/mosaic-worker',
   headers:=jsonb_build_object('Content-Type','application/json','x-mosaic-worker',decrypted_secret),
   body:='{"task":"cleanup"}'::jsonb,timeout_milliseconds:=30000)
  from vault.decrypted_secrets where name='MOSAIC_WORKER_SECRET'
   and exists(select from mosaic_private.uploads where due<=now()
    and (claimed_until is null or claimed_until<=now()))
 $task$);
 perform cron.alter_job(job,active:=false);

 job:=cron.schedule('mosaic-voice','* * * * *',$task$
  select net.http_post(
   url:='https://axtmeyundmvaunyfxkjt.supabase.co/functions/v1/mosaic-worker',
   headers:=jsonb_build_object('Content-Type','application/json','x-mosaic-worker',decrypted_secret),
   body:='{"task":"revoke"}'::jsonb,timeout_milliseconds:=30000)
  from vault.decrypted_secrets where name='MOSAIC_WORKER_SECRET'
   and exists(select from mosaic_private.voice_leases l where l.job_id is not null
    or not exists(select from auth.sessions s where s.id=l.auth_session and s.user_id=l.user_id
     and (s.not_after is null or s.not_after>now())))
 $task$);
 perform cron.alter_job(job,active:=false);
 if exists(select from cron.job where jobname in ('mosaic-departures','mosaic-files','mosaic-voice') and active)
 then raise exception 'Schedule must remain disabled'; end if;
end $setup$;
commit;
