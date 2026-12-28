create table public.profiles (
 id uuid primary key references auth.users on delete cascade,
 display_name text not null check (length(trim(display_name)) between 1 and 64),
 username text not null unique check (username ~ '^[a-z0-9_]{3,24}$'),
 avatar_path text
);
create table public.preferences (
 user_id uuid primary key references public.profiles on delete cascade,
 birthday date check (birthday <= current_date),
 artists text[] not null default '{}' check (cardinality(artists)<=50)
);
create table public.rooms (
 id uuid primary key default gen_random_uuid(),
 owner_id uuid not null references public.profiles on delete cascade,
 title text not null check (length(trim(title)) between 1 and 80),
 lifetime text not null check (lifetime in ('temporary','permanent')),
 visibility text not null default 'private' check (visibility in ('private','public','unlisted'))
);
create index rooms_owner_idx on public.rooms(owner_id);
create table public.room_members (
 room_id uuid references public.rooms on delete cascade,
 user_id uuid references public.profiles on delete cascade,
 primary key(room_id,user_id)
);
create index members_user_idx on public.room_members(user_id);
create table public.room_messages (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.rooms on delete cascade,
 sender_id uuid not null references public.profiles on delete cascade,
 body text not null check(length(trim(body)) between 1 and 4000),
 created_at timestamptz not null default now()
);
create index messages_room_idx on public.room_messages(room_id,created_at);
create index messages_sender_idx on public.room_messages(sender_id);
alter table public.profiles enable row level security;
alter table public.preferences enable row level security;
alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.room_messages enable row level security;
revoke all on public.profiles,public.preferences,public.rooms,public.room_members,public.room_messages from public,anon,authenticated;
grant select,insert,update on public.profiles,public.preferences to authenticated;
grant select,insert on public.rooms to authenticated;
grant select on public.room_members,public.room_messages to authenticated;
grant insert(room_id,sender_id,body) on public.room_messages to authenticated;
create policy own_profile on public.profiles for all to authenticated using (id=(select auth.uid())) with check (id=(select auth.uid()));
create policy private_preferences on public.preferences for all to authenticated using (user_id=(select auth.uid())) with check (user_id=(select auth.uid()));
create policy own_membership on public.room_members for select to authenticated using (user_id=(select auth.uid()));
create policy visible_rooms on public.rooms for select to authenticated using (visibility='public' or owner_id=(select auth.uid()) or id in (select room_id from public.room_members));
create policy create_room on public.rooms for insert to authenticated with check (owner_id=(select auth.uid()));
create policy read_messages on public.room_messages for select to authenticated using (room_id in (select room_id from public.room_members union all select id from public.rooms where owner_id=(select auth.uid())));
create policy send_messages on public.room_messages for insert to authenticated with check (sender_id=(select auth.uid()) and room_id in (select room_id from public.room_members union all select id from public.rooms where owner_id=(select auth.uid())));
alter publication supabase_realtime add table public.room_messages;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('avatars','avatars',false,5242880,array['image/jpeg','image/png','image/webp']);
create policy own_avatar on storage.objects for all to authenticated using (bucket_id='avatars' and (storage.foldername(name))[1]=(select auth.uid())::text) with check (bucket_id='avatars' and (storage.foldername(name))[1]=(select auth.uid())::text);
