-- Environment contracts for all eight custom modules. No provider tokens in public tables.
create type public.mosaic_audience as enum ('everyone','friends','nobody');
create type public.mosaic_provider as enum ('audius','youtube');
create type public.mosaic_message_type as enum ('text','voice','image','video','document','gif','sticker');

-- 1, 4 and 8. Owner manages defaults. Guest, member and admin cannot reconfigure them.
create table public.room_settings (
 room_id uuid primary key references public.rooms on delete cascade,
 voice_mode text not null default 'open' check(voice_mode in ('open','stage')),
 max_speakers integer check(max_speakers>0),
 raise_hand boolean not null default true,
 auto_mute boolean not null default true,
 push_to_talk boolean not null default false,
 speaker_priority boolean not null default false,
 file_limit_bytes bigint not null default 10000000 check(file_limit_bytes between 1 and 10000000),
 allow_download boolean not null default false,
 allow_annotations boolean not null default false,
 allow_individual_view boolean not null default true,
 presenter_mode boolean not null default true,
 file_ttl_seconds integer check(file_ttl_seconds>0),
 slow_mode_seconds integer not null default 0 check(slow_mode_seconds between 0 and 3600),
 blocked_words text[] not null default '{}' check(cardinality(blocked_words)<=100 and octet_length(blocked_words::text)<=4096)
);
create table public.playback_settings (
 room_id uuid references public.rooms on delete cascade,
 provider public.mosaic_provider,
 control_mode text not null default 'permissions' check(control_mode in ('host','permissions','shared')),
 allow_queue boolean not null default true,
 request_approval boolean not null default true,
 queue_limit integer check(queue_limit>0),
 vote_skip boolean not null default true,
 vote_percent smallint not null default 51 check(vote_percent between 1 and 100),
 shuffle boolean not null default false,
 repeat_mode text not null default 'off' check(repeat_mode in ('off','one','all')),
 synchronized_playback boolean not null default true,
 allow_resync boolean not null default true,
 primary key(room_id,provider)
);
create function mosaic_private.seed_room_options() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 insert into public.room_settings(room_id) values(new.id);
 insert into public.playback_settings(room_id,provider) values(new.id,'audius'),(new.id,'youtube');
 return new;
end $$;
revoke all on function mosaic_private.seed_room_options() from public,anon,authenticated;
create trigger room_options after insert on public.rooms for each row execute function mosaic_private.seed_room_options();
insert into public.room_settings(room_id) select id from public.rooms;
insert into public.playback_settings(room_id,provider) select id,unnest(enum_range(null::public.mosaic_provider)) from public.rooms;

-- Settings visible only inside a room, even when a room is publicly listed.
create function public.in_mosaic_room(r uuid) returns boolean
language sql stable security invoker set search_path='' as $$
 select mosaic_private.owns(r) or exists(select from public.room_members where room_id=r and user_id=auth.uid())
$$;
revoke all on function public.in_mosaic_room(uuid) from public,anon;
grant execute on function public.in_mosaic_room(uuid) to authenticated;
alter table public.room_settings enable row level security;
alter table public.playback_settings enable row level security;
revoke all on public.room_settings,public.playback_settings from public,anon,authenticated;
grant select on public.room_settings,public.playback_settings to authenticated;
grant update(voice_mode,max_speakers,raise_hand,auto_mute,push_to_talk,speaker_priority,file_limit_bytes,allow_download,allow_annotations,allow_individual_view,presenter_mode,file_ttl_seconds,slow_mode_seconds,blocked_words) on public.room_settings to authenticated;
grant update(control_mode,allow_queue,request_approval,queue_limit,vote_skip,vote_percent,shuffle,repeat_mode,synchronized_playback,allow_resync) on public.playback_settings to authenticated;
create policy settings_read on public.room_settings for select to authenticated using(public.in_mosaic_room(room_id));
create policy settings_owner on public.room_settings for update to authenticated using(mosaic_private.owns(room_id)) with check(mosaic_private.owns(room_id));
create policy playback_read on public.playback_settings for select to authenticated using(public.in_mosaic_room(room_id));
create policy playback_owner on public.playback_settings for update to authenticated using(mosaic_private.owns(room_id)) with check(mosaic_private.owns(room_id));

