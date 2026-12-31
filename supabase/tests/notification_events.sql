-- Verify event producers and final delivery eligibility together.
begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); r uuid:=gen_random_uuid();
 invites uuid:=gen_random_uuid(); token_a text:=gen_random_uuid()::text; token_b text:=gen_random_uuid()::text;
 claims jsonb:=jsonb_build_object('app_metadata',jsonb_build_object('provider','google'));
 categories text[];
begin
 insert into auth.users(id) values(a),(b);
 insert into auth.sessions(id,user_id) values(a,a),(b,b);
 insert into public.profiles(id,username,display_name) values
 (a,'event_owner','Owner'),(b,'event_friend','Friend');
 insert into public.preferences(user_id,room_invites,profile_visibility) values
 (a,'everyone','everyone'),(b,'everyone','everyone');
 insert into public.rooms(id,owner_id,title,lifetime,capacity) values
 (r,a,'Live room','permanent',3),(invites,a,'Invite room','permanent',3);
 insert into public.room_members(room_id,user_id,role) values(r,b,'member');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',a))::text,true);
 perform public.register_push_device(token_a,'Test A');
 insert into public.friendships(requester_id,recipient_id) values (a,b);
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',b))::text,true);
 perform public.register_push_device(token_b,'Test B');
 update public.friendships set status='accepted' where requester_id=a and recipient_id=b;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',a))::text,true);
 insert into public.direct_messages(sender_id,recipient_id,body) values(a,b,'First DM');
 perform public.start_room_session(r);
 perform public.invite_to_room(invites,b);
 -- Mentions apply only to participants in the current session.
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',b))::text,true);
 perform public.enter_room(r);
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',a))::text,true);
 perform public.post_room_message(r,'Hello everyone',null);
 perform public.post_room_message(r,'@event_friend Hello',null);
 reset role;
 select array_agg(distinct n.kind order by n.kind) into categories
 from public.notifications n cross join lateral public.notification_targets(n.id) t
 where n.user_id=b and n.actor_id=a and t.device_token=token_b;
 if categories is distinct from array['dm','friend_request','invitation','mention','room_chat','session']
  then raise exception 'unexpected event categories %',categories; end if;
 if not exists(select from public.notifications n cross join lateral public.notification_targets(n.id) t
   where n.kind='friend_activity' and n.user_id=a and n.actor_id=b and t.device_token=token_a)
 then raise exception 'missing friend acceptance target'; end if;
 update public.preferences set do_not_disturb=true where user_id=b;
 if exists(select from public.notifications n cross join lateral public.notification_targets(n.id) t
   where n.user_id=b) then raise exception 'DND bypass'; end if;
 update public.preferences set do_not_disturb=false,muted_categories=array['dm'] where user_id=b;
 insert into public.room_notification_preferences(user_id,room_id,mode) values(b,r,'mentions');
 select array_agg(distinct n.kind order by n.kind) into categories
 from public.notifications n cross join lateral public.notification_targets(n.id) t
 where n.user_id=b and t.device_token=token_b;
 if categories is distinct from array['friend_request','invitation','mention']
  then raise exception 'mute or mention filter %',categories; end if;
end $$;
rollback;
