-- Development schema only. All writes go through a trusted backend pending feature tests.
create table public.friendships (
 requester_id uuid not null references public.profiles on delete cascade,
 recipient_id uuid not null references public.profiles on delete cascade,
 status text not null default 'pending' check(status in ('pending','accepted')),
 created_at timestamptz not null default now(),
 primary key(requester_id,recipient_id), check(requester_id<>recipient_id)
);
create unique index one_friendship_per_pair on public.friendships(least(requester_id,recipient_id),greatest(requester_id,recipient_id));
create index friendships_recipient on public.friendships(recipient_id);
create table public.blocked_users (
 blocker_id uuid references public.profiles on delete cascade,
 blocked_id uuid references public.profiles on delete cascade,
 primary key(blocker_id,blocked_id), check(blocker_id<>blocked_id)
);
create index blocks_target on public.blocked_users(blocked_id);
create table public.direct_messages (
 id uuid primary key default gen_random_uuid(),
 sender_id uuid not null references public.profiles on delete cascade,
 recipient_id uuid not null references public.profiles on delete cascade,
 body text not null check(length(trim(body)) between 1 and 4000),
 created_at timestamptz not null default now(), check(sender_id<>recipient_id)
);
create index dm_sender on public.direct_messages(sender_id,recipient_id,created_at);
create index dm_recipient on public.direct_messages(recipient_id,created_at);
create table public.room_invites (
 room_id uuid references public.rooms on delete cascade,
 recipient_id uuid references public.profiles on delete cascade,
 expires_at timestamptz not null,
 primary key(room_id,recipient_id)
);
create index invite_recipient on public.room_invites(recipient_id);
create table public.room_sessions (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.rooms on delete cascade,
 started_at timestamptz not null default now(),
 ended_at timestamptz check(ended_at>=started_at)
);
create index sessions_room on public.room_sessions(room_id);
create table public.room_files (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.rooms on delete cascade,
 uploaded_by uuid references public.profiles on delete set null,
 object_path text not null unique,
 created_at timestamptz not null default now()
);
create index files_room on public.room_files(room_id);
create index files_uploader on public.room_files(uploaded_by);
create table public.room_playlists (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.rooms on delete cascade,
 title text not null check(length(trim(title)) between 1 and 100)
);
create index playlists_room on public.room_playlists(room_id);
create table public.playlist_items (
 playlist_id uuid references public.room_playlists on delete cascade,
 position integer check(position>=0),
 provider text not null, media_id text not null,
 primary key(playlist_id,position)
);
create table public.notifications (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references public.profiles on delete cascade,
 kind text not null, created_at timestamptz not null default now(), read_at timestamptz
);
create index notifications_user on public.notifications(user_id,created_at);
create table public.reports (
 id uuid primary key default gen_random_uuid(),
 reporter_id uuid references public.profiles on delete set null,
 target_id uuid not null, target_type text not null check(target_type in ('user','room','room_message','direct_message','file')),
 reason text not null check(length(trim(reason)) between 1 and 2000), created_at timestamptz not null default now()
);
create index reports_reporter on public.reports(reporter_id);
alter table public.friendships enable row level security;
revoke all on public.friendships from public,anon,authenticated;
grant select,insert,update,delete on public.friendships to service_role;
grant select on public.friendships to authenticated;
create policy read_friendships on public.friendships for select to authenticated using (requester_id=(select auth.uid()) or recipient_id=(select auth.uid()));
alter table public.blocked_users enable row level security;
revoke all on public.blocked_users from public,anon,authenticated;
grant select,insert,update,delete on public.blocked_users to service_role;
grant select on public.blocked_users to authenticated;
create policy read_blocked_users on public.blocked_users for select to authenticated using (blocker_id=(select auth.uid()));
alter table public.direct_messages enable row level security;
revoke all on public.direct_messages from public,anon,authenticated;
grant select,insert,update,delete on public.direct_messages to service_role;
grant select on public.direct_messages to authenticated;
create policy read_direct_messages on public.direct_messages for select to authenticated using (sender_id=(select auth.uid()) or recipient_id=(select auth.uid()));
alter table public.room_invites enable row level security;
revoke all on public.room_invites from public,anon,authenticated;
grant select,insert,update,delete on public.room_invites to service_role;
grant select on public.room_invites to authenticated;
create policy read_room_invites on public.room_invites for select to authenticated using (recipient_id=(select auth.uid()) and expires_at>now());
alter table public.room_sessions enable row level security;
revoke all on public.room_sessions from public,anon,authenticated;
grant select,insert,update,delete on public.room_sessions to service_role;
grant select on public.room_sessions to authenticated;
create policy read_room_sessions on public.room_sessions for select to authenticated using (room_id in (select room_id from public.room_members union all select id from public.rooms where owner_id=(select auth.uid())));
alter table public.room_files enable row level security;
revoke all on public.room_files from public,anon,authenticated;
grant select,insert,update,delete on public.room_files to service_role;
grant select on public.room_files to authenticated;
create policy read_room_files on public.room_files for select to authenticated using (room_id in (select room_id from public.room_members union all select id from public.rooms where owner_id=(select auth.uid())));
alter table public.room_playlists enable row level security;
revoke all on public.room_playlists from public,anon,authenticated;
grant select,insert,update,delete on public.room_playlists to service_role;
grant select on public.room_playlists to authenticated;
create policy read_room_playlists on public.room_playlists for select to authenticated using (room_id in (select room_id from public.room_members union all select id from public.rooms where owner_id=(select auth.uid())));
alter table public.playlist_items enable row level security;
revoke all on public.playlist_items from public,anon,authenticated;
grant select,insert,update,delete on public.playlist_items to service_role;
grant select on public.playlist_items to authenticated;
create policy read_playlist_items on public.playlist_items for select to authenticated using (playlist_id in (select id from public.room_playlists));
alter table public.notifications enable row level security;
revoke all on public.notifications from public,anon,authenticated;
grant select,insert,update,delete on public.notifications to service_role;
grant select on public.notifications to authenticated;
create policy read_notifications on public.notifications for select to authenticated using (user_id=(select auth.uid()));
alter table public.reports enable row level security;
revoke all on public.reports from public,anon,authenticated;
grant select,insert,update,delete on public.reports to service_role;
create policy reports_backend_only on public.reports for all to authenticated using (false) with check (false);