-- Session state disappears with session/participant deletion.
alter table public.session_participants
 add column hand_raised_at timestamptz,
 add column stage_speaker boolean not null default false,
 add column speaker_priority smallint not null default 0 check(speaker_priority>=0);
create table public.media_queue (
 id uuid primary key default gen_random_uuid(),
 session_id uuid not null references public.room_sessions on delete cascade,
 provider public.mosaic_provider not null,
 media_id text not null check(length(trim(media_id)) between 1 and 200),
 requester_id uuid references public.profiles on delete set null,
 state text not null check(state in ('pending','queued','playing','skipped','finished','rejected')),
 requested_at timestamptz not null default now(),
 position bigint generated always as identity
);
create index queue_session on public.media_queue(session_id,provider,state,position);
create index queue_requester on public.media_queue(requester_id);
create unique index one_playing_per_provider on public.media_queue(session_id,provider) where state='playing';
create table public.skip_votes (
 item_id uuid references public.media_queue on delete cascade,
 voter_id uuid references public.profiles on delete cascade,
 primary key(item_id,voter_id)
);
create index votes_voter on public.skip_votes(voter_id);

-- 4. Storage stays private. Only a trusted uploader can attach file metadata.
alter table public.room_files add column byte_size bigint check(byte_size between 1 and 10000000),
 add column expires_at timestamptz, add column media_type text;
alter policy read_room_files on public.room_files using(public.in_mosaic_room(room_id) and (expires_at is null or expires_at>now()));
create function mosaic_private.check_room_file() returns trigger language plpgsql security definer set search_path='' as $$
declare cfg public.room_settings%rowtype;
begin
 select * into strict cfg from public.room_settings where room_id=new.room_id;
 if new.byte_size is null or new.byte_size>cfg.file_limit_bytes then raise check_violation using message='file_size'; end if;
 if cfg.file_ttl_seconds is not null then
  new.expires_at:=least(new.expires_at,now()+make_interval(secs=>cfg.file_ttl_seconds));
 end if;
 return new;
end $$;
revoke all on function mosaic_private.check_room_file() from public,anon,authenticated;
create trigger guard_room_file before insert or update of room_id,byte_size,expires_at on public.room_files
 for each row execute function mosaic_private.check_room_file();
create table public.file_presentations (
 file_id uuid primary key references public.room_files on delete cascade,
 presenter_id uuid not null references public.profiles on delete cascade,
 page_no integer not null default 1 check(page_no>0),
 zoom numeric not null default 1 check(zoom between 0.1 and 20),
 annotations jsonb not null default '[]' check(jsonb_typeof(annotations)='array' and octet_length(annotations::text)<=65536)
);
create index presentations_presenter on public.file_presentations(presenter_id);

-- 5, 6, 7. Piggyback on existing self-only preferences RLS. Birthday remains private.
alter table public.preferences
 add column profile_visibility public.mosaic_audience not null default 'friends',
 add column online_visibility public.mosaic_audience not null default 'friends',
 add column last_seen_visibility public.mosaic_audience not null default 'friends',
 add column room_visibility public.mosaic_audience not null default 'friends',
 add column listening_visibility public.mosaic_audience not null default 'friends',
 add column friend_requests public.mosaic_audience not null default 'everyone',
 add column direct_messages public.mosaic_audience not null default 'friends',
 add column room_invites public.mosaic_audience not null default 'friends',
 add column invisible boolean not null default false,
 add column read_receipts boolean not null default false,
 add column typing_indicator boolean not null default true,
 add column message_requests boolean not null default false,
 add column chat_theme text not null default 'system' check(length(chat_theme)<=60),
 add column disappearing_seconds integer check(disappearing_seconds>0),
 add column do_not_disturb boolean not null default false,
 add column quiet_start time, add column quiet_end time,
 add column time_zone text not null default 'Asia/Jakarta',
 add column notification_preview boolean not null default false,
 add column notification_sound text not null default 'system' check(length(notification_sound)<=60),
 add column vibration boolean not null default true,
 add column muted_categories text[] not null default '{}' check(muted_categories <@ array['dm','friend_request','invitation','friend_activity','session','mention','room_chat']),
 add constraint quiet_pair check ((quiet_start is null)=(quiet_end is null));
