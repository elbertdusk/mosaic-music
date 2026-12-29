-- Client RPCs derive identity from the session. All privileged bodies are private.
alter table public.preferences add column onboarding_complete boolean not null default false;
alter table public.notifications add column actor_id uuid references public.profiles on delete set null;
create index notifications_actor on public.notifications(actor_id);
alter publication supabase_realtime add table public.notifications,public.direct_messages,public.friendships,public.room_invites;

create function mosaic_private.username_available(p_username text) returns boolean
language sql stable security definer set search_path='' as $$
 select mosaic_private.current_login() and p_username ~ '^[a-z0-9_]{3,24}$'
 and not exists(select from public.profiles where username=p_username and id<>auth.uid())
$$;
create function public.username_available(p_username text) returns boolean
language sql stable security invoker set search_path='' as $$ select mosaic_private.username_available(p_username) $$;

create function mosaic_private.finish_onboarding(p_name text,p_username text,p_birthday date,p_artists text[],p_avatar text)
returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); minor boolean;
begin
 if not mosaic_private.current_login() or p_birthday is null or p_birthday>current_date
  or p_birthday<date '1900-01-01' or not mosaic_private.take_slot('onboarding',5) then raise insufficient_privilege; end if;
 if p_avatar is not null and (split_part(p_avatar,'/',1)<>actor::text or
  not exists(select from storage.objects where bucket_id='avatars' and name=p_avatar)) then raise insufficient_privilege; end if;
 if exists(select from public.preferences where user_id=actor and onboarding_complete) then raise insufficient_privilege; end if;
 insert into public.profiles(id,display_name,username,avatar_path) values(actor,btrim(p_name),p_username,p_avatar)
 on conflict(id) do update set display_name=excluded.display_name,username=excluded.username,avatar_path=excluded.avatar_path;
 minor:=p_birthday>(current_date-interval '18 years')::date;
 insert into public.preferences(user_id,birthday,artists,onboarding_complete)
 values(actor,p_birthday,coalesce(p_artists,'{}'),true)
 on conflict(user_id) do update set birthday=excluded.birthday,artists=excluded.artists,onboarding_complete=true;
 insert into mosaic_private.account_safety(user_id,age_group,review_required)
 values(actor,case when minor then 'minor' else 'adult' end,minor)
 on conflict(user_id) do nothing;
end $$;
create function public.finish_onboarding(p_name text,p_username text,p_birthday date,p_artists text[],p_avatar text default null)
returns void language sql security invoker set search_path='' as $$
 select mosaic_private.finish_onboarding(p_name,p_username,p_birthday,p_artists,p_avatar)
$$;

-- The client can set initial preferences, never self-certify age or change a completed birthday.
create function mosaic_private.protect_profile() returns trigger language plpgsql set search_path='' as $$
begin
 if current_user='authenticated' then
  if tg_table_name='preferences' then
   if (tg_op='INSERT' and new.onboarding_complete) or (tg_op='UPDATE' and
     (new.onboarding_complete<>old.onboarding_complete or (old.onboarding_complete and new.birthday is distinct from old.birthday)))
    then raise insufficient_privilege; end if;
  elsif new.avatar_path is not null and split_part(new.avatar_path,'/',1)<>auth.uid()::text then
   raise insufficient_privilege;
  end if;
 end if;
 return new;
end $$;
revoke all on function mosaic_private.protect_profile() from public,anon,authenticated,service_role;
create trigger protected_birthday before insert or update on public.preferences for each row execute function mosaic_private.protect_profile();
create trigger protected_avatar before insert or update on public.profiles for each row execute function mosaic_private.protect_profile();
create policy friend_avatar on storage.objects for select to authenticated using(
 bucket_id='avatars' and exists(select from public.profiles p where p.avatar_path=objects.name
 and p.id::text=(storage.foldername(objects.name))[1] and p.id<>(select auth.uid())));

