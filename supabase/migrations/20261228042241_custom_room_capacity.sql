-- Capacity counts distinct active participants, including the owner when present.
-- Existing rooms can remain unset. New client-created rooms require a positive limit.
alter table public.rooms add column capacity integer check (capacity > 0);
alter policy create_room on public.rooms with check
 (owner_id=(select auth.uid()) and capacity is not null);

-- The existing edit_room permission only grants title updates. Capacity is owner-only.
create function mosaic_private.resize_room(p_room uuid,p_capacity integer)
returns integer language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.rooms where id=p_room and owner_id=auth.uid() for update;
 if not found then raise insufficient_privilege; end if;
 if p_capacity is null or p_capacity<1 then
  raise exception 'invalid_capacity' using errcode='22023';
 end if;
 if p_capacity<(select count(*) from public.session_participants p
   join public.room_sessions s on s.id=p.session_id
   where s.room_id=p_room and s.ended_at is null) then
  raise exception 'capacity_below_occupancy' using errcode='23514';
 end if;
 update public.rooms set capacity=p_capacity where id=p_room;
 return p_capacity;
end $$;
revoke all on function mosaic_private.resize_room(uuid,integer) from public,anon,authenticated;
grant execute on function mosaic_private.resize_room(uuid,integer) to authenticated;
create function public.set_room_capacity(p_room uuid,p_capacity integer)
returns integer language sql security invoker set search_path='' as $$
 select mosaic_private.resize_room(p_room,p_capacity)
$$;
revoke all on function public.set_room_capacity(uuid,integer) from public,anon,authenticated;
grant execute on function public.set_room_capacity(uuid,integer) to authenticated;

-- AFTER INSERT avoids charging a slot for a duplicate join (ON CONFLICT DO NOTHING).
-- Mirror transition's room lock so joins, leaves and owner edits serialize.
create function mosaic_private.guard_session_size()
returns trigger language plpgsql security definer set search_path='' as $$
declare maximum integer;
begin
 select r.capacity into maximum from public.rooms r
 join public.room_sessions s on s.room_id=r.id
 where s.id=new.session_id and s.ended_at is null for update of r;
 if not found then raise exception 'inactive_session' using errcode='22023'; end if;
 if maximum is not null and
   (select count(*) from public.session_participants where session_id=new.session_id)>maximum then
  raise exception 'room_full' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function mosaic_private.guard_session_size() from public,anon,authenticated;
create trigger guard_session_size after insert or update of session_id on public.session_participants
 for each row execute function mosaic_private.guard_session_size();