create table public.room_notification_preferences (
 user_id uuid references public.profiles on delete cascade,
 room_id uuid references public.rooms on delete cascade,
 mode text not null default 'all' check(mode in ('all','mentions','mute')),
 muted_until timestamptz,
 primary key(user_id,room_id)
);
create index notify_room on public.room_notification_preferences(room_id);
alter table public.room_notification_preferences enable row level security;
revoke all on public.room_notification_preferences from public,anon,authenticated;
grant select,insert,delete,update(mode,muted_until) on public.room_notification_preferences to authenticated;
create policy notify_self on public.room_notification_preferences for all to authenticated
 using(user_id=(select auth.uid()) and public.in_mosaic_room(room_id))
 with check(user_id=(select auth.uid()) and public.in_mosaic_room(room_id));

-- Only use the signed-in caller as viewer. Blocks take precedence over all preferences.
create function mosaic_private.audience_allows(target uuid,feature text) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare viewer uuid:=auth.uid(); p public.preferences%rowtype; audience public.mosaic_audience;
begin
 if viewer is null or target is null or not exists(select from public.profiles where id=target) then return false; end if;
 if exists(select from public.blocked_users where (blocker_id,blocked_id) in ((viewer,target),(target,viewer))) then return false; end if;
 select * into p from public.preferences where user_id=target;
 if p.invisible and feature in ('online','last_seen','room','listening') then return false; end if;
 case feature
  when 'accept' then return true;
  when 'profile' then audience:=p.profile_visibility;
  when 'online' then audience:=p.online_visibility;
  when 'last_seen' then audience:=p.last_seen_visibility;
  when 'room' then audience:=p.room_visibility;
  when 'listening' then audience:=p.listening_visibility;
  when 'request' then audience:=coalesce(p.friend_requests,'everyone');
  when 'dm' then audience:=p.direct_messages;
  when 'invite' then audience:=p.room_invites;
  else return false;
 end case;
 return coalesce(audience,'friends')='everyone' or (coalesce(audience,'friends')='friends' and exists(
  select from public.friendships where status='accepted' and (requester_id,recipient_id) in ((viewer,target),(target,viewer))));
end $$;
revoke all on function mosaic_private.audience_allows(uuid,text) from public,anon,authenticated;
grant execute on function mosaic_private.audience_allows(uuid,text) to authenticated;
create policy visible_profiles on public.profiles for select to authenticated using(mosaic_private.audience_allows(id,'profile'));
grant insert(requester_id,recipient_id),update(status),delete on public.friendships to authenticated;
create policy request_friend on public.friendships for insert to authenticated
 with check(requester_id=(select auth.uid()) and status='pending' and mosaic_private.audience_allows(recipient_id,'request'));
create policy accept_friend on public.friendships for update to authenticated
 using(recipient_id=(select auth.uid()) and status='pending' and mosaic_private.audience_allows(requester_id,'accept'))
 with check(recipient_id=(select auth.uid()) and status='accepted');
create policy remove_friend on public.friendships for delete to authenticated
 using((select auth.uid()) in (requester_id,recipient_id));
grant insert,delete on public.blocked_users to authenticated;
create policy block_person on public.blocked_users for insert to authenticated with check(blocker_id=(select auth.uid()));
create policy unblock_person on public.blocked_users for delete to authenticated using(blocker_id=(select auth.uid()));
create function mosaic_private.remove_blocked_friendship() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 delete from public.friendships where (requester_id,recipient_id) in
 ((new.blocker_id,new.blocked_id),(new.blocked_id,new.blocker_id));
 return new;
