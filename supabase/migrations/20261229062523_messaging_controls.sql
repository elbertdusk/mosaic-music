-- Use the same age-aware profile boundary in directories, room rosters and RLS.
create or replace function mosaic_private.audience_allows(target uuid,feature text) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare viewer uuid:=auth.uid(); p public.preferences%rowtype; audience public.mosaic_audience;
begin
 if viewer is null or target is null or not exists(select from public.profiles where id=target) then return false; end if;
 if exists(select from public.blocked_users where (blocker_id,blocked_id) in ((viewer,target),(target,viewer))) then return false; end if;
 select * into p from public.preferences where user_id=target;
 if p.invisible and feature in ('online','last_seen','room','listening') then return false; end if;
 case feature
  when 'accept' then return true;
  when 'profile' then
   if not mosaic_private.safe_audience(target) then return false; end if;
   audience:=p.profile_visibility;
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

-- A conversation can be approved before either party has sent a message.
create or replace function mosaic_private.contacts() returns table(
 id uuid,username text,display_name text,avatar_path text,relation text,last_sent timestamptz,unread bigint
) language sql stable security definer set search_path='' as $$
 with friends as (
  select case when requester_id=auth.uid() then recipient_id else requester_id end peer,
   case when status='accepted' then 'friend' when requester_id=auth.uid() then 'sent' else 'received' end relation
  from public.friendships where auth.uid() in (requester_id,recipient_id)
 ), recent as (
  select case when sender_id=auth.uid() then recipient_id else sender_id end peer,max(created_at) sent
  from public.direct_messages where auth.uid() in (sender_id,recipient_id)
   and (expires_at is null or expires_at>now()) group by 1
 ), peers as (
  select peer from friends union select peer from recent union
  select case when sender_id=auth.uid() then recipient_id else sender_id end
  from public.message_requests where auth.uid() in (sender_id,recipient_id) and status='accepted'
 )
 select p.id,p.username,case when mosaic_private.audience_allows(p.id,'profile') then p.display_name end,
  case when mosaic_private.audience_allows(p.id,'profile') then p.avatar_path end,coalesce(f.relation,'contact'),d.sent,
  (select count(*) from public.notifications n where n.user_id=auth.uid() and n.actor_id=p.id and n.kind='dm' and n.read_at is null)
 from peers x left join friends f using(peer) left join recent d using(peer) join public.profiles p on p.id=x.peer
 where (select mosaic_private.current_login()) and mosaic_private.audience_allows(p.id,'accept')
 order by d.sent desc nulls last,p.username limit 300
$$;

-- Definer writes must enforce the same privacy gates as INSERT via PostgREST.
create function mosaic_private.can_message(peer uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select auth.uid()<>peer and mosaic_private.current_login() and mosaic_private.unrestricted(null,'dm')
  and mosaic_private.safe_audience(peer)
  and (mosaic_private.audience_allows(peer,'dm') or mosaic_private.approved_request(peer))
$$;
revoke all on function mosaic_private.can_message(uuid) from public,anon,authenticated,service_role;

create or replace function mosaic_private.direct_action(p_message uuid,p_action text,p_value text)
returns void language plpgsql security definer set search_path='' as $$
declare msg public.direct_messages%rowtype; actor uuid:=auth.uid(); peer uuid; recipient uuid;
begin
 if not mosaic_private.current_login() or not mosaic_private.take_slot('dm_actions',60) then raise insufficient_privilege; end if;
 select * into msg from public.direct_messages where id=p_message and actor in (sender_id,recipient_id)
  and (expires_at is null or expires_at>now()) for update;
 if not found then raise insufficient_privilege; end if;
 peer:=case when actor=msg.sender_id then msg.recipient_id else msg.sender_id end;
 if p_action='delete' and actor=msg.sender_id then
  delete from public.direct_messages where id=p_message;
  return;
 end if;
 if not mosaic_private.can_message(peer) then raise insufficient_privilege; end if;
 if p_action='edit' and actor=msg.sender_id and msg.kind='text' and not msg.forwarded then
  update public.direct_messages set body=btrim(p_value),edited_at=now() where id=p_message;
 elsif p_action='react' and length(p_value) between 1 and 32 then
  delete from public.message_reactions where direct_message=p_message and user_id=actor and emoji=p_value;
  if not found then insert into public.message_reactions(direct_message,user_id,emoji) values(p_message,actor,p_value); end if;
 elsif p_action='reply' then
  insert into public.direct_messages(sender_id,recipient_id,body,reply_to)
  values(actor,peer,btrim(p_value),msg.id);
 elsif p_action in ('pin','unpin') and actor=msg.sender_id then
  update public.direct_messages set pinned_at=case when p_action='pin' then now() end where id=p_message;
 elsif p_action='forward' and actor=msg.sender_id and msg.kind='text' and msg.expires_at is null
  and msg.attachment_ref is null and p_value ~ '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$' then
  recipient:=p_value::uuid;
  if recipient=peer or not mosaic_private.can_message(recipient) or not exists(
   select from public.friendships where status='accepted' and
    (requester_id,recipient_id) in ((actor,recipient),(recipient,actor))
  ) then raise insufficient_privilege; end if;
  -- Copy the sender's own durable text only. Never reveal the source thread.
  insert into public.direct_messages(sender_id,recipient_id,body,forwarded)
  values(actor,recipient,msg.body,true);
 else raise insufficient_privilege; end if;
end $$;
