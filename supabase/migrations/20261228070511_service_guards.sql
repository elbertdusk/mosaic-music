-- Remove overlapping policies without opening any new client write path.
drop policy own_profile on public.profiles;
alter policy visible_profiles on public.profiles using (
 id=(select auth.uid()) or mosaic_private.audience_allows(id,'profile')
);
create policy insert_profile on public.profiles for insert to authenticated with check(id=(select auth.uid()));
create policy update_profile on public.profiles for update to authenticated
 using(id=(select auth.uid())) with check(id=(select auth.uid()));
drop policy reports_backend_only on public.reports;

-- High-risk operations require a real, current Google login, not user_metadata.
create function mosaic_private.current_login() returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce(auth.jwt()->'app_metadata'->>'provider'='google',false)
  and coalesce(auth.jwt()->>'is_anonymous','false')='false'
  and exists(select from auth.sessions s where s.id=(auth.jwt()->>'session_id')::uuid
   and s.user_id=auth.uid() and (s.not_after is null or s.not_after>now()))
  and not exists(select from mosaic_private.account_safety where user_id=auth.uid() and restricted_until>now())
$$;
revoke all on function mosaic_private.current_login() from public,anon,authenticated,service_role;

create or replace function mosaic_private.unrestricted(r uuid,channel text) returns boolean
language sql stable security definer set search_path='' as $$
 select auth.uid() is not null
  and not exists(select from mosaic_private.account_safety where user_id=auth.uid() and restricted_until>now())
  and not exists(select from public.moderation_actions a where a.target_id=auth.uid() and a.room_id=r
   and a.revoked_at is null and (a.expires_at is null or a.expires_at>now())
   and (a.action in ('ban','timeout') or (channel='voice' and a.action='mute')))
  and not exists(select from public.rooms rm join public.blocked_users b
    on (b.blocker_id,b.blocked_id) in ((rm.owner_id,auth.uid()),(auth.uid(),rm.owner_id))
    where rm.id=r)
$$;

-- Fixed windows. One bounded counter row per identity and scope, even after denial.
create table mosaic_private.request_limits (
 user_id uuid references auth.users on delete cascade, scope text,
 window_start timestamptz not null, hits integer not null, primary key(user_id,scope)
);
alter table mosaic_private.request_limits enable row level security;
revoke all on mosaic_private.request_limits from public,anon,authenticated,service_role;
create function mosaic_private.take_slot(kind text,maximum integer,span interval default interval '1 minute')
returns boolean language plpgsql security definer set search_path='' as $$
declare bucket timestamptz:=date_bin(span,statement_timestamp(),timestamptz '2000-01-01 00:00+00');
begin
 insert into mosaic_private.request_limits as l values(auth.uid(),kind,bucket,1)
 on conflict(user_id,scope) do update
 set hits=case when l.window_start<excluded.window_start then 1 else l.hits+1 end,
  window_start=greatest(l.window_start,excluded.window_start)
 where l.window_start<excluded.window_start or l.hits<maximum;
 return found;
end $$;
revoke all on function mosaic_private.take_slot(text,integer,interval) from public,anon,authenticated,service_role;

create function mosaic_private.edge_quota(p_scope text) returns boolean
language plpgsql security definer set search_path='' as $$
declare maximum integer:=case p_scope when 'livekit' then 10 when 'audius' then 20
 when 'youtube' then 3 when 'upload' then 5 end;
begin
 if not mosaic_private.current_login() or maximum is null then raise insufficient_privilege; end if;
 if not mosaic_private.take_slot(p_scope,maximum) then return false; end if;
 if p_scope='youtube' then return mosaic_private.take_slot('youtube_daily',10,interval '1 day'); end if;
 return true;
end $$;
create function public.edge_quota(p_scope text) returns boolean
language sql security invoker set search_path='' as $$ select mosaic_private.edge_quota(p_scope) $$;
revoke all on function public.edge_quota(text),mosaic_private.edge_quota(text) from public,anon,authenticated,service_role;
grant execute on function public.edge_quota(text),mosaic_private.edge_quota(text) to authenticated;