end $$;
revoke all on function mosaic_private.remove_blocked_friendship() from public,anon,authenticated;
create trigger block_ends_friendship after insert on public.blocked_users for each row execute function mosaic_private.remove_blocked_friendship();

-- 6. Add metadata without allowing clients to claim trusted attachment or moderation state.
alter table public.room_messages
 add column kind public.mosaic_message_type not null default 'text',
 add column reply_to uuid references public.room_messages on delete set null,
 add column edited_at timestamptz, add column expires_at timestamptz,
 add column attachment_ref uuid, add column forwarded boolean not null default false,
 add column pinned_at timestamptz, add column mentions uuid[] not null default '{}' check(cardinality(mentions)<=50);
create index room_messages_reply on public.room_messages(reply_to);
create index room_messages_body on public.room_messages using gin(to_tsvector('simple',body));
alter table public.direct_messages
 add column kind public.mosaic_message_type not null default 'text',
 add column reply_to uuid references public.direct_messages on delete set null,
 add column edited_at timestamptz, add column expires_at timestamptz,
 add column attachment_ref uuid, add column forwarded boolean not null default false,
 add column pinned_at timestamptz, add column mentions uuid[] not null default '{}' check(cardinality(mentions)<=50);
create index direct_messages_reply on public.direct_messages(reply_to);
create index direct_messages_body on public.direct_messages using gin(to_tsvector('simple',body));
alter table public.direct_messages add column read_at timestamptz;
create policy live_dm on public.direct_messages as restrictive for select to authenticated using(expires_at is null or expires_at>now());
create policy live_chat on public.room_messages as restrictive for select to authenticated using(expires_at is null or expires_at>now());
create table public.message_requests (
 sender_id uuid references public.profiles on delete cascade,
 recipient_id uuid references public.profiles on delete cascade,
 status text not null default 'pending' check(status in ('pending','accepted','rejected')),
 created_at timestamptz not null default now(),
 primary key(sender_id,recipient_id),check(sender_id<>recipient_id)
);
create index requests_target on public.message_requests(recipient_id);
create table public.message_reactions (
 id uuid primary key default gen_random_uuid(),
 room_message uuid references public.room_messages on delete cascade,
 direct_message uuid references public.direct_messages on delete cascade,
 user_id uuid not null references public.profiles on delete cascade,
 emoji text not null check(length(emoji) between 1 and 32),
 check(num_nonnulls(room_message,direct_message)=1),
 unique(room_message,user_id,emoji),unique(direct_message,user_id,emoji)
);
create index reaction_user on public.message_reactions(user_id);

-- 8. Moderation log and appeals: writes to the action log are server-only.
create table public.moderation_actions (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null references public.rooms on delete cascade,
 actor_id uuid references public.profiles on delete set null,
 target_id uuid not null references public.profiles on delete cascade,
 action text not null check(action in ('kick','ban','mute','timeout')),
 reason text not null check(length(trim(reason)) between 1 and 500),
 created_at timestamptz not null default now(),
 expires_at timestamptz,revoked_at timestamptz,
 check(action<>'timeout' or expires_at is not null),
 check(expires_at is null or expires_at>created_at)
);
create index actions_room on public.moderation_actions(room_id,target_id);
create index actions_actor on public.moderation_actions(actor_id);
create index actions_target on public.moderation_actions(target_id);
create table public.appeals (
 action_id uuid primary key references public.moderation_actions on delete cascade,
 appellant_id uuid not null references public.profiles on delete cascade,
 statement text not null check(length(trim(statement)) between 1 and 2000),
 status text not null default 'pending' check(status in ('pending','upheld','overturned')),
 created_at timestamptz not null default now()
);
create index appeals_user on public.appeals(appellant_id);
-- Restricted data. Device labels only; no access tokens or credentials here.
create table mosaic_private.account_safety (
 user_id uuid primary key references public.profiles on delete cascade,
 age_group text not null default 'unknown' check(age_group in ('unknown','minor','adult')),
 restricted_until timestamptz, review_required boolean not null default true
);
create table mosaic_private.device_sessions (
 session_id uuid primary key references auth.sessions(id) on delete cascade,
 user_id uuid not null references public.profiles on delete cascade,
 label text not null check(length(label)<=120), last_seen timestamptz not null default now()
);
create index devices_user on mosaic_private.device_sessions(user_id);
alter table mosaic_private.account_safety enable row level security;
alter table mosaic_private.device_sessions enable row level security;
revoke all on mosaic_private.account_safety,mosaic_private.device_sessions from public,anon,authenticated;

