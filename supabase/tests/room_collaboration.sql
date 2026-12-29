begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 r uuid:=gen_random_uuid(); s uuid; m uuid; f uuid:=gen_random_uuid();
 claims jsonb:=jsonb_build_object('app_metadata',jsonb_build_object('provider','google'));
begin
 insert into auth.users(id) values(a),(b),(c);
 insert into auth.sessions(id,user_id) values(a,a),(b,b),(c,c);
 insert into public.profiles(id,username,display_name)
  select u,'room_'||left(replace(u::text,'-',''),10),'Friend' from unnest(array[a,b,c]) u;
 insert into public.preferences(user_id,room_invites,typing_indicator,profile_visibility)
  values(b,'everyone',true,'everyone');
 insert into public.rooms(id,owner_id,title,lifetime,capacity) values(r,a,'Friends','permanent',3);
 insert into public.room_files(id,uploaded_by,room_id,object_path,byte_size,media_type)
  values(f,a,r,r::text||'/'||f::text,240,'application/pdf');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',a))::text,true);
 s:=public.start_room_session(r);
 update public.room_settings set allow_download=true,allow_annotations=true where room_id=r;
 perform public.invite_to_room(r,b);
 perform public.set_room_override(r,'chat',false,'guest',null);
 perform public.present_room_file(f,2,1.5,'[[0.2,0.1]]');
 if public.reserve_file(r,240,'application/pdf') is null then raise exception 'PDF rejected'; end if;
 perform set_config('request.jwt.claim.sub',c::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',c))::text,true);
 if public.get_room_lobby(r) is not null or exists(select from public.room_signals where room_id=r)
  then raise exception 'private discovery'; end if;
 begin perform public.room_roster(r); raise exception 'private roster';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',b))::text,true);
 if public.get_room_lobby(r)->>'title' is distinct from 'Friends' then raise exception 'invite'; end if;
 perform public.enter_room(r);
 if public.get_room_lobby(r)->>'role' is distinct from 'guest' then raise exception 'guest'; end if;
 begin perform public.post_room_message(r,'hi',null); raise exception 'role deny';
 exception when insufficient_privilege then null; end;
 begin perform public.set_room_override(r,'chat',true,null,b); raise exception 'self override';
 exception when insufficient_privilege then null; end;
 begin perform public.present_room_file(f,1,1,'[]'); raise exception 'takeover';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',a))::text,true);
 perform public.set_room_override(r,'chat',true,null,b);
 m:=public.post_room_message(r,'@'||(select username from public.profiles where id=b)||' hi',null);
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',b))::text,true);
 if not exists(select from public.notifications where room_id=r and kind='mention') then raise exception 'mention'; end if;
 perform public.set_room_typing(r);
 if not exists(select from jsonb_array_elements(public.room_roster(r)) o
  where o->>'user_id'=b::text and o->>'typing_until' is not null) then raise exception 'typing'; end if;
 begin perform public.room_message_action(m,'pin',null); raise exception 'guest pin';
 exception when insufficient_privilege then null; end;
 perform public.room_message_action(m,'react','❤️');
 if not exists(select from public.message_reactions where room_message=m) then raise exception 'reaction'; end if;
 begin perform public.room_message_action(m,'edit','x'); raise exception 'other edit';
 exception when insufficient_privilege then null; end;
 m:=public.post_room_message(r,'reply',m);
 perform public.room_message_action(m,'edit','new');
 if not exists(select from public.room_messages where id=m and body='new' and reply_to is not null)
  then raise exception 'reply or edit'; end if;
 perform public.room_message_action(m,'remove',null);
 if not exists(select from public.room_messages where id=m and body='Message removed' and removed_at is not null)
  then raise exception 'tombstone'; end if;
 perform public.leave_room_session(r,s);
 begin perform public.post_room_message(r,'no',null); raise exception 'offline post';
 exception when insufficient_privilege then null; end;
end $$;
rollback;
