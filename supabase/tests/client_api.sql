begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid();
 r uuid; mid uuid; claims jsonb:=jsonb_build_object('app_metadata',jsonb_build_object('provider','google'));
begin
 insert into auth.users(id) values(a),(b);
 insert into auth.sessions(id,user_id) values(sa,a),(sb,b);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 perform public.finish_onboarding('Demo','example_alpha','2000-01-01','{}');
 r:=public.create_mosaic_room('Studio','permanent','private',3);
 if not exists(select from public.room_directory() where id=r and member and occupancy=1) then raise exception 'room absent'; end if;
 perform public.register_push_device(gen_random_uuid()::text,'Test');
 perform public.unregister_push_device();
 begin update public.preferences set birthday='2001-05-01' where user_id=a; raise exception 'mutable birthday';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sb))::text,true);
 if public.username_available('example_alpha') then raise exception 'username duplication'; end if;
 perform public.finish_onboarding('Beta','example_beta','2001-01-01','{}');
 if exists(select from public.room_directory() where id=r) then raise exception 'private room leak'; end if;
 if exists(select from public.profiles where id=a) or not exists(select from public.find_person('example_alpha') where id=a)
 then raise exception 'friends-only profile or discovery'; end if;
 insert into public.friendships(requester_id,recipient_id) values(b,a);
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 if not exists(select from public.contacts() where id=b and relation='received') then raise exception 'friend request'; end if;
 update public.friendships set status='accepted' where recipient_id=a;
 insert into public.direct_messages(sender_id,recipient_id,body) values(a,b,'Hello') returning id into mid;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sb))::text,true);
 if (select count(*) from public.notifications where user_id=b and actor_id=a and kind='friend_activity')<>1
 then raise exception 'missing friend acceptance'; end if;
 if not exists(select from public.contacts() where id=a and relation='friend' and unread=1) then raise exception 'unread'; end if;
 perform public.read_thread(a);
 if exists(select from public.direct_messages where id=mid and read_at is not null) then raise exception 'hidden receipts exposed'; end if;
 perform public.direct_action(mid,'reply','Hello back');
 perform public.direct_action(mid,'react','💙');
 begin perform public.direct_action(mid,'edit','no'); raise exception 'recipient edit'; exception when insufficient_privilege then null; end;
 reset role;
 if not exists(select from public.direct_messages where reply_to=mid and sender_id=b) then raise exception 'missing reply'; end if;
end $$;
rollback;