alter table public.media_queue enable row level security;
revoke all on public.media_queue from public,anon,authenticated;
grant select on public.media_queue to authenticated;
grant select,insert,update,delete on public.media_queue to service_role;
create policy read_media_queue on public.media_queue for select to authenticated using(exists(select from public.room_sessions s where s.id=session_id and s.ended_at is null));
alter table public.skip_votes enable row level security;
revoke all on public.skip_votes from public,anon,authenticated;
grant select on public.skip_votes to authenticated;
grant select,insert,update,delete on public.skip_votes to service_role;
create policy read_skip_votes on public.skip_votes for select to authenticated using(exists(select from public.media_queue q where q.id=item_id));
alter table public.file_presentations enable row level security;
revoke all on public.file_presentations from public,anon,authenticated;
grant select on public.file_presentations to authenticated;
grant select,insert,update,delete on public.file_presentations to service_role;
create policy read_file_presentations on public.file_presentations for select to authenticated using(exists(select from public.room_files f where f.id=file_id));
alter table public.message_requests enable row level security;
revoke all on public.message_requests from public,anon,authenticated;
grant select on public.message_requests to authenticated;
grant select,insert,update,delete on public.message_requests to service_role;
create policy read_message_requests on public.message_requests for select to authenticated using((select auth.uid()) in (sender_id,recipient_id));
alter table public.message_reactions enable row level security;
revoke all on public.message_reactions from public,anon,authenticated;
grant select on public.message_reactions to authenticated;
grant select,insert,update,delete on public.message_reactions to service_role;
create policy read_message_reactions on public.message_reactions for select to authenticated using(exists(select from public.room_messages m where m.id=room_message) or exists(select from public.direct_messages d where d.id=direct_message));
alter table public.moderation_actions enable row level security;
revoke all on public.moderation_actions from public,anon,authenticated;
grant select on public.moderation_actions to authenticated;
grant select,insert,update,delete on public.moderation_actions to service_role;
create policy read_moderation_actions on public.moderation_actions for select to authenticated using(target_id=(select auth.uid()) or mosaic_private.owns(room_id));
alter table public.appeals enable row level security;
revoke all on public.appeals from public,anon,authenticated;
grant select on public.appeals to authenticated;
grant select,insert,update,delete on public.appeals to service_role;
create policy read_appeals on public.appeals for select to authenticated using(appellant_id=(select auth.uid()));
grant insert(action_id,appellant_id,statement) on public.appeals to authenticated;
create policy appeal_own on public.appeals for insert to authenticated with check(
 appellant_id=(select auth.uid()) and exists(select from public.moderation_actions a where a.id=action_id and a.target_id=(select auth.uid())));
grant insert(reporter_id,target_id,target_type,reason) on public.reports to authenticated;
create policy file_report on public.reports for insert to authenticated with check(reporter_id=(select auth.uid()));

-- Restrictions use server decisions and apply even if an app bypasses UI checks.
create function mosaic_private.unrestricted(r uuid,channel text) returns boolean
language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and not exists(
 select from public.moderation_actions a where a.target_id=auth.uid() and a.room_id=r
 and a.revoked_at is null and (a.expires_at is null or a.expires_at>now())
 and (a.action in ('ban','timeout') or (channel='voice' and a.action='mute')))
$$;
revoke all on function mosaic_private.unrestricted(uuid,text) from public,anon,authenticated;
grant execute on function mosaic_private.unrestricted(uuid,text) to authenticated;
create policy moderation_chat on public.room_messages as restrictive for insert to authenticated
 with check(mosaic_private.unrestricted(room_id,'chat'));

