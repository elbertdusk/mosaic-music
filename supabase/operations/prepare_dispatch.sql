-- Optional pg_net integration for development. Both triggers start disabled.
-- Use the same protected Vault binding as prepare_schedules.sql.
begin;
do $guard$
begin
 if not exists(select from pg_extension where extname='pg_net')
  or not exists(select from pg_extension where extname='supabase_vault') then
  raise exception 'Required dispatch services are unavailable';
 end if;
 if has_table_privilege('authenticated','net.http_request_queue','select')
  or has_table_privilege('anon','net.http_request_queue','select')
  or has_table_privilege('authenticated','vault.decrypted_secrets','select')
  or has_table_privilege('anon','vault.decrypted_secrets','select') then
  raise exception 'Unsafe access to worker credentials';
 end if;
end $guard$;

create function mosaic_private.dispatch_event() returns trigger
language plpgsql security definer set search_path='' as $$
declare payload jsonb;
begin
 if tg_table_schema='public' and tg_table_name='notifications' then
  if not exists(select from mosaic_private.notification_targets(new.id)) then return null; end if;
  payload:=jsonb_build_object('task','notify','notification_id',new.id);
 elsif tg_table_schema='mosaic_private' and tg_table_name='voice_leases' then
  payload:=jsonb_build_object('task','revoke');
 else raise insufficient_privilege; end if;

 -- pg_net sends only after commit. The worker checks the current state again.
 perform net.http_post(
  url:='https://axtmeyundmvaunyfxkjt.supabase.co/functions/v1/mosaic-worker',
  headers:=jsonb_build_object('Content-Type','application/json','x-mosaic-worker',decrypted_secret),
  body:=payload,timeout_milliseconds:=30000)
 from vault.decrypted_secrets where name='MOSAIC_WORKER_SECRET' and length(decrypted_secret)>=32;
 return null;
exception when others then
 -- A delivery outage must never block a mute or a message. Pending voice
 -- revocations remain queued and notifications remain in the RLS inbox.
 raise warning 'Mosaic worker dispatch unavailable';
 return null;
end $$;
revoke all on function mosaic_private.dispatch_event() from public,anon,authenticated,service_role;
create trigger mosaic_dispatch_notification after insert on public.notifications
 for each row execute function mosaic_private.dispatch_event();
alter table public.notifications disable trigger mosaic_dispatch_notification;
create trigger mosaic_dispatch_revocation after update of job_id on mosaic_private.voice_leases
 for each row when (new.job_id is not null and old.job_id is null)
 execute function mosaic_private.dispatch_event();
alter table mosaic_private.voice_leases disable trigger mosaic_dispatch_revocation;
commit;
