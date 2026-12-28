-- Hybrid permissions. Guest is an authenticated room member.
-- Ownership comes exclusively from rooms.owner_id.
create type public.mosaic_role as enum ('admin','member','guest');
create type public.mosaic_capability as enum
 ('chat','voice','request_song','control_playback','upload_file','invite','kick','ban','edit_room');

alter table public.room_members add column role public.mosaic_role not null default 'member';

create table public.room_role_permissions (
 room_id uuid references public.rooms on delete cascade,
 role public.mosaic_role,
 capability public.mosaic_capability,
 allowed boolean not null,
 primary key(room_id,role,capability)
);
create table public.room_member_permissions (
 room_id uuid, user_id uuid,
 capability public.mosaic_capability,
 allowed boolean not null,
 primary key(room_id,user_id,capability),
 foreign key (room_id,user_id) references public.room_members on delete cascade
);
alter table public.room_role_permissions enable row level security;
alter table public.room_member_permissions enable row level security;
revoke all on public.room_role_permissions, public.room_member_permissions from public, anon, authenticated;
grant select,insert,delete on public.room_role_permissions, public.room_member_permissions to authenticated;
grant update(allowed) on public.room_role_permissions, public.room_member_permissions to authenticated;
grant select,insert,update,delete on public.room_role_permissions, public.room_member_permissions to service_role;

-- A private helper avoids a rooms -> membership -> rooms policy cycle.
create schema mosaic_private;
revoke all on schema mosaic_private from public;
grant usage on schema mosaic_private to authenticated;
create function mosaic_private.owns(r uuid) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select from public.rooms where id=r and owner_id=auth.uid())
$$;
revoke all on function mosaic_private.owns(uuid) from public,anon;
grant execute on function mosaic_private.owns(uuid) to authenticated;

alter policy own_membership on public.room_members
 using(user_id=(select auth.uid()) or mosaic_private.owns(room_id));
grant update(role) on public.room_members to authenticated;
create policy assign_role on public.room_members for update to authenticated
 using(mosaic_private.owns(room_id) and user_id<>(select auth.uid()))
 with check(mosaic_private.owns(room_id) and user_id<>(select auth.uid()));

create policy role_visibility on public.room_role_permissions for select to authenticated
 using(mosaic_private.owns(room_id) or exists(
 select from public.room_members m where m.room_id=room_role_permissions.room_id
 and m.user_id=(select auth.uid()) and m.role=room_role_permissions.role));
create policy override_visibility on public.room_member_permissions for select to authenticated
 using(mosaic_private.owns(room_id) or user_id=(select auth.uid()));
create policy owner_insert on public.room_role_permissions for insert to authenticated with check(mosaic_private.owns(room_id));
create policy owner_update on public.room_role_permissions for update to authenticated using(mosaic_private.owns(room_id)) with check(mosaic_private.owns(room_id));
create policy owner_delete on public.room_role_permissions for delete to authenticated using(mosaic_private.owns(room_id));
create policy owner_insert on public.room_member_permissions for insert to authenticated with check(mosaic_private.owns(room_id));
create policy owner_update on public.room_member_permissions for update to authenticated using(mosaic_private.owns(room_id)) with check(mosaic_private.owns(room_id));
create policy owner_delete on public.room_member_permissions for delete to authenticated using(mosaic_private.owns(room_id));

-- This RPC checks only the caller; no client-supplied identity is accepted.
create function public.room_can(p_room uuid,p_action text) returns boolean
language sql stable security invoker set search_path = '' as $$
 select case
 when p_action in ('delete_room','manage_permissions') then mosaic_private.owns(p_room)
 when not exists(select from unnest(enum_range(null::public.mosaic_capability)) c where c::text=p_action)
      or p_action is null then false
 when mosaic_private.owns(p_room) then true
 else coalesce((
 select coalesce(u.allowed,d.allowed,m.role='admin' or p_action in ('chat','voice','request_song'))
 from public.room_members m
 left join public.room_member_permissions u on u.room_id=m.room_id and u.user_id=m.user_id and u.capability::text=p_action
 left join public.room_role_permissions d on d.room_id=m.room_id and d.role=m.role and d.capability::text=p_action
 where m.room_id=p_room and m.user_id=auth.uid()
 ),false) end
$$;
revoke all on function public.room_can(uuid,text) from public,anon;
grant execute on function public.room_can(uuid,text) to authenticated;

alter policy send_messages on public.room_messages with check
 (sender_id=(select auth.uid()) and public.room_can(room_id,'chat'));
grant update(title) on public.rooms to authenticated;
create policy room_title on public.rooms for update to authenticated
 using(public.room_can(id,'edit_room')) with check(public.room_can(id,'edit_room'));
-- Keep membership creation, storage, moderation, invites and playback writes closed.
-- Future backends must check room_can as the authenticated caller before taking action.