-- Check each write without ever storing banned text outside the protected chat.
create function mosaic_private.before_chat() returns trigger language plpgsql security definer set search_path='' as $$
declare cfg public.room_settings%rowtype; ttl integer;
begin
 if new.sender_id is distinct from auth.uid() and auth.uid() is not null then raise insufficient_privilege; end if;
 perform 1 from public.profiles where id=new.sender_id for update;
 select disappearing_seconds into ttl from public.preferences where user_id=new.sender_id;
 if ttl is not null then new.expires_at:=least(new.expires_at,now()+make_interval(secs=>ttl)); end if;
 if tg_table_name='room_messages' then
  if not (mosaic_private.owns(new.room_id) or exists(select from public.room_members where room_id=new.room_id and user_id=auth.uid()))
   and auth.uid() is not null then raise insufficient_privilege; end if;
  select * into strict cfg from public.room_settings where room_id=new.room_id;
  if exists(select from unnest(cfg.blocked_words) w where length(trim(w))>0 and strpos(lower(new.body),lower(trim(w)))>0)
   then raise check_violation using message='blocked_word'; end if;
  if cfg.slow_mode_seconds>0 and exists(select from public.room_messages where room_id=new.room_id
   and sender_id=new.sender_id and created_at>now()-make_interval(secs=>cfg.slow_mode_seconds))
   then raise check_violation using message='slow_mode'; end if;
  if (select count(*) from public.room_messages where sender_id=new.sender_id and created_at>now()-interval '10 seconds')>=10
   then raise check_violation using message='rate_limited'; end if;
 else
  if (select count(*) from public.direct_messages where sender_id=new.sender_id and created_at>now()-interval '10 seconds')>=10
   then raise check_violation using message='rate_limited'; end if;
 end if;
 return new;
end $$;
revoke all on function mosaic_private.before_chat() from public,anon,authenticated;
create trigger chat_guard before insert on public.room_messages for each row execute function mosaic_private.before_chat();
create trigger dm_guard before insert on public.direct_messages for each row execute function mosaic_private.before_chat();
grant insert(sender_id,recipient_id,body) on public.direct_messages to authenticated;
create policy send_dm on public.direct_messages for insert to authenticated
 with check(sender_id=(select auth.uid()) and mosaic_private.audience_allows(recipient_id,'dm'));

-- Limits are applied separately to each queue, shared controls never bypass an explicit deny.
create function public.playback_allowed(r uuid,source public.mosaic_provider)
returns boolean language sql stable security invoker set search_path='' as $$
 select coalesce((select mosaic_private.unrestricted(r,'playback') and
 case when mosaic_private.owns(r) then true when cfg.control_mode='host' then false
 when cfg.control_mode='permissions' then public.room_can(r,'control_playback')
 else coalesce(
  (select allowed from public.room_member_permissions where room_id=r and user_id=auth.uid() and capability='control_playback'),
  (select allowed from public.room_role_permissions where room_id=r and capability='control_playback' and role in
   (select role from public.room_members where room_id=r and user_id=auth.uid())),true) end
 from public.playback_settings cfg where cfg.room_id=r and cfg.provider=source),false)
$$;
revoke all on function public.playback_allowed(uuid,public.mosaic_provider) from public,anon;
grant execute on function public.playback_allowed(uuid,public.mosaic_provider) to authenticated;

-- Queue admission uses a row lock shared with changes to the same provider's rules.
create function mosaic_private.queue_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare r uuid; cfg public.playback_settings%rowtype;
begin
 select room_id into strict r from public.room_sessions where id=new.session_id and ended_at is null for share;
 select * into strict cfg from public.playback_settings where room_id=r and provider=new.provider for update;
 if not cfg.allow_queue then raise insufficient_privilege; end if;
 if cfg.queue_limit is not null and (select count(*) from public.media_queue
  where session_id=new.session_id and provider=new.provider and state in ('pending','queued'))>=cfg.queue_limit then
  raise check_violation using message='queue_full';
 end if;
 new.state:=case when cfg.request_approval then 'pending' else 'queued' end;
 return new;
