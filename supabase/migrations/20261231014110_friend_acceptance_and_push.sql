-- Only new acceptances generate an alert. Existing requests and chat stay untouched.
create function mosaic_private.friend_accepted() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.recipient_id=auth.uid() and not exists(
  select from public.blocked_users b where (b.blocker_id,b.blocked_id) in
   ((new.recipient_id,new.requester_id),(new.requester_id,new.recipient_id))
 ) then
  insert into public.notifications(user_id,kind,actor_id)
    values(new.requester_id,'friend_activity',new.recipient_id);
 end if;
 return null;
end $$;
revoke all on function mosaic_private.friend_accepted() from public,anon,authenticated,service_role;
create trigger mosaic_friend_accepted after update of status on public.friendships
 for each row when (old.status='pending' and new.status='accepted')
 execute function mosaic_private.friend_accepted();

-- The network queue must never contain a worker secret, notification ID,
-- user ID, device token or preview. Each job can wake a single existing alert.
create table mosaic_private.push_jobs (
 id uuid primary key default gen_random_uuid(),
 notification_id uuid not null unique references public.notifications on delete cascade,
 expires_at timestamptz not null default (now()+interval '90 seconds'),
 claimed_at timestamptz
);
alter table mosaic_private.push_jobs enable row level security;
revoke all on mosaic_private.push_jobs from public,anon,authenticated,service_role;
create policy deny_client_push_jobs on mosaic_private.push_jobs as restrictive
 for all to anon,authenticated using(false) with check(false);

create function mosaic_private.claim_push(p_job uuid) returns table(device_token text)
language plpgsql security definer set search_path='' as $$
declare note uuid;
begin
 update mosaic_private.push_jobs set claimed_at=clock_timestamp()
  where id=p_job and claimed_at is null and expires_at>clock_timestamp()
  returning notification_id into note;
 if not found then return; end if;
 -- Re-evaluate opt-in, moderation, quiet hours, membership and read state at delivery.
 return query select t.device_token from mosaic_private.notification_targets(note) t;
end $$;
create function public.claim_push(p_job uuid) returns table(device_token text)
language sql security invoker set search_path='' as $$ select * from mosaic_private.claim_push(p_job) $$;
revoke all on function public.claim_push(uuid),mosaic_private.claim_push(uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.claim_push(uuid),mosaic_private.claim_push(uuid) to service_role;

create function mosaic_private.dispatch_push() returns trigger
language plpgsql security definer set search_path='' as $$
declare job uuid;
begin
 if not exists(select from mosaic_private.notification_targets(new.id)) then return null; end if;
 insert into mosaic_private.push_jobs(notification_id) values(new.id) returning id into job;
 perform net.http_post(
  url:='https://axtmeyundmvaunyfxkjt.supabase.co/functions/v1/mosaic-worker',
  headers:=jsonb_build_object('Content-Type','application/json'),
  body:=jsonb_build_object('task','deliver','job',job),timeout_milliseconds:=30000);
 return null;
exception when others then
 -- Preserve the RLS inbox even if the network queue fails.
 raise warning 'Mosaic push unavailable';
 return null;
end $$;
revoke all on function mosaic_private.dispatch_push() from public,anon,authenticated,service_role;

-- Supabase development installation. Plain PostgreSQL only needs the claim contract.
do $setup$
begin
 if not exists(select from pg_available_extensions where name='pg_net')
    or not exists(select from pg_extension where extname='supabase_vault')
    or exists(select from pg_trigger where tgname='mosaic_dispatch_notification'
              and tgrelid='public.notifications'::regclass) then
   return;
 end if;
 if not exists(select from pg_extension where extname='pg_net') then
   create extension pg_net with schema extensions;
 end if;
 create trigger mosaic_dispatch_notification after insert on public.notifications
  for each row execute function mosaic_private.dispatch_push();
end $setup$;
