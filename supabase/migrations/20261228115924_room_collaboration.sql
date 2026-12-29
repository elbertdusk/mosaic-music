-- Authenticated room collaboration. Notifications carry no content or contact data.
alter table public.session_participants add column typing_until timestamptz;
alter table public.room_messages add column removed_at timestamptz;
alter table public.file_presentations
 add column session_id uuid references public.room_sessions on delete cascade,
 add column changed_at timestamptz not null default now();
create index presentation_session on public.file_presentations(session_id);

-- Publish only an invalidation, never a user's name, draft text, pointer or object path.
create table public.room_signals (
 id uuid primary key default gen_random_uuid(),
 room_id uuid not null unique references public.rooms on delete cascade,
 kind text not null,
 changed_at timestamptz not null default clock_timestamp()
);
alter table public.room_signals enable row level security;
revoke all on public.room_signals from public,anon,authenticated,service_role;
grant select on public.room_signals to authenticated;
create policy room_signal_read on public.room_signals for select to authenticated
 using(public.in_mosaic_room(room_id) and mosaic_private.unrestricted(room_id,'room'));
alter publication supabase_realtime add table public.room_signals;

create function mosaic_private.signal_room(r uuid,kind text) returns void
language sql security definer set search_path='' as $$
 insert into public.room_signals(room_id,kind)
  select id,$2 from public.rooms where id=r
 on conflict(room_id) do update set kind=excluded.kind,changed_at=clock_timestamp()
$$;
revoke all on function mosaic_private.signal_room(uuid,text) from public,anon,authenticated,service_role;

create function mosaic_private.room_change() returns trigger
language plpgsql security definer set search_path='' as $$
declare r uuid;
begin
 if tg_table_name='session_participants' then
  select room_id into r from public.room_sessions where id=coalesce(new.session_id,old.session_id);
  if tg_op='DELETE' then
   delete from public.file_presentations where session_id=old.session_id and presenter_id=old.user_id;
  end if;
 else
  r:=coalesce(new.room_id,old.room_id);
 end if;
 if r is not null then perform mosaic_private.signal_room(r,tg_argv[0]); end if;
 return null;
end $$;
revoke all on function mosaic_private.room_change() from public,anon,authenticated,service_role;
create trigger room_roster_change after insert or delete or update of typing_until,hand_raised_at,stage_speaker,mic_granted,reconnect_until
 on public.session_participants for each row execute function mosaic_private.room_change('people');
create trigger room_upload_change after insert or update or delete on public.room_files
 for each row execute function mosaic_private.room_change('files');
create trigger room_settings_change after update on public.room_settings
 for each row execute function mosaic_private.room_change('settings');
create trigger room_roles_change after update of role on public.room_members
 for each row execute function mosaic_private.room_change('settings');