end $$;
revoke all on function mosaic_private.queue_guard() from public,anon,authenticated;
create trigger enforce_queue before insert on public.media_queue for each row execute function mosaic_private.queue_guard();
grant insert(session_id,provider,media_id,requester_id) on public.media_queue to authenticated;
create policy queue_request on public.media_queue for insert to authenticated with check(
 requester_id=(select auth.uid()) and exists(select from public.room_sessions s join public.session_participants p on p.session_id=s.id
 where s.id=media_queue.session_id and s.ended_at is null and p.user_id=(select auth.uid())
 and public.room_can(s.room_id,'request_song') and mosaic_private.unrestricted(s.room_id,'playback')));
grant insert on public.skip_votes to authenticated;
create policy cast_skip on public.skip_votes for insert to authenticated with check(
 voter_id=(select auth.uid()) and exists(select from public.media_queue q
 join public.room_sessions s on s.id=q.session_id
 join public.session_participants p on p.session_id=s.id
 join public.playback_settings cfg on cfg.room_id=s.room_id and cfg.provider=q.provider
 where q.id=item_id and q.state='playing' and cfg.vote_skip and p.user_id=(select auth.uid()) and s.ended_at is null
 and mosaic_private.unrestricted(s.room_id,'playback')));

-- Voice is admission state only. LiveKit token generation must check this on the server.
alter table public.session_participants add column mic_granted boolean not null default false;
create function mosaic_private.mic_request(sid uuid, target uuid, op text) returns void
language plpgsql security definer set search_path='' as $$
declare r uuid; cfg public.room_settings%rowtype; speaker boolean; actor uuid:=auth.uid();
begin
 if actor is null or target is null then raise insufficient_privilege; end if;
 select room_id into strict r from public.room_sessions where id=sid and ended_at is null for share;
 select * into strict cfg from public.room_settings where room_id=r for update;
 select stage_speaker into strict speaker from public.session_participants where session_id=sid and user_id=target for update;
 if op in ('promote','demote') then
  if not mosaic_private.owns(r) then raise insufficient_privilege; end if;
  update public.session_participants set stage_speaker=(op='promote'),hand_raised_at=null,
   mic_granted=false where session_id=sid and user_id=target;
  return;
 end if;
 if actor<>target then raise insufficient_privilege; end if;
 if op='release' then
  update public.session_participants set mic_granted=false,hand_raised_at=null where session_id=sid and user_id=actor;
  return;
 end if;
 if not mosaic_private.unrestricted(r,'voice') or not (mosaic_private.owns(r) or
  exists(select from public.room_members m where m.room_id=r and m.user_id=actor and coalesce(
   (select allowed from public.room_member_permissions where room_id=r and user_id=actor and capability='voice'),
   (select allowed from public.room_role_permissions where room_id=r and role=m.role and capability='voice'),true)))
 then raise insufficient_privilege; end if;
 if op='raise' and cfg.raise_hand then
  update public.session_participants set hand_raised_at=now() where session_id=sid and user_id=actor;
 elsif op='speak' then
  if cfg.voice_mode='stage' and not (speaker or mosaic_private.owns(r)) then raise insufficient_privilege; end if;
  if cfg.max_speakers is not null and (select count(*) from public.session_participants
   where session_id=sid and mic_granted and user_id<>actor)>=cfg.max_speakers then
   raise check_violation using message='speaker_limit';
  end if;
  update public.session_participants set mic_granted=true,hand_raised_at=null where session_id=sid and user_id=actor;
 else raise insufficient_privilege;
 end if;
end $$;
revoke all on function mosaic_private.mic_request(uuid,uuid,text) from public,anon,authenticated;
grant execute on function mosaic_private.mic_request(uuid,uuid,text) to authenticated;
create function public.room_voice_action(p_session uuid,p_target uuid,p_action text) returns void
language sql security invoker set search_path='' as $$
 select mosaic_private.mic_request(p_session,p_target,p_action)