-- Match by exact handle to allow discovery without opening private profiles.
create function mosaic_private.find_person(p_username text)
returns table(id uuid,username text) language plpgsql security definer set search_path='' as $$
begin
 if not mosaic_private.current_login() or not mosaic_private.take_slot('people_search',12) then raise insufficient_privilege; end if;
 return query select p.id,p.username from public.profiles p where p.username=p_username and p.id<>auth.uid()
 and mosaic_private.audience_allows(p.id,'request');
end $$;
create function public.find_person(p_username text) returns table(id uuid,username text)
language sql security invoker set search_path='' as $$ select * from mosaic_private.find_person(p_username) $$;

create function mosaic_private.room_directory() returns table(
 id uuid,title text,lifetime text,visibility text,capacity integer,owner_id uuid,member boolean,session_id uuid,occupancy bigint
) language sql stable security definer set search_path='' as $$
 select r.id,r.title,r.lifetime,r.visibility,r.capacity,r.owner_id,
 r.owner_id=auth.uid() or m.user_id is not null, s.id,
 (select count(*) from public.session_participants p where p.session_id=s.id)
 from public.rooms r left join public.room_members m on m.room_id=r.id and m.user_id=auth.uid()
 left join public.room_sessions s on s.room_id=r.id and s.ended_at is null
 where (select mosaic_private.current_login()) and (r.visibility='public' or r.owner_id=auth.uid() or m.user_id is not null)
 and mosaic_private.unrestricted(r.id,'join')
 order by s.started_at desc nulls last,r.title,r.id limit 200
$$;
create function public.room_directory() returns table(
 id uuid,title text,lifetime text,visibility text,capacity integer,owner_id uuid,member boolean,session_id uuid,occupancy bigint
) language sql stable security invoker set search_path='' as $$ select * from mosaic_private.room_directory() $$;

create function public.create_mosaic_room(p_title text,p_lifetime text,p_visibility text,p_capacity integer)
returns uuid language plpgsql security invoker set search_path='' as $$
declare r uuid:=gen_random_uuid();
begin
 if not mosaic_private.current_login() then raise insufficient_privilege; end if;
 insert into public.rooms(id,owner_id,title,lifetime,visibility,capacity)
 values(r,auth.uid(),p_title,p_lifetime,p_visibility,p_capacity);
 perform public.start_room_session(r);
 return r;
end $$;

-- Recent counterparties and incoming requests may display a handle without leaking profile metadata.
create function mosaic_private.contacts() returns table(
 id uuid,username text,display_name text,avatar_path text,relation text,last_sent timestamptz,unread bigint
) language sql stable security definer set search_path='' as $$
 with peers as (
  select case when requester_id=auth.uid() then recipient_id else requester_id end as peer,
   case when status='accepted' then 'friend' when requester_id=auth.uid() then 'sent' else 'received' end as relation
   from public.friendships where auth.uid() in (requester_id,recipient_id)
 ), recent as (
  select case when sender_id=auth.uid() then recipient_id else sender_id end as peer,max(created_at) as sent,
   count(*) as messages
   from public.direct_messages where auth.uid() in (sender_id,recipient_id)
   and (expires_at is null or expires_at>now()) group by 1
 ), union_peers as (
  select coalesce(f.peer,d.peer) peer,coalesce(f.relation,'contact') as relation,d.sent,d.messages
  from peers f full join recent d using(peer)
 )
 select p.id,p.username,case when mosaic_private.audience_allows(p.id,'profile') then p.display_name end,
  case when mosaic_private.audience_allows(p.id,'profile') then p.avatar_path end,u.relation,u.sent,(select count(*) from public.notifications n where n.user_id=auth.uid() and n.actor_id=p.id and n.kind='dm' and n.read_at is null)
 from union_peers u join public.profiles p on p.id=u.peer where (select mosaic_private.current_login())
  and not exists(select from public.blocked_users where (blocker_id,blocked_id)
    in ((auth.uid(),u.peer),(u.peer,auth.uid()))) order by u.sent desc nulls last,p.username limit 300
$$;
create function public.contacts() returns table(
 id uuid,username text,display_name text,avatar_path text,relation text,last_sent timestamptz,unread bigint
) language sql stable security invoker set search_path='' as $$ select * from mosaic_private.contacts() $$;

