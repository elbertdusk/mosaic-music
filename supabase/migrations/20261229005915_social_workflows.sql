-- Snapshot provider IDs, never stream URLs. Revalidate rights before each play.
create function mosaic_private.save_room_playlist(p_room uuid,p_title text,p_session uuid,p_source text)
returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid;
begin
 if not mosaic_private.current_login() or not mosaic_private.connected(p_room,p_session,auth.uid())
  or not public.playback_allowed(p_room,p_source::public.mosaic_provider)
  or not mosaic_private.take_slot('save_playlist',5) then raise insufficient_privilege; end if;
 insert into public.room_playlists(room_id,title) values(p_room,btrim(p_title)) returning id into result;
 insert into public.playlist_items(playlist_id,position,provider,media_id)
 select result,(row_number() over(order by q.position)-1)::integer,q.provider::text,q.media_id from public.media_queue q
 where q.session_id=p_session and q.provider::text=p_source and q.state in ('queued','playing')
 order by q.position limit 50;
 if not found then raise check_violation using message='empty_queue'; end if;
 return result;
end $$;
create function public.save_room_playlist(p_room uuid,p_title text,p_session uuid,p_source text)
returns uuid language sql security invoker set search_path='' as $$
 select mosaic_private.save_room_playlist(p_room,p_title,p_session,p_source)
$$;

-- Typing is a short-lived signal. No text leaves the input field.
create table public.thread_activity(
 sender_id uuid references public.profiles on delete cascade,
 recipient_id uuid references public.profiles on delete cascade,
 typing_until timestamptz not null,primary key(sender_id,recipient_id),check(sender_id<>recipient_id)
);
create index thread_recipient on public.thread_activity(recipient_id);
alter table public.thread_activity enable row level security;
revoke all on public.thread_activity from public,anon,authenticated,service_role;
grant select on public.thread_activity to authenticated;
create policy recent_typing on public.thread_activity for select to authenticated using(
 recipient_id=(select auth.uid()) and typing_until>now() and mosaic_private.audience_allows(sender_id,'accept'));
alter publication supabase_realtime add table public.thread_activity,public.message_reactions,public.message_requests;

