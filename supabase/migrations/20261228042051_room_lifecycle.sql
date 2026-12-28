-- Room membership persists across sessions. Departure is an explicit server event,
-- never inferred from putting the app in the background or muting the mic.
create unique index room_one_live_session on public.room_sessions(room_id) where ended_at is null;
alter table public.room_sessions add column started_by uuid references public.profiles on delete set null;
create index room_session_starter on public.room_sessions(started_by);

create table public.session_participants (
 session_id uuid references public.room_sessions on delete cascade,
 user_id uuid references public.profiles on delete cascade,
 joined_at timestamptz not null default now(),
 primary key(session_id,user_id)
);
create index participant_user on public.session_participants(user_id);
alter table public.session_participants enable row level security;
revoke all on public.session_participants from public,anon,authenticated;
grant select on public.session_participants to authenticated;
grant select,insert,update,delete on public.session_participants to service_role;
create policy participants_same_room on public.session_participants for select to authenticated
 using (session_id in (select id from public.room_sessions where ended_at is null));

-- Serialize transitions on the room. The caller cannot supply a user ID.
create function mosaic_private.transition(p_room uuid,p_event text,p_session uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare
 actor uuid := auth.uid();
 r public.rooms%rowtype;
 member_role public.mosaic_role;
 active uuid;
 owner_ok boolean;
begin
 if actor is null then raise insufficient_privilege; end if;
 select * into r from public.rooms where id=p_room for update;
 if not found then raise insufficient_privilege; end if;
 owner_ok := r.owner_id=actor;
 if not owner_ok then
  select role into member_role from public.room_members
   where room_id=p_room and user_id=actor for share;
  if not found then raise insufficient_privilege; end if;
 end if;
 select id into active from public.room_sessions where room_id=p_room and ended_at is null;
 if p_event='start' then
  if not owner_ok and not (r.lifetime='permanent' and member_role='admin') then
   raise insufficient_privilege;
  end if;
  if active is not null then raise exception 'Session already active' using errcode='23505'; end if;
  insert into public.room_sessions(room_id,started_by) values (p_room,actor) returning id into active;
 elsif p_event='leave' and owner_ok and r.lifetime='temporary' then
  if p_session is distinct from active then raise exception 'Session changed' using errcode='22023'; end if;
  -- ON DELETE CASCADE removes temporary membership, messages and session state.
  delete from public.rooms where id=p_room;
  return active;
 elsif active is null or active is distinct from p_session then
  raise exception 'Session changed' using errcode='22023';
 elsif p_event='leave' then
  delete from public.session_participants where session_id=active and user_id=actor;
  if found and r.lifetime='permanent' and not exists(
    select from public.session_participants where session_id=active
  ) then
   update public.room_sessions set ended_at=greatest(started_at,clock_timestamp()) where id=active;
  end if;
  return active;
 elsif p_event is distinct from 'join' then
  raise exception 'Invalid event' using errcode='22023';
 end if;
 insert into public.session_participants(session_id,user_id) values(active,actor) on conflict do nothing;
 return active;
end $$;
revoke all on function mosaic_private.transition(uuid,text,uuid) from public,anon,authenticated;
grant execute on function mosaic_private.transition(uuid,text,uuid) to authenticated;

create function public.start_room_session(p_room uuid) returns uuid
language sql security invoker set search_path='' as $$
 select mosaic_private.transition(p_room,'start',null)
$$;
create function public.join_room_session(p_room uuid,p_session uuid) returns uuid
language sql security invoker set search_path='' as $$
 select mosaic_private.transition(p_room,'join',p_session)
$$;
create function public.leave_room_session(p_room uuid,p_session uuid) returns uuid
language sql security invoker set search_path='' as $$
 select mosaic_private.transition(p_room,'leave',p_session)
$$;
revoke all on function public.start_room_session(uuid), public.join_room_session(uuid,uuid),
 public.leave_room_session(uuid,uuid) from public,anon,authenticated;
grant execute on function public.start_room_session(uuid), public.join_room_session(uuid,uuid),
 public.leave_room_session(uuid,uuid) to authenticated;