-- Safe lobby for shared unlisted IDs and private invitations. No chat or roster
-- is supplied until admission. Recheck all admission rules in enter_room.
create function mosaic_private.room_lobby(p_room uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare
 r public.rooms%rowtype; u uuid:=auth.uid(); sid uuid; my_role text;
 capabilities jsonb; joined boolean;
begin
 if not mosaic_private.current_login() then raise insufficient_privilege; end if;
 select * into r from public.rooms where id=p_room;
 if not found then return null; end if;
 if r.owner_id=u then my_role:='owner';
 else select role::text into my_role from public.room_members where room_id=p_room and user_id=u; end if;
 if my_role is null and (not mosaic_private.unrestricted(r.id,'join') or
  (r.visibility='private' and not exists(
   select from public.room_invites where room_id=r.id and recipient_id=u and expires_at>now()
  ))) then return null; end if;
 select id into sid from public.room_sessions where room_id=p_room and ended_at is null;
 select exists(select from public.session_participants where session_id=sid and user_id=u)
  into joined;
 select jsonb_object_agg(c::text, public.room_can(r.id,c::text)) into capabilities
  from unnest(enum_range(null::public.mosaic_capability)) c;
 return jsonb_build_object('id',r.id,'title',r.title,'lifetime',r.lifetime,'visibility',r.visibility,
  'role',my_role,'capacity',r.capacity,'session_id',sid,'joined',joined,
  'restricted',not mosaic_private.unrestricted(r.id,'join'),'permissions',capabilities,
  'connected',mosaic_private.connected(r.id,sid,u),
  'occupancy',(select count(*) from public.session_participants where session_id=sid));
end $$;

create function mosaic_private.room_roster(p_room uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare uid uuid:=auth.uid(); sid uuid; owner uuid;
begin
 if not mosaic_private.current_login() or not mosaic_private.unrestricted(p_room,'room')
  or not public.in_mosaic_room(p_room) then raise insufficient_privilege; end if;
 select owner_id into owner from public.rooms where id=p_room;
 select id into sid from public.room_sessions where room_id=p_room and ended_at is null;
 return coalesce((
  select jsonb_agg(jsonb_build_object(
   'user_id',m.user_id,'role',m.role,'active',p.user_id is not null and p.reconnect_until is null,
   'hand',p.hand_raised_at is not null,'speaker',coalesce(p.stage_speaker,false),
   'mic',coalesce(p.mic_granted,false),'typing_until',p.typing_until,
   'name',case when m.user_id=uid or mosaic_private.audience_allows(m.user_id,'profile')
      then pr.display_name else initcap(m.role)||' '||upper(left(m.user_id::text,4)) end
  ) order by (m.user_id=owner) desc,(p.user_id is not null) desc,m.user_id)
  from (
   select owner as user_id,'owner' as role union all
   select user_id,role::text from public.room_members where room_id=p_room and user_id<>owner
  ) m
  join public.profiles pr on pr.id=m.user_id
  left join public.session_participants p on p.user_id=m.user_id and p.session_id=sid
  where uid=owner or p.user_id is not null or m.user_id in (uid,owner)
 ),'[]'::jsonb);
end $$;

create function mosaic_private.invite_to_room(p_room uuid,p_recipient uuid) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
 perform 1 from public.rooms where id=p_room and owner_id<>p_recipient for share;
 if not found or not mosaic_private.current_login() or u=p_recipient
  or not public.room_can(p_room,'invite') or not mosaic_private.unrestricted(p_room,'invite')
  or not mosaic_private.audience_allows(p_recipient,'invite')
  or exists(select from public.room_members where room_id=p_room and user_id=p_recipient)
  or exists(select from public.moderation_actions where room_id=p_room and target_id=p_recipient
   and action='ban' and revoked_at is null and (expires_at is null or expires_at>now()))
 then raise insufficient_privilege; end if;
 if not mosaic_private.take_slot('invite',10) then raise check_violation using message='rate_limited'; end if;
 insert into public.room_invites(room_id,recipient_id,expires_at) values(p_room,p_recipient,now()+interval '1 day')
 on conflict(room_id,recipient_id) do update set expires_at=excluded.expires_at
  where public.room_invites.expires_at<=now();
 if found then
  insert into public.notifications(user_id,room_id,kind) values(p_recipient,p_room,'invitation');
 end if;
end $$;

create function mosaic_private.set_room_override(p_room uuid,p_capability public.mosaic_capability,
 p_allowed boolean,p_role public.mosaic_role,p_user uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.rooms where id=p_room and owner_id=auth.uid() for update;
 if not found or not mosaic_private.current_login() or num_nonnulls(p_user,p_role)<>1 or p_user=auth.uid()
 then raise insufficient_privilege; end if;
 if p_role is not null then
  if p_allowed is null then
   delete from public.room_role_permissions where room_id=p_room and role=p_role and capability=p_capability;
  else
   insert into public.room_role_permissions values(p_room,p_role,p_capability,p_allowed)
    on conflict (room_id,role,capability) do update set allowed=excluded.allowed;
  end if;
 else
  if p_allowed is null then
   delete from public.room_member_permissions where room_id=p_room and user_id=p_user and capability=p_capability;
  else
   insert into public.room_member_permissions values(p_room,p_user,p_capability,p_allowed)
    on conflict (room_id,user_id,capability) do update set allowed=excluded.allowed;
  end if;
 end if;
 perform mosaic_private.signal_room(p_room,'settings');
end $$;

-- Typing is opt-in and automatically expires. No keystrokes or drafts cross the network.
create function mosaic_private.set_room_typing(p_room uuid) returns void
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); sid uuid;
begin
 if not mosaic_private.current_login() or not public.room_can(p_room,'chat')
  or not exists(select from public.preferences where user_id=u and typing_indicator and not invisible)
 then return; end if;
 select id into sid from public.room_sessions where room_id=p_room and ended_at is null;
 if not mosaic_private.connected(p_room,sid,u) then return; end if;
 update public.session_participants set typing_until=now()+interval '5 seconds'
  where session_id=sid and user_id=u and (typing_until is null or typing_until<=now()+interval '2 seconds');
end $$;

create function mosaic_private.post_room_message(p_room uuid,p_body text,p_reply uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); sid uuid; mid uuid; mentioned uuid[];
begin
 select s.id into sid from public.rooms r join public.room_sessions s on s.room_id=r.id
  where r.id=p_room and s.ended_at is null for share of r;
 if not mosaic_private.current_login() or not mosaic_private.connected(p_room,sid,u)
  or not public.room_can(p_room,'chat') then raise insufficient_privilege; end if;
 if p_body is null or length(trim(p_body)) not between 1 and 4000 then
  raise invalid_parameter_value; end if;
 if p_reply is not null and not exists(select from public.room_messages where id=p_reply and room_id=p_room
  and removed_at is null and (expires_at is null or expires_at>now())) then raise insufficient_privilege; end if;
 select coalesce(array_agg(id),'{}'::uuid[]) into mentioned from (
  select distinct pr.id from regexp_matches(lower(p_body),'(?:^|[[:space:]])@([a-z0-9_]{3,24})\M','g') handles
   join public.profiles pr on pr.username=handles[1]
   join public.session_participants p on p.user_id=pr.id and p.session_id=sid
   where pr.id<>u and mosaic_private.audience_allows(pr.id,'profile') limit 50
 ) people;
 insert into public.room_messages(room_id,sender_id,body,reply_to,mentions)
 values(p_room,u,trim(p_body),p_reply,mentioned) returning id into mid;
 update public.session_participants set typing_until=null
  where session_id=sid and user_id=u and typing_until is not null;
 insert into public.notifications(user_id,room_id,kind)
 select person,p_room,category from (
  select person,case when person=any(mentioned) then 'mention' else 'room_chat' end category
   from (select owner_id as person from public.rooms where id=p_room union
         select user_id from public.room_members where room_id=p_room) members
  where person<>u and not exists(select from public.blocked_users
   where (blocker_id,blocked_id) in ((person,u),(u,person)))
 ) candidates where public.notification_allowed(person,category,p_room);
 return mid;
end $$;

create function mosaic_private.room_message_action(p_message uuid,p_action text,p_value text)
returns void language plpgsql security definer set search_path='' as $$
declare
 u uuid:=auth.uid(); sid uuid; m public.room_messages%rowtype; r uuid; manage boolean;
begin
 select room_id into r from public.room_messages where id=p_message;
 select s.id into sid from public.rooms rm join public.room_sessions s on s.room_id=rm.id
  where rm.id=r and s.ended_at is null for share of rm;
 if not mosaic_private.current_login() or not mosaic_private.connected(r,sid,u)
 then raise insufficient_privilege; end if;
 select * into m from public.room_messages where id=p_message and room_id=r and removed_at is null
  and (expires_at is null or expires_at>now()) for update;
 if not found then raise insufficient_privilege; end if;
 if not mosaic_private.take_slot('room_actions',40) then raise check_violation using message='rate_limited'; end if;
 manage:=public.room_can(r,'edit_room');
 if p_action='edit' and m.sender_id=u and public.room_can(r,'chat') and m.kind='text' then
  if p_value is null or length(trim(p_value)) not between 1 and 4000 then raise invalid_parameter_value; end if;
  if exists(select from public.room_settings cfg cross join lateral unnest(cfg.blocked_words) w
    where cfg.room_id=r and length(trim(w))>0 and strpos(lower(p_value),lower(trim(w)))>0)
   then raise check_violation using message='blocked_word'; end if;
  update public.room_messages set body=trim(p_value),edited_at=now(),mentions='{}' where id=m.id;
 elsif p_action='remove' and (m.sender_id=u or public.room_can(r,'kick')) then
  update public.room_messages set body='Message removed',removed_at=now(),pinned_at=null,
    mentions='{}',reply_to=null,attachment_ref=null where id=m.id;
  delete from public.message_reactions where room_message=m.id;
 elsif p_action in ('pin','unpin') and manage then
  update public.room_messages set pinned_at=case when p_action='pin' then now() end where id=m.id;
 elsif p_action='react' and public.room_can(r,'chat') and p_value in ('❤️','🙌','😂','🔥','👍','😮') then
  delete from public.message_reactions where room_message=m.id and user_id=u and emoji=p_value;
  if not found then insert into public.message_reactions(room_message,user_id,emoji) values(m.id,u,p_value); end if;
  perform mosaic_private.signal_room(r,'chat');
 else raise insufficient_privilege;
 end if;
end $$;

-- Bound originals and retain the existing mandatory reservation and metadata checks.
create or replace function mosaic_private.can_upload(r uuid,bytes integer,mime text) returns boolean
language sql stable security invoker set search_path='' as $$
 select mosaic_private.current_login() and public.room_can(r,'upload_file')
 and mime in ('image/jpeg','image/png','image/webp','application/pdf','video/mp4','audio/mp4','audio/wav','text/plain')
 and exists(
  select from public.room_settings cfg join public.room_sessions s on s.room_id=cfg.room_id
  where cfg.room_id=r and bytes between 1 and cfg.file_limit_bytes and s.ended_at is null
   and mosaic_private.connected(r,s.id,auth.uid()))
$$;

create function mosaic_private.present_room_file(p_file uuid,p_page integer,p_zoom numeric,p_annotations jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare
 u uuid:=auth.uid(); r uuid; sid uuid; cfg public.room_settings%rowtype; mark jsonb; is_host boolean;
begin
 select f.room_id,s.id into r,sid from public.room_files f
 join public.rooms rm on rm.id=f.room_id join public.room_sessions s on s.room_id=rm.id
 where f.id=p_file and (f.expires_at is null or f.expires_at>now()) and s.ended_at is null
 for update of rm;
 if not found or not mosaic_private.current_login() or not mosaic_private.connected(r,sid,u)
 then raise insufficient_privilege; end if;
 select * into strict cfg from public.room_settings where room_id=r;
 is_host:=public.room_can(r,'edit_room');
 if not is_host and (not public.room_can(r,'upload_file') or not exists(
  select from public.room_files where id=p_file and uploaded_by=u
 ) or exists(select from public.file_presentations where file_id=p_file and presenter_id<>u))
 then raise insufficient_privilege; end if;
 if p_page=0 then
  delete from public.file_presentations where file_id=p_file;
 else
  if not cfg.presenter_mode or not cfg.allow_download then raise insufficient_privilege; end if;
  if p_page is null or p_page not between 1 and 10000 or p_zoom is null or p_zoom not between 1 and 5
    or jsonb_typeof(p_annotations) is distinct from 'array' or jsonb_array_length(p_annotations)>100
    or octet_length(p_annotations::text)>8192
  then raise invalid_parameter_value; end if;
  if not cfg.allow_annotations and p_annotations<>'[]'::jsonb then raise insufficient_privilege; end if;
  for mark in select value from jsonb_array_elements(p_annotations) loop
   if jsonb_typeof(mark) is distinct from 'array' or jsonb_array_length(mark)<>2
     or jsonb_typeof(mark->0)<>'number' or jsonb_typeof(mark->1)<>'number'
     or (mark->>0)::numeric not between 0 and 1 or (mark->>1)::numeric not between 0 and 1
    then raise invalid_parameter_value; end if;
  end loop;
  if not mosaic_private.take_slot('presentation',90) then raise check_violation using message='rate_limited'; end if;
  insert into public.file_presentations(file_id,presenter_id,page_no,zoom,annotations,session_id)
   values(p_file,u,p_page,p_zoom,p_annotations,sid)
   on conflict(file_id) do update set presenter_id=u,page_no=p_page,zoom=p_zoom,
    annotations=p_annotations,session_id=sid,changed_at=clock_timestamp();
 end if;
 perform mosaic_private.signal_room(r,'presentation');
end $$;

create function public.get_room_lobby(p_room uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
 select mosaic_private.room_lobby(p_room)
$$;
revoke all on function public.get_room_lobby(uuid),
 mosaic_private.room_lobby(uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_room_lobby(uuid),
 mosaic_private.room_lobby(uuid) to authenticated;

create function public.room_roster(p_room uuid)
returns jsonb language sql stable security invoker set search_path='' as $$
 select mosaic_private.room_roster(p_room)
$$;
revoke all on function public.room_roster(uuid),
 mosaic_private.room_roster(uuid) from public,anon,authenticated,service_role;
grant execute on function public.room_roster(uuid),
 mosaic_private.room_roster(uuid) to authenticated;

create function public.invite_to_room(p_room uuid,p_recipient uuid)
returns void language sql security invoker set search_path='' as $$
 select mosaic_private.invite_to_room(p_room,p_recipient)
$$;
revoke all on function public.invite_to_room(uuid,uuid),
 mosaic_private.invite_to_room(uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.invite_to_room(uuid,uuid),
 mosaic_private.invite_to_room(uuid,uuid) to authenticated;

create function public.set_room_override(p_room uuid,p_capability public.mosaic_capability,p_allowed boolean,p_role public.mosaic_role,p_user uuid)
returns void language sql security invoker set search_path='' as $$
 select mosaic_private.set_room_override(p_room,p_capability,p_allowed,p_role,p_user)
$$;
revoke all on function public.set_room_override(uuid,public.mosaic_capability,boolean,public.mosaic_role,uuid),
 mosaic_private.set_room_override(uuid,public.mosaic_capability,boolean,public.mosaic_role,uuid) from public,anon,authenticated,service_role;
grant execute on function public.set_room_override(uuid,public.mosaic_capability,boolean,public.mosaic_role,uuid),
 mosaic_private.set_room_override(uuid,public.mosaic_capability,boolean,public.mosaic_role,uuid) to authenticated;

create function public.set_room_typing(p_room uuid)
returns void language sql security invoker set search_path='' as $$
 select mosaic_private.set_room_typing(p_room)
$$;
revoke all on function public.set_room_typing(uuid),
 mosaic_private.set_room_typing(uuid) from public,anon,authenticated,service_role;
grant execute on function public.set_room_typing(uuid),
 mosaic_private.set_room_typing(uuid) to authenticated;

create function public.post_room_message(p_room uuid,p_body text,p_reply uuid)
returns uuid language sql security invoker set search_path='' as $$
 select mosaic_private.post_room_message(p_room,p_body,p_reply)
$$;
revoke all on function public.post_room_message(uuid,text,uuid),
 mosaic_private.post_room_message(uuid,text,uuid) from public,anon,authenticated,service_role;
grant execute on function public.post_room_message(uuid,text,uuid),
 mosaic_private.post_room_message(uuid,text,uuid) to authenticated;

create function public.room_message_action(p_message uuid,p_action text,p_value text)
returns void language sql security invoker set search_path='' as $$
 select mosaic_private.room_message_action(p_message,p_action,p_value)
$$;
revoke all on function public.room_message_action(uuid,text,text),
 mosaic_private.room_message_action(uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.room_message_action(uuid,text,text),
 mosaic_private.room_message_action(uuid,text,text) to authenticated;

create function public.present_room_file(p_file uuid,p_page integer,p_zoom numeric,p_annotations jsonb)
returns void language sql security invoker set search_path='' as $$
 select mosaic_private.present_room_file(p_file,p_page,p_zoom,p_annotations)
$$;
revoke all on function public.present_room_file(uuid,integer,numeric,jsonb),
 mosaic_private.present_room_file(uuid,integer,numeric,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.present_room_file(uuid,integer,numeric,jsonb),
 mosaic_private.present_room_file(uuid,integer,numeric,jsonb) to authenticated;