create function mosaic_private.signal_typing(p_peer uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not mosaic_private.current_login() or not mosaic_private.unrestricted(null,'dm')
 or not mosaic_private.audience_allows(p_peer,'dm') or not mosaic_private.take_slot('typing',40)
 or exists(select from public.preferences where user_id=auth.uid() and (invisible or not typing_indicator))
 then return; end if;
 insert into public.thread_activity values(auth.uid(),p_peer,now()+interval '4 seconds')
 on conflict(sender_id,recipient_id) do update set typing_until=excluded.typing_until;
end $$;
create function public.signal_typing(p_peer uuid) returns void language sql security invoker set search_path=''
 as $$ select mosaic_private.signal_typing(p_peer) $$;

-- Request approval grants only a DM conversation and never overrides a block.
create function mosaic_private.message_request(p_peer uuid,p_op text)
returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();
begin
 if not mosaic_private.current_login() or not mosaic_private.unrestricted(null,'dm') or actor=p_peer
  or not mosaic_private.take_slot('message_request',6) or not mosaic_private.audience_allows(p_peer,'accept')
 then raise insufficient_privilege; end if;
 if p_op='request' and exists(select from public.preferences where user_id=p_peer and message_requests and direct_messages<>'nobody')
 and not exists(select from mosaic_private.account_safety where user_id in (actor,p_peer) and age_group='minor') then
  insert into public.message_requests(sender_id,recipient_id) values(actor,p_peer);
  insert into public.notifications(user_id,kind,actor_id) values(p_peer,'dm',actor);
 elsif p_op in ('accepted','rejected') then
  update public.message_requests set status=p_op where recipient_id=actor and sender_id=p_peer and status='pending';
  if not found then raise insufficient_privilege; end if;
 else raise insufficient_privilege; end if;
end $$;
create function public.message_request(p_peer uuid,p_op text) returns void language sql security invoker set search_path=''
 as $$ select mosaic_private.message_request(p_peer,p_op) $$;
create function mosaic_private.approved_request(peer uuid) returns boolean language sql stable security definer set search_path='' as $$
 select mosaic_private.audience_allows(peer,'accept') and exists(
  select from public.message_requests where status='accepted' and (sender_id,recipient_id) in ((peer,auth.uid()),(auth.uid(),peer)))
  and not exists(select from public.preferences where user_id=peer and direct_messages='nobody')
  and not exists(select from mosaic_private.account_safety where user_id in (peer,auth.uid()) and age_group='minor')
$$;
alter policy send_dm on public.direct_messages with check(
 sender_id=(select auth.uid()) and (mosaic_private.audience_allows(recipient_id,'dm') or mosaic_private.approved_request(recipient_id)));
create function mosaic_private.clear_request() returns trigger language plpgsql security definer set search_path='' as $$
begin
 delete from public.message_requests where (sender_id,recipient_id) in
 ((new.blocker_id,new.blocked_id),(new.blocked_id,new.blocker_id));
 return null;
end $$;
revoke all on function mosaic_private.clear_request() from public,anon,authenticated,service_role;
create trigger block_stops_requests after insert on public.blocked_users for each row execute function mosaic_private.clear_request();

-- Retain private profile defaults for minors even if the preference UI is bypassed.
create function mosaic_private.safe_audience(peer uuid) returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid()=peer or not exists(select from mosaic_private.account_safety
  where user_id in (auth.uid(),peer) and age_group='minor')
 or exists(select from public.friendships where status='accepted' and
  (requester_id,recipient_id) in ((peer,auth.uid()),(auth.uid(),peer)))
$$;
create policy safe_direct_message on public.direct_messages as restrictive for insert to authenticated
 with check(mosaic_private.safe_audience(recipient_id));
alter policy visible_profiles on public.profiles using(
 id=(select auth.uid()) or (mosaic_private.audience_allows(id,'profile') and mosaic_private.safe_audience(id)));

revoke all on function public.save_room_playlist(uuid,text,uuid,text),mosaic_private.save_room_playlist(uuid,text,uuid,text),
 public.signal_typing(uuid),mosaic_private.signal_typing(uuid),public.message_request(uuid,text),mosaic_private.message_request(uuid,text),
 mosaic_private.approved_request(uuid),mosaic_private.safe_audience(uuid) from public,anon,authenticated,service_role;
grant execute on function public.save_room_playlist(uuid,text,uuid,text),mosaic_private.save_room_playlist(uuid,text,uuid,text),
 public.signal_typing(uuid),mosaic_private.signal_typing(uuid),public.message_request(uuid,text),mosaic_private.message_request(uuid,text),
 mosaic_private.approved_request(uuid),mosaic_private.safe_audience(uuid) to authenticated;

-- Presence is explicitly separate from membership and transport loss.
create table mosaic_private.presence(
 user_id uuid primary key references public.profiles on delete cascade,
 seen timestamptz not null,foreground boolean not null
);
alter table mosaic_private.presence enable row level security;
revoke all on mosaic_private.presence from public,anon,authenticated,service_role;
create policy no_client_presence on mosaic_private.presence as restrictive
 for all to anon,authenticated using(false) with check(false);
create function mosaic_private.set_presence(p_foreground boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 if not mosaic_private.current_login() or not mosaic_private.take_slot('presence',12) then return; end if;
 insert into mosaic_private.presence values(auth.uid(),now(),p_foreground)
 on conflict(user_id) do update set seen=now(),foreground=excluded.foreground;
end $$;
create function public.set_presence(p_foreground boolean) returns void
language sql security invoker set search_path='' as $$ select mosaic_private.set_presence(p_foreground) $$;

create function mosaic_private.friend_activity()
returns table(id uuid,online boolean,last_seen timestamptz,room_title text,listening text)
language sql stable security definer set search_path='' as $$
 with visible as (
  select p.user_id,p.seen,p.foreground and p.seen>now()-interval '90 seconds' as here
  from mosaic_private.presence p where (select mosaic_private.current_login())
  and exists(select from public.friendships f where f.status='accepted' and (f.requester_id,f.recipient_id) in
   ((p.user_id,auth.uid()),(auth.uid(),p.user_id))) and mosaic_private.audience_allows(p.user_id,'accept')
 )
 select v.user_id,case when mosaic_private.audience_allows(v.user_id,'online') then v.here end,
 case when mosaic_private.audience_allows(v.user_id,'last_seen') then v.seen end,
 case when v.here and mosaic_private.audience_allows(v.user_id,'room') then location.title end,
 case when v.here and mosaic_private.audience_allows(v.user_id,'listening') then location.media_label end
 from visible v left join lateral (
  select r.title,q.media_label from public.session_participants p join public.room_sessions s on p.session_id=s.id
   join public.rooms r on r.id=s.room_id
   left join public.media_queue q on q.session_id=s.id and q.state='playing' and q.playing_since is not null and q.provider='audius'
  where p.user_id=v.user_id and p.reconnect_until is null and s.ended_at is null
   and (r.visibility='public' or r.owner_id=auth.uid() or exists(select from public.room_members where room_id=r.id and user_id=auth.uid()))
   and mosaic_private.unrestricted(r.id,'join') order by p.joined_at desc limit 1
 ) location on true
$$;
create function public.friend_activity() returns table(id uuid,online boolean,last_seen timestamptz,room_title text,listening text)
language sql stable security invoker set search_path='' as $$ select * from mosaic_private.friend_activity() $$;
create function mosaic_private.pending_requests() returns table(sender_id uuid,username text)
language sql stable security definer set search_path='' as $$
 select m.sender_id,p.username from public.message_requests m join public.profiles p on p.id=m.sender_id
 where m.recipient_id=auth.uid() and m.status='pending' and (select mosaic_private.current_login())
 and mosaic_private.audience_allows(m.sender_id,'accept')
$$;
create function public.pending_requests() returns table(sender_id uuid,username text)
language sql stable security invoker set search_path='' as $$ select * from mosaic_private.pending_requests() $$;
revoke all on function public.set_presence(boolean),mosaic_private.set_presence(boolean),public.friend_activity(),
 mosaic_private.friend_activity(),public.pending_requests(),mosaic_private.pending_requests()
 from public,anon,authenticated,service_role;
grant execute on function public.set_presence(boolean),mosaic_private.set_presence(boolean),public.friend_activity(),
 mosaic_private.friend_activity(),public.pending_requests(),mosaic_private.pending_requests() to authenticated;