-- Worker resolves a live Auth session rather than accepting an account ID.
create function mosaic_private.device_binding(p_token text,p_label text) returns void
language plpgsql security definer set search_path='' as $$
declare sid uuid:=(auth.jwt()->>'session_id')::uuid;
begin
 if not mosaic_private.current_login() or not mosaic_private.take_slot('push',8) then raise insufficient_privilege; end if;
 if p_token is null then delete from mosaic_private.push_bindings where session_id=sid; return; end if;
 insert into mosaic_private.device_sessions(session_id,user_id,label) values(sid,auth.uid(),left(p_label,120))
 on conflict(session_id) do update set last_seen=now(),label=excluded.label;
 insert into mosaic_private.push_bindings(session_id,device_token) values(sid,p_token)
 on conflict(session_id) do update set device_token=excluded.device_token,registered_at=now();
end $$;
create function public.register_push_device(p_token text,p_label text) returns void
language sql security invoker set search_path='' as $$ select mosaic_private.device_binding(p_token,p_label) $$;
create function public.unregister_push_device() returns void
language sql security invoker set search_path='' as $$ select mosaic_private.device_binding(null,null) $$;

create function mosaic_private.inbox_event() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='friendships' then
  insert into public.notifications(user_id,kind,actor_id) values(new.recipient_id,'friend_request',new.requester_id);
 elsif tg_table_name='direct_messages' then
  insert into public.notifications(user_id,kind,actor_id) values(new.recipient_id,'dm',new.sender_id);
 else
  insert into public.notifications(user_id,kind,room_id,actor_id)
  select m.user_id,'session',new.room_id,new.started_by from public.room_members m where m.room_id=new.room_id
   and m.user_id<>new.started_by and not exists(select from public.blocked_users b where
    (b.blocker_id,b.blocked_id) in ((m.user_id,new.started_by),(new.started_by,m.user_id)));
 end if;
 return new;
end $$;
revoke all on function mosaic_private.inbox_event() from public,anon,authenticated,service_role;
create trigger incoming_friend after insert on public.friendships for each row execute function mosaic_private.inbox_event();
create trigger incoming_dm after insert on public.direct_messages for each row execute function mosaic_private.inbox_event();
create trigger incoming_session after insert on public.room_sessions for each row execute function mosaic_private.inbox_event();

grant update(read_at) on public.notifications to authenticated;
create policy read_own_alert on public.notifications for update to authenticated
 using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));

-- Per-message actions never accept a sender identity or arbitrary attachment paths.
create function mosaic_private.direct_action(p_message uuid,p_action text,p_value text)
returns void language plpgsql security definer set search_path='' as $$
declare msg public.direct_messages%rowtype; actor uuid:=auth.uid();
begin
 if not mosaic_private.current_login() or not mosaic_private.take_slot('dm_actions',60) then raise insufficient_privilege; end if;
 select * into msg from public.direct_messages where id=p_message and actor in (sender_id,recipient_id)
  and (expires_at is null or expires_at>now()) for update;
 if not found then raise insufficient_privilege; end if;
 if p_action='edit' and actor=msg.sender_id then
  update public.direct_messages set body=btrim(p_value),edited_at=now() where id=p_message;
 elsif p_action='delete' and actor=msg.sender_id then
  delete from public.direct_messages where id=p_message;
 elsif p_action='react' and length(p_value) between 1 and 32 then
  if not mosaic_private.audience_allows(case when actor=msg.sender_id then msg.recipient_id else msg.sender_id end,'dm')
   then raise insufficient_privilege; end if;
  delete from public.message_reactions where direct_message=p_message and user_id=actor and emoji=p_value;
  if not found then insert into public.message_reactions(direct_message,user_id,emoji) values(p_message,actor,p_value); end if;
 elsif p_action='reply' and mosaic_private.audience_allows(case when actor=msg.sender_id then msg.recipient_id else msg.sender_id end,'dm')
  and mosaic_private.unrestricted(null,'dm') then
  insert into public.direct_messages(sender_id,recipient_id,body,reply_to)
  values(actor,case when actor=msg.sender_id then msg.recipient_id else msg.sender_id end,btrim(p_value),msg.id);
 else raise insufficient_privilege; end if;
