-- A disconnect is a verified loss of the whole room transport. App lifecycle
-- changes, a closed microphone and a single dropped voice track do not count.
alter table public.session_participants
 add column connection_id uuid not null default gen_random_uuid(),
 add column reconnect_until timestamptz;
create index participant_deadline on public.session_participants(reconnect_until)
 where reconnect_until is not null;

-- Call after taking the room lock, for explicit leave or confirmed departure.
create function mosaic_private.depart(r public.rooms, sid uuid, actor uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if r.lifetime='temporary' and r.owner_id=actor then
  delete from public.rooms where id=r.id;
  return;
 end if;
 -- The participant removal trigger also handles profile and membership cascades.
 delete from public.session_participants where session_id=sid and user_id=actor;
end $$;
revoke all on function mosaic_private.depart(public.rooms,uuid,uuid) from public,anon,authenticated,service_role;

-- Serialize against resize, other admissions, moderation and the sweeper.
-- Enter may establish guest membership. Reconnect never creates membership.
create or replace function mosaic_private.transition(p_room uuid,p_event text,p_session uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 actor uuid := auth.uid();
 r public.rooms%rowtype;
 member_role public.mosaic_role;
 active uuid;
 deadline timestamptz;
begin
 if actor is null then raise insufficient_privilege; end if;
 select * into r from public.rooms where id=p_room for update;
 if not found then raise insufficient_privilege; end if;
 if actor<>r.owner_id then
  select role into member_role from public.room_members
   where room_id=r.id and user_id=actor for share;
  if not found and p_event is distinct from 'enter' then raise insufficient_privilege; end if;
 end if;
 select id into active from public.room_sessions where room_id=r.id and ended_at is null;
 if p_event='leave' then
  if active is null or active is distinct from p_session then
   raise exception 'Session changed' using errcode='22023';
  end if;
  perform mosaic_private.depart(r,active,actor);
  return active;
 end if;

 if not mosaic_private.unrestricted(r.id,'join') or exists(
  select from public.blocked_users where (blocker_id,blocked_id) in
   ((r.owner_id,actor),(actor,r.owner_id))
 ) then raise insufficient_privilege; end if;
 if p_event='enter' and actor<>r.owner_id and member_role is null then
  if r.visibility='private' and not exists(
   select from public.room_invites where room_id=r.id and recipient_id=actor
    and expires_at>clock_timestamp() for update
  ) then raise insufficient_privilege; end if;
  insert into public.room_members(room_id,user_id,role) values(r.id,actor,'guest');
 end if;
 if p_event='start' then
  if actor<>r.owner_id and not (r.lifetime='permanent' and member_role='admin') then
   raise insufficient_privilege;
  end if;
  if active is not null then raise exception 'Session already active' using errcode='23505'; end if;
  insert into public.room_sessions(room_id,started_by) values(r.id,actor) returning id into active;
 elsif p_event in ('join','enter','reconnect') then
  if active is null or (p_event<>'enter' and active is distinct from p_session) then
   raise exception 'Session changed' using errcode='22023';
  end if;
  -- A new entrant cannot revive a session awaiting its final expiry sweep.
  if not exists(
   select from public.session_participants where session_id=active
    and (r.lifetime='permanent' or user_id=r.owner_id)
    and (reconnect_until is null or reconnect_until>clock_timestamp())
  ) then raise exception 'Session changed' using errcode='22023'; end if;
  select reconnect_until into deadline from public.session_participants
   where session_id=active and user_id=actor for update;
  if found then
   if deadline<=clock_timestamp() then raise exception 'Grace elapsed' using errcode='22023'; end if;
   if deadline is not null or p_event='reconnect' then
    update public.session_participants set connection_id=gen_random_uuid(),reconnect_until=null,
     hand_raised_at=null,mic_granted=false where session_id=active and user_id=actor;
   end if;
   return active;
  elsif p_event='reconnect' then raise insufficient_privilege;
  end if;
 else raise exception 'Invalid event' using errcode='22023';
 end if;
 insert into public.session_participants(session_id,user_id) values(active,actor);
 return active;
end $$;

create function public.enter_room(p_room uuid) returns uuid
language sql security invoker set search_path='' as $$
 select mosaic_private.transition(p_room,'enter',null)
$$;
create function public.reconnect_room_session(p_room uuid,p_session uuid) returns uuid
language sql security invoker set search_path='' as $$
 select mosaic_private.transition(p_room,'reconnect',p_session)
$$;
revoke all on function public.enter_room(uuid),public.reconnect_room_session(uuid,uuid)
 from public,anon,authenticated,service_role;
grant execute on function public.enter_room(uuid),public.reconnect_room_session(uuid,uuid) to authenticated;

-- A stale callback cannot disconnect a new transport generation or extend grace.
create function mosaic_private.disconnect_room(p_session uuid,p_actor uuid,p_connection uuid)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.rooms r join public.room_sessions s on s.room_id=r.id
  where s.id=p_session and s.ended_at is null for update of r;
 if not found then return false; end if;
 update public.session_participants set mic_granted=false,hand_raised_at=null,
  reconnect_until=clock_timestamp()+interval '90 seconds'
  where session_id=p_session and user_id=p_actor and connection_id=p_connection and reconnect_until is null;
 return found;
end $$;

create function mosaic_private.expire_room_disconnects() returns integer
language plpgsql security definer set search_path='' as $$
declare participant record; r public.rooms%rowtype; processed integer:=0;
begin
 for participant in
  select p.session_id,p.user_id,p.connection_id,s.room_id from public.session_participants p
  join public.room_sessions s on s.id=p.session_id
  where p.reconnect_until<=statement_timestamp() and s.ended_at is null
  order by p.reconnect_until limit 100
 loop
  select * into r from public.rooms where id=participant.room_id for update skip locked;
  if found and exists(
   select from public.session_participants where session_id=participant.session_id
    and user_id=participant.user_id and connection_id=participant.connection_id
    and reconnect_until<=statement_timestamp()
  ) then
   perform mosaic_private.depart(r,participant.session_id,participant.user_id);
   processed:=processed+1;
  end if;
 end loop;
 return processed;
end $$;

create function public.disconnect_room(p_session uuid,p_actor uuid,p_connection uuid)
returns boolean language sql security invoker set search_path='' as $$
 select mosaic_private.disconnect_room(p_session,p_actor,p_connection)
$$;
create function public.expire_room_disconnects() returns integer
language sql security invoker set search_path='' as $$
 select mosaic_private.expire_room_disconnects()
$$;
grant usage on schema mosaic_private to service_role;
revoke all on function public.disconnect_room(uuid,uuid,uuid),public.expire_room_disconnects(),
 mosaic_private.disconnect_room(uuid,uuid,uuid),mosaic_private.expire_room_disconnects()
 from public,anon,authenticated,service_role;
grant execute on function public.disconnect_room(uuid,uuid,uuid),public.expire_room_disconnects(),
 mosaic_private.disconnect_room(uuid,uuid,uuid),mosaic_private.expire_room_disconnects()
 to service_role;

alter table public.session_participants add constraint disconnected_mic_off
 check (reconnect_until is null or not mic_granted);

-- The queue stores provider IDs and a server clock anchor, never media URLs.
-- A playing row with a null anchor is paused. Every command compares revision.
alter table public.media_queue
 add column revision bigint not null default 0 check (revision>=0),
 add column offset_ms bigint not null default 0 check (offset_ms>=0),
 add column playing_since timestamptz,
 add constraint media_provider_id check (media_id ~ '^[A-Za-z0-9_-]{1,200}$') not valid;

-- Keep membership and moderation checks identical for requesters, controllers
-- and vote tallies. This helper is not a client-accessible presence lookup.
create function mosaic_private.connected(r uuid,sid uuid,u uuid) returns boolean
language sql stable security invoker set search_path='' as $$
 select exists(
  select from public.session_participants p
  join public.room_sessions s on s.id=p.session_id
  join public.rooms rm on rm.id=s.room_id
  where p.session_id=sid and p.user_id=u and p.reconnect_until is null
  and rm.id=r and s.ended_at is null
  and (rm.owner_id=u or exists(select from public.room_members where room_id=r and user_id=u))
  and not exists(select from public.moderation_actions where room_id=r and target_id=u
   and action in ('ban','timeout') and revoked_at is null and (expires_at is null or expires_at>now()))
  and not exists(select from mosaic_private.account_safety where user_id=u and restricted_until>now())
  and not exists(select from public.blocked_users where (blocker_id,blocked_id) in
   ((rm.owner_id,u),(u,rm.owner_id)))
 )
$$;
revoke all on function mosaic_private.connected(uuid,uuid,uuid) from public,anon,authenticated,service_role;

-- Check authorization before returning queue limits. Lock order is always
-- room, provider, item. Different providers can progress independently.
create or replace function mosaic_private.queue_guard() returns trigger
language plpgsql security definer set search_path='' as $$
declare r uuid; cfg public.playback_settings%rowtype;
begin
 select rm.id into r from public.rooms rm join public.room_sessions s on s.room_id=rm.id
  where s.id=new.session_id and s.ended_at is null for share of rm;
 if not found or auth.uid() is distinct from new.requester_id
  or not mosaic_private.connected(r,new.session_id,new.requester_id)
  or not public.room_can(r,'request_song') then raise insufficient_privilege; end if;
 select * into strict cfg from public.playback_settings where room_id=r and provider=new.provider for update;
 if not cfg.allow_queue then raise insufficient_privilege; end if;
 if cfg.queue_limit is not null and (select count(*) from public.media_queue
  where session_id=new.session_id and provider=new.provider and state in ('pending','queued'))>=cfg.queue_limit then
  raise check_violation using message='queue_full';
 end if;
 new.state:=case when cfg.request_approval then 'pending' else 'queued' end;
 return new;
end $$;
alter policy read_media_queue on public.media_queue using(exists(
 select from public.session_participants p join public.room_sessions s on s.id=p.session_id
 where p.session_id=media_queue.session_id and p.user_id=(select auth.uid()) and p.reconnect_until is null
 and s.ended_at is null and mosaic_private.unrestricted(s.room_id,'playback')
));
alter publication supabase_realtime add table public.media_queue;

-- Only a trusted provider service can attest to content eligibility. Supply
-- the actor from a validated JWT, never a client-provided user ID.
create function mosaic_private.queue_command(
 p_actor uuid,p_session uuid,p_item uuid,p_revision bigint,p_command text,p_offset_ms bigint
) returns public.media_queue language plpgsql security definer set search_path='' as $$
declare
 r public.rooms%rowtype;
 cfg public.playback_settings%rowtype;
 q public.media_queue%rowtype;
 source public.mosaic_provider;
 allowed boolean;
 at_time timestamptz;
 eligible bigint;
 votes bigint;
begin
 select rm.* into r from public.rooms rm join public.room_sessions s on s.room_id=rm.id
  where s.id=p_session and s.ended_at is null for share of rm;
 if not found or not mosaic_private.connected(r.id,p_session,p_actor) then
  raise insufficient_privilege;
 end if;
 select provider into strict source from public.media_queue where id=p_item and session_id=p_session;
 select * into strict cfg from public.playback_settings
  where room_id=r.id and provider=source for update;
 select * into strict q from public.media_queue
  where id=p_item and session_id=p_session and provider=source for update;
 if q.revision is distinct from p_revision then
  raise exception 'stale_revision' using errcode='22023';
 end if;
 if p_command='vote_skip' then
  if not cfg.vote_skip then raise insufficient_privilege; end if;
  select count(*),count(v.voter_id) into eligible,votes
   from public.session_participants p left join public.skip_votes v on v.item_id=q.id and v.voter_id=p.user_id
   where p.session_id=p_session and mosaic_private.connected(r.id,p_session,p.user_id);
  if eligible=0 or votes*100 < eligible*cfg.vote_percent then
   raise check_violation using message='insufficient_votes';
  end if;
 elsif p_actor<>r.owner_id then
  select coalesce(u.allowed,d.allowed,cfg.control_mode='shared' or m.role='admin') into allowed
   from public.room_members m
   left join public.room_member_permissions u on u.room_id=m.room_id and u.user_id=m.user_id and u.capability='control_playback'
   left join public.room_role_permissions d on d.room_id=m.room_id and d.role=m.role and d.capability='control_playback'
   where m.room_id=r.id and m.user_id=p_actor;
  if cfg.control_mode='host' or allowed is not true then raise insufficient_privilege; end if;
 end if;

 at_time:=clock_timestamp();
 if p_command in ('approve','reject') and q.state='pending' then
  q.state:=case when p_command='approve' then 'queued' else 'rejected' end;
 elsif p_command='play' and q.state='queued' then
  q.state:='playing';
  q.playing_since:=at_time;
 elsif p_command='resume' and q.state='playing' and q.playing_since is null then
  q.playing_since:=at_time;
 elsif p_command='seek' and q.state='playing' and p_offset_ms between 0 and 2147483647 then
  q.offset_ms:=p_offset_ms;
  if q.playing_since is not null then q.playing_since:=at_time; end if;
 elsif q.state='playing' and (p_command in ('finish','skip','vote_skip')
  or (p_command='pause' and q.playing_since is not null)) then
  if q.playing_since is not null then
   q.offset_ms:=q.offset_ms+greatest(0,floor(extract(epoch from at_time-q.playing_since)*1000))::bigint;
  end if;
  q.playing_since:=null;
  if p_command<>'pause' then
   q.state:=case when p_command='finish' then 'finished' else 'skipped' end;
  end if;
 else raise exception 'invalid_transition' using errcode='22023';
 end if;
 update public.media_queue set state=q.state,offset_ms=q.offset_ms,playing_since=q.playing_since,
  revision=q.revision+1 where id=q.id returning * into q;
 return q;
end $$;
create function public.queue_command(
 p_actor uuid,p_session uuid,p_item uuid,p_revision bigint,p_command text,p_offset_ms bigint default null
) returns public.media_queue language sql security invoker set search_path='' as $$
 select mosaic_private.queue_command(p_actor,p_session,p_item,p_revision,p_command,p_offset_ms)
$$;
revoke all on function public.queue_command(uuid,uuid,uuid,bigint,text,bigint),
 mosaic_private.queue_command(uuid,uuid,uuid,bigint,text,bigint) from public,anon,authenticated,service_role;
grant execute on function public.queue_command(uuid,uuid,uuid,bigint,text,bigint),
 mosaic_private.queue_command(uuid,uuid,uuid,bigint,text,bigint) to service_role;

-- Privileged membership removal or profile deletion can bypass the leave
-- RPC. Never leave stale participants or empty permanent sessions behind.
-- Direct backend deletes must lock the room first or retry on lock_not_available.
create function mosaic_private.membership_removed() returns trigger
language plpgsql security definer set search_path='' as $$
declare sid uuid;
begin
 select s.id into sid from public.rooms r join public.room_sessions s on s.room_id=r.id
  where r.id=old.room_id and r.owner_id<>old.user_id and s.ended_at is null
  for update of r nowait;
 if found then
  delete from public.session_participants where session_id=sid and user_id=old.user_id;
 end if;
 return old;
end $$;
create function mosaic_private.participant_removed() returns trigger
language plpgsql security definer set search_path='' as $$
declare r public.rooms%rowtype;
begin
 select rm.* into r from public.rooms rm join public.room_sessions s on s.room_id=rm.id
  where s.id=old.session_id and s.ended_at is null for update of rm nowait;
 if not found then return old; end if;
 if r.lifetime='temporary' and old.user_id=r.owner_id then
  delete from public.rooms where id=r.id;
 elsif r.lifetime='permanent' and not exists(
  select from public.session_participants where session_id=old.session_id
 ) then
  update public.room_sessions set ended_at=greatest(started_at,clock_timestamp())
   where id=old.session_id and ended_at is null;
 end if;
 return old;
end $$;
revoke all on function mosaic_private.membership_removed(), mosaic_private.participant_removed()
 from public,anon,authenticated,service_role;
create trigger release_removed_member after delete on public.room_members
 for each row execute function mosaic_private.membership_removed();
create trigger finish_empty_session after delete on public.session_participants
 for each row execute function mosaic_private.participant_removed();