create function mosaic_private.throttle_writes() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is not null then
  if not mosaic_private.unrestricted(null,'write') then raise insufficient_privilege; end if;
  if not mosaic_private.take_slot(tg_table_name,tg_argv[0]::integer) then
   raise check_violation using message='rate_limited';
  end if;
 end if;
 return new;
end $$;
revoke all on function mosaic_private.throttle_writes() from public,anon,authenticated,service_role;
create trigger limit_reports before insert on public.reports for each row execute function mosaic_private.throttle_writes('3');
create trigger limit_friend_requests before insert on public.friendships for each row execute function mosaic_private.throttle_writes('10');
create trigger limit_rooms before insert on public.rooms for each row execute function mosaic_private.throttle_writes('5');
create trigger limit_queue before insert on public.media_queue for each row execute function mosaic_private.throttle_writes('20');
create policy dm_safety on public.direct_messages as restrictive for insert to authenticated
 with check((select mosaic_private.unrestricted(null,'dm')));
create policy title_safety on public.rooms as restrictive for update to authenticated
 using(mosaic_private.unrestricted(id,'edit')) with check(mosaic_private.unrestricted(id,'edit'));

-- A moderator cannot act on the owner, self, or another administrator.
-- An owner may moderate an administrator. Mutes and timeouts require kick permission.
create function mosaic_private.moderate_room(p_room uuid,p_target uuid,p_action text,p_reason text,p_until timestamptz)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); owner uuid; target_role public.mosaic_role; action_id uuid;
begin
 select owner_id into owner from public.rooms where id=p_room for update;
 if not found or not mosaic_private.current_login() or p_target in (actor,owner)
  or p_action is null or p_action not in ('kick','ban','mute','timeout')
  or not mosaic_private.unrestricted(p_room,'moderate')
  or not public.room_can(p_room,case when p_action='ban' then 'ban' else 'kick' end)
 then raise insufficient_privilege; end if;
 select role into target_role from public.room_members where room_id=p_room and user_id=p_target for share;
 if not found or (owner<>actor and target_role='admin') then raise insufficient_privilege; end if;
 if not mosaic_private.take_slot('moderate',15) then raise check_violation using message='rate_limited'; end if;
 insert into public.moderation_actions(room_id,actor_id,target_id,action,reason,expires_at)
 values(p_room,actor,p_target,p_action,p_reason,p_until) returning id into action_id;
 return action_id;
end $$;
create function public.moderate_room(p_room uuid,p_target uuid,p_action text,p_reason text,p_until timestamptz default null)
returns uuid language sql security invoker set search_path='' as $$
 select mosaic_private.moderate_room(p_room,p_target,p_action,p_reason,p_until)