$$;
revoke all on function public.room_voice_action(uuid,uuid,text) from public,anon;
grant execute on function public.room_voice_action(uuid,uuid,text) to authenticated;

-- Changing live voice limits resets grants, never activates someone's microphone.
create function mosaic_private.reset_mics() returns trigger language plpgsql security definer set search_path='' as $$
begin
 update public.session_participants set mic_granted=false where session_id in
 (select id from public.room_sessions where room_id=new.room_id and ended_at is null);
 return new;
end $$;
revoke all on function mosaic_private.reset_mics() from public,anon,authenticated;
create trigger voice_config after update of voice_mode,max_speakers on public.room_settings
 for each row execute function mosaic_private.reset_mics();

-- Notification delivery checks. Only the future sender service can query other users.
create function public.notification_allowed(recipient uuid,category text,r uuid default null)
returns boolean language plpgsql stable security invoker set search_path='' as $$
declare p public.preferences%rowtype; pref public.room_notification_preferences%rowtype; local_time time;
begin
 select * into p from public.preferences where user_id=recipient;
 if p.do_not_disturb or category=any(p.muted_categories) then return false; end if;
 if p.quiet_start is not null then
  local_time:=(now() at time zone p.time_zone)::time;
  if (case when p.quiet_start<p.quiet_end then local_time>=p.quiet_start and local_time<p.quiet_end
    else local_time>=p.quiet_start or local_time<p.quiet_end end) then return false; end if;
 end if;
 select * into pref from public.room_notification_preferences where user_id=recipient and room_id=r;
 if pref.mode='mute' or pref.muted_until>now() or (pref.mode='mentions' and category<>'mention') then return false; end if;
 return true;
exception when invalid_parameter_value then return false;
end $$;
revoke all on function public.notification_allowed(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.notification_allowed(uuid,text,uuid) to service_role;
grant select on public.preferences,public.room_notification_preferences to service_role;

-- Drop active participation on removal. Keep voice privileges fail-closed on moderation.
create function mosaic_private.enforce_room_action() returns trigger language plpgsql security definer set search_path='' as $$
declare owner uuid;
begin
 select owner_id into strict owner from public.rooms where id=new.room_id for update;
 if owner=new.target_id then raise insufficient_privilege; end if;
 if new.action in ('kick','ban') then
  delete from public.session_participants where user_id=new.target_id and session_id in
   (select id from public.room_sessions where room_id=new.room_id and ended_at is null);
  delete from public.room_invites where room_id=new.room_id and recipient_id=new.target_id;
  delete from public.room_members where room_id=new.room_id and user_id=new.target_id;
  update public.room_sessions s set ended_at=greatest(started_at,clock_timestamp())
   where s.room_id=new.room_id and ended_at is null and not exists(select from public.session_participants where session_id=s.id);
 else
  update public.session_participants set mic_granted=false,hand_raised_at=null
   where user_id=new.target_id and session_id in (select id from public.room_sessions where room_id=new.room_id and ended_at is null);
 end if;
 return new;
end $$;
revoke all on function mosaic_private.enforce_room_action() from public,anon,authenticated;
create trigger act_on_moderation after insert on public.moderation_actions for each row execute function mosaic_private.enforce_room_action();

create function mosaic_private.check_room_ban() returns trigger language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.rooms where id=new.room_id for update;
 if exists(select from public.moderation_actions where target_id=new.user_id and room_id=new.room_id and action='ban'
  and revoked_at is null and (expires_at is null or expires_at>now())) then raise insufficient_privilege; end if;
 return new;
end $$;
revoke all on function mosaic_private.check_room_ban() from public,anon,authenticated;
create trigger room_ban before insert or update of user_id,room_id on public.room_members
 for each row execute function mosaic_private.check_room_ban();

-- A backend should also recheck active membership, device status and provider rights
-- before issuing any token. Credential issuance and provider calls are outside this migration.