end $$;
create function public.direct_action(p_message uuid,p_action text,p_value text default null)
returns void language sql security invoker set search_path='' as $$ select mosaic_private.direct_action(p_message,p_action,p_value) $$;

create function mosaic_private.read_thread(p_peer uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not mosaic_private.current_login() then raise insufficient_privilege; end if;
 if exists(select from public.preferences where user_id=auth.uid() and read_receipts) then
  update public.direct_messages set read_at=now() where recipient_id=auth.uid() and sender_id=p_peer and read_at is null;
 end if;
 update public.notifications set read_at=now() where user_id=auth.uid() and kind='dm' and actor_id=p_peer and read_at is null;
end $$;
create function public.read_thread(p_peer uuid) returns void language sql security invoker set search_path=''
 as $$ select mosaic_private.read_thread(p_peer) $$;


revoke all on function public.username_available(text),
 mosaic_private.username_available(text),
 public.finish_onboarding(text,text,date,text[],text),
 mosaic_private.finish_onboarding(text,text,date,text[],text),
 public.find_person(text),
 mosaic_private.find_person(text),
 public.room_directory(),
 mosaic_private.room_directory(),
 public.contacts(),
 mosaic_private.contacts(),
 public.direct_action(uuid,text,text),
 mosaic_private.direct_action(uuid,text,text),
 public.read_thread(uuid),
 mosaic_private.read_thread(uuid),
 public.create_mosaic_room(text,text,text,integer),
 mosaic_private.device_binding(text,text),
 public.register_push_device(text,text),
 public.unregister_push_device() from public,anon,authenticated,service_role;
grant execute on function public.username_available(text),
 mosaic_private.username_available(text),
 public.finish_onboarding(text,text,date,text[],text),
 mosaic_private.finish_onboarding(text,text,date,text[],text),
 public.find_person(text),
 mosaic_private.find_person(text),
 public.room_directory(),
 mosaic_private.room_directory(),
 public.contacts(),
 mosaic_private.contacts(),
 public.direct_action(uuid,text,text),
 mosaic_private.direct_action(uuid,text,text),
 public.read_thread(uuid),
 mosaic_private.read_thread(uuid),
 public.create_mosaic_room(text,text,text,integer),
 mosaic_private.device_binding(text,text),
 public.register_push_device(text,text),
 public.unregister_push_device() to authenticated;

create function mosaic_private.my_blocked_users() returns table(id uuid,username text)
language sql stable security definer set search_path='' as $$
 select p.id,p.username from public.blocked_users b join public.profiles p on p.id=b.blocked_id
 where b.blocker_id=auth.uid() and (select mosaic_private.current_login())
$$;
create function public.my_blocked_users() returns table(id uuid,username text)
language sql stable security invoker set search_path='' as $$ select * from mosaic_private.my_blocked_users() $$;
create function mosaic_private.my_devices() returns table(label text,last_seen timestamptz,is_current boolean)
language sql stable security definer set search_path='' as $$
 select coalesce(d.label,'Signed-in device'),d.last_seen,s.id::text=auth.jwt()->>'session_id'
 from auth.sessions s left join mosaic_private.device_sessions d on d.session_id=s.id and d.user_id=s.user_id
 where s.user_id=auth.uid() and (s.not_after is null or s.not_after>now()) and (select mosaic_private.current_login())
$$;
create function public.my_devices() returns table(label text,last_seen timestamptz,is_current boolean)
language sql stable security invoker set search_path='' as $$ select * from mosaic_private.my_devices() $$;
revoke all on function public.my_devices(),public.my_blocked_users(),mosaic_private.my_devices(),mosaic_private.my_blocked_users()
 from public,anon,authenticated,service_role;
grant execute on function public.my_devices(),public.my_blocked_users(),mosaic_private.my_devices(),mosaic_private.my_blocked_users()
 to authenticated;