$$;
revoke all on function public.moderate_room(uuid,uuid,text,text,timestamptz),
 mosaic_private.moderate_room(uuid,uuid,text,text,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.moderate_room(uuid,uuid,text,text,timestamptz),
 mosaic_private.moderate_room(uuid,uuid,text,text,timestamptz) to authenticated;

-- Only a previous voice admission needs a removal job. Keep the row across
-- cascades so temporary room deletion cannot lose a provider revocation.
create table mosaic_private.voice_leases (
 session_id uuid, user_id uuid, primary key(session_id,user_id),
 auth_session uuid not null, job_id uuid unique, pending_since timestamptz
);
create index revocations_due on mosaic_private.voice_leases(pending_since) where job_id is not null;
create index leases_user on mosaic_private.voice_leases(user_id);
alter table mosaic_private.voice_leases enable row level security;
revoke all on mosaic_private.voice_leases from public,anon,authenticated,service_role;

create function mosaic_private.voice_access(p_session uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); r uuid; publish boolean;
begin
 if not mosaic_private.current_login() then return null; end if;
 select s.room_id into r from public.room_sessions s join public.rooms rm on rm.id=s.room_id
  where s.id=p_session and s.ended_at is null for share of rm;
 if not found or not mosaic_private.connected(r,p_session,actor)
  or not mosaic_private.unrestricted(r,'voice') or not public.room_can(r,'voice') then return null; end if;
 select p.mic_granted and (cfg.voice_mode='open' or p.stage_speaker or mosaic_private.owns(r)) into publish
  from public.session_participants p join public.room_settings cfg on cfg.room_id=r
  where p.session_id=p_session and p.user_id=actor and p.reconnect_until is null for update of p;
 if not found then return null; end if;
 insert into mosaic_private.voice_leases as l(session_id,user_id,auth_session)
 values(p_session,actor,(auth.jwt()->>'session_id')::uuid)
 on conflict(session_id,user_id) do update set job_id=gen_random_uuid(),pending_since=clock_timestamp()
 where l.auth_session<>excluded.auth_session and l.job_id is null;
 if exists(select from mosaic_private.voice_leases where session_id=p_session and user_id=actor and job_id is not null)
 then return null; end if;
 return jsonb_build_object('can_publish',publish);
end $$;
create function public.voice_access(p_session uuid) returns jsonb language sql security invoker set search_path=''
 as $$ select mosaic_private.voice_access(p_session) $$;
revoke all on function public.voice_access(uuid),mosaic_private.voice_access(uuid) from public,anon,authenticated,service_role;
grant execute on function public.voice_access(uuid),mosaic_private.voice_access(uuid) to authenticated;

create function mosaic_private.invalidate_voice() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' or (old.mic_granted and not new.mic_granted)
  or new.reconnect_until is not null or new.connection_id<>old.connection_id then
  update mosaic_private.voice_leases set job_id=gen_random_uuid(),pending_since=clock_timestamp()
   where session_id=old.session_id and user_id=old.user_id and job_id is null;
 end if;
 return null;
end $$;
revoke all on function mosaic_private.invalidate_voice() from public,anon,authenticated,service_role;
create trigger invalidate_voice after delete or update of mic_granted,reconnect_until,connection_id
 on public.session_participants for each row execute function mosaic_private.invalidate_voice();

-- Re-evaluate effective voice permissions when a role or override changes.
create function mosaic_private.check_voice_grants() returns trigger
language plpgsql security definer set search_path='' as $$
declare r uuid; target uuid;
begin
 r:=coalesce(new.room_id,old.room_id);
 if tg_table_name='room_members' then target:=new.user_id;
 elsif coalesce(new.capability,old.capability)<>'voice' then return null;
 elsif tg_table_name='room_member_permissions' then target:=coalesce(new.user_id,old.user_id);
 end if;
 with denied as (
  update public.session_participants p set mic_granted=false,hand_raised_at=null
  from public.room_sessions s,public.room_members m
  where s.id=p.session_id and s.room_id=r and s.ended_at is null
   and m.room_id=r and m.user_id=p.user_id and (target is null or target=p.user_id)
   and not coalesce(
    (select allowed from public.room_member_permissions where room_id=r and user_id=m.user_id and capability='voice'),
    (select allowed from public.room_role_permissions where room_id=r and role=m.role and capability='voice'),true)
  returning p.session_id,p.user_id
 )
 update mosaic_private.voice_leases l set job_id=gen_random_uuid(),pending_since=clock_timestamp()
  from denied d where l.session_id=d.session_id and l.user_id=d.user_id and l.job_id is null;
 return null;
end $$;
revoke all on function mosaic_private.check_voice_grants() from public,anon,authenticated,service_role;
create trigger role_voice after update of role on public.room_members for each row execute function mosaic_private.check_voice_grants();
create trigger default_voice after insert or update or delete on public.room_role_permissions
 for each row execute function mosaic_private.check_voice_grants();
create trigger personal_voice after insert or update or delete on public.room_member_permissions
 for each row execute function mosaic_private.check_voice_grants();

create function mosaic_private.block_voice() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 update mosaic_private.voice_leases l set job_id=gen_random_uuid(),pending_since=clock_timestamp()
 from public.room_sessions s join public.rooms r on s.room_id=r.id
 where s.id=l.session_id and l.job_id is null
 and (r.owner_id,l.user_id) in ((new.blocker_id,new.blocked_id),(new.blocked_id,new.blocker_id));
 update public.session_participants p set mic_granted=false,hand_raised_at=null
 from public.room_sessions s join public.rooms r on s.room_id=r.id
 where s.id=p.session_id
 and (r.owner_id,p.user_id) in ((new.blocker_id,new.blocked_id),(new.blocked_id,new.blocker_id));
 return null;
end $$;
revoke all on function mosaic_private.block_voice() from public,anon,authenticated,service_role;
create trigger block_voice after insert on public.blocked_users for each row execute function mosaic_private.block_voice();

-- Mute/timeout also revoke existing listen-only tokens.
create function mosaic_private.restrict_voice() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='account_safety' then
  if new.restricted_until>now() then
   update public.session_participants set mic_granted=false,hand_raised_at=null where user_id=new.user_id;
   update mosaic_private.voice_leases set job_id=gen_random_uuid(),pending_since=clock_timestamp()
    where job_id is null and user_id=new.user_id;
  end if;
 else
  update mosaic_private.voice_leases set job_id=gen_random_uuid(),pending_since=clock_timestamp()
   where job_id is null and user_id=new.target_id and session_id in (
    select id from public.room_sessions where room_id=new.room_id and ended_at is null);
 end if;
 return null;
end $$;
revoke all on function mosaic_private.restrict_voice() from public,anon,authenticated,service_role;
create trigger moderation_voice after insert on public.moderation_actions for each row execute function mosaic_private.restrict_voice();
create trigger safety_voice after insert or update of restricted_until on mosaic_private.account_safety
 for each row execute function mosaic_private.restrict_voice();

-- Only the worker role may read and acknowledge revocations.
create function mosaic_private.voice_revocations() returns table(id uuid,session_id uuid,user_id uuid)
language sql security definer set search_path='' as $$
 update mosaic_private.voice_leases l set job_id=gen_random_uuid(),pending_since=clock_timestamp()
 where l.job_id is null and not exists(select from auth.sessions s where s.id=l.auth_session
  and s.user_id=l.user_id and (s.not_after is null or s.not_after>now()));
 select job_id,session_id,user_id from mosaic_private.voice_leases where job_id is not null
 order by pending_since limit 10
$$;
create function public.voice_revocations() returns table(id uuid,session_id uuid,user_id uuid)
language sql security invoker set search_path='' as $$ select * from mosaic_private.voice_revocations() $$;
create function mosaic_private.complete_voice_revocation(p_id uuid) returns void
language sql security definer set search_path='' as $$ delete from mosaic_private.voice_leases where job_id=p_id $$;
create function public.complete_voice_revocation(p_id uuid) returns void
language sql security invoker set search_path='' as $$ select mosaic_private.complete_voice_revocation(p_id) $$;
revoke all on function public.voice_revocations(),mosaic_private.voice_revocations(),
 public.complete_voice_revocation(uuid),mosaic_private.complete_voice_revocation(uuid) from public,anon,authenticated,service_role;
grant execute on function public.voice_revocations(),mosaic_private.voice_revocations(),
 public.complete_voice_revocation(uuid),mosaic_private.complete_voice_revocation(uuid) to service_role;

-- Never store device tokens on profiles or expose them to the Data API.
-- A trusted device enrollment process binds one token to a live Auth session.
create table mosaic_private.push_bindings (
 session_id uuid primary key references auth.sessions on delete cascade,
 device_token text not null unique check(length(device_token) between 16 and 2048),
 registered_at timestamptz not null default now()
);
alter table mosaic_private.push_bindings enable row level security;
revoke all on mosaic_private.push_bindings from public,anon,authenticated,service_role;
alter table public.notifications add column room_id uuid references public.rooms on delete cascade;
create index notification_room on public.notifications(room_id);
create function mosaic_private.notification_targets(p_notification uuid) returns table(device_token text)
language sql stable security definer set search_path='' as $$
 select b.device_token from public.notifications n
 join auth.sessions s on s.user_id=n.user_id and (s.not_after is null or s.not_after>now())
 join mosaic_private.push_bindings b on b.session_id=s.id
 where n.id=p_notification and n.read_at is null and n.created_at>now()-interval '15 minutes'
 and ((n.kind in ('dm','friend_request','friend_activity') and n.room_id is null)
  or (n.kind='invitation' and exists(select from public.room_invites i
   where i.room_id=n.room_id and i.recipient_id=n.user_id and i.expires_at>now()))
  or (n.kind in ('session','mention','room_chat') and
   (exists(select from public.rooms where id=n.room_id and owner_id=n.user_id)
    or exists(select from public.room_members where room_id=n.room_id and user_id=n.user_id))))
 and not exists(select from mosaic_private.account_safety where user_id=n.user_id and restricted_until>now())
 and not exists(select from public.moderation_actions where room_id=n.room_id and target_id=n.user_id
  and action in ('ban','timeout') and revoked_at is null and (expires_at is null or expires_at>now()))
 and public.notification_allowed(n.user_id,n.kind,n.room_id)
 order by b.registered_at desc limit 5
$$;
create function public.notification_targets(p_notification uuid) returns table(device_token text)
language sql stable security invoker set search_path='' as $$ select * from mosaic_private.notification_targets(p_notification) $$;
revoke all on function mosaic_private.notification_targets(uuid),public.notification_targets(uuid)
 from public,anon,authenticated,service_role;
grant execute on function mosaic_private.notification_targets(uuid),public.notification_targets(uuid) to service_role;

-- Reservations survive a room cascade, allowing the worker to remove abandoned
-- uploads and temporary-room objects through the Storage API. Paths are never reused.
create table mosaic_private.uploads (
 id uuid primary key default gen_random_uuid(), room_id uuid not null, actor uuid not null,
 bytes integer not null, mime text not null,
 due timestamptz, registered boolean not null default false, claimed_until timestamptz
);
create index uploads_due on mosaic_private.uploads(due) where due is not null;
alter table mosaic_private.uploads enable row level security;
revoke all on mosaic_private.uploads from public,anon,authenticated,service_role;
create function mosaic_private.can_upload(r uuid,bytes integer,mime text) returns boolean
language sql stable security invoker set search_path='' as $$
 select mosaic_private.current_login() and public.room_can(r,'upload_file')
 and mime in ('image/jpeg','image/png','image/webp') and exists(
  select from public.room_settings cfg join public.room_sessions s on s.room_id=cfg.room_id
  where cfg.room_id=r and bytes between 1 and cfg.file_limit_bytes and s.ended_at is null
   and mosaic_private.connected(r,s.id,auth.uid()))
$$;
revoke all on function mosaic_private.can_upload(uuid,integer,text) from public,anon,authenticated,service_role;

create function mosaic_private.reserve_file(p_room uuid,p_bytes integer,p_mime text)
returns uuid language plpgsql security definer set search_path='' as $$
declare file_id uuid;
begin
 if mosaic_private.can_upload(p_room,p_bytes,p_mime) is not true then return null; end if;
 if not mosaic_private.take_slot('reservations',5) then return null; end if;
 insert into mosaic_private.uploads(room_id,actor,bytes,mime,due)
 values(p_room,auth.uid(),p_bytes,p_mime,now()+interval '10 minutes') returning id into file_id;
 return file_id;
end $$;
create function mosaic_private.register_file(p_room uuid,p_id uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare u mosaic_private.uploads%rowtype; path text:=p_room::text||'/'||p_id::text; expiry timestamptz;
begin
 perform 1 from public.rooms where id=p_room for share;
 select * into u from mosaic_private.uploads where id=p_id and actor=auth.uid() and room_id=p_room
  and not registered and due>clock_timestamp() and claimed_until is null for update;
 if not found or not mosaic_private.can_upload(p_room,u.bytes,u.mime)
  or not exists(select from storage.objects o where bucket_id='room-files' and name=path
    and o.metadata->>'size'=u.bytes::text and o.metadata->>'mimetype'=u.mime)
 then raise insufficient_privilege; end if;
 insert into public.room_files(id,room_id,uploaded_by,object_path,byte_size,media_type)
 values(p_id,p_room,u.actor,path,u.bytes,u.mime) returning expires_at into expiry;
 update mosaic_private.uploads set registered=true,due=expiry where id=p_id;
 return p_id;
end $$;
create function public.reserve_file(p_room uuid,p_bytes integer,p_mime text)
returns uuid language sql security invoker set search_path='' as $$ select mosaic_private.reserve_file(p_room,p_bytes,p_mime) $$;
create function public.register_file(p_room uuid,p_id uuid)
returns uuid language sql security invoker set search_path='' as $$ select mosaic_private.register_file(p_room,p_id) $$;
revoke all on function public.reserve_file(uuid,integer,text),mosaic_private.reserve_file(uuid,integer,text),
 public.register_file(uuid,uuid),mosaic_private.register_file(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.reserve_file(uuid,integer,text),mosaic_private.reserve_file(uuid,integer,text),
 public.register_file(uuid,uuid),mosaic_private.register_file(uuid,uuid) to authenticated;

alter policy read_room_files on public.room_files using(
 public.in_mosaic_room(room_id) and mosaic_private.unrestricted(room_id,'file')
 and (expires_at is null or expires_at>now()));
-- The viewer cannot access original bytes if downloads are off. There are no
-- user INSERT, UPDATE or DELETE Storage policies for room-files.
grant execute on function mosaic_private.current_login() to authenticated;
create policy authorized_room_download on storage.objects for select to authenticated using(
 bucket_id='room-files' and (select mosaic_private.current_login()) and exists(
  select from public.room_files f join public.room_settings cfg on cfg.room_id=f.room_id
  where f.object_path=objects.name and objects.name=f.room_id::text||'/'||f.id::text
   and cfg.allow_download and f.byte_size between 1 and 10000000
   and objects.metadata->>'size'=f.byte_size::text and objects.metadata->>'mimetype'=f.media_type
 ));
create function mosaic_private.schedule_file_cleanup() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then
  update mosaic_private.uploads set due=now() where id=old.id;
 else
  update mosaic_private.uploads set due=new.expires_at where id=old.id and claimed_until is null;
  if not found and exists(select from mosaic_private.uploads where id=old.id) then
   raise check_violation using message='cleanup_in_progress';
  end if;
 end if;
 return null;
end $$;
revoke all on function mosaic_private.schedule_file_cleanup() from public,anon,authenticated,service_role;
create trigger schedule_cleanup after delete or update of expires_at on public.room_files
 for each row execute function mosaic_private.schedule_file_cleanup();

create function mosaic_private.claim_expired_files() returns table(id uuid,object_path text)
language sql security definer set search_path='' as $$
 with due_jobs as (
  select u.id from mosaic_private.uploads u where u.due<=now()
   and (u.claimed_until is null or u.claimed_until<=now())
   and not exists(select from public.room_files f where f.id=u.id and (f.expires_at is null or f.expires_at>now()))
   order by u.due limit 10 for update of u skip locked
 )
 update mosaic_private.uploads u set claimed_until=now()+interval '5 minutes'
 from due_jobs j where u.id=j.id returning u.id,u.room_id::text||'/'||u.id::text
$$;
create function mosaic_private.complete_file_cleanup(p_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare u mosaic_private.uploads%rowtype;
begin
 select * into u from mosaic_private.uploads where id=p_id and due<=now() and claimed_until>now() for update;
 if not found or exists(select from storage.objects where bucket_id='room-files' and name=u.room_id::text||'/'||p_id::text)
 then raise check_violation using message='cleanup_unconfirmed'; end if;
 delete from public.room_files where id=p_id and expires_at<=now();
 delete from mosaic_private.uploads where id=p_id;
end $$;
create function public.claim_expired_files() returns table(id uuid,object_path text)
language sql security invoker set search_path='' as $$ select * from mosaic_private.claim_expired_files() $$;
create function public.complete_file_cleanup(p_id uuid) returns void
language sql security invoker set search_path='' as $$ select mosaic_private.complete_file_cleanup(p_id) $$;
revoke all on function public.claim_expired_files(),mosaic_private.claim_expired_files(),
 public.complete_file_cleanup(uuid),mosaic_private.complete_file_cleanup(uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.claim_expired_files(),mosaic_private.claim_expired_files(),
 public.complete_file_cleanup(uuid),mosaic_private.complete_file_cleanup(uuid) to service_role;
