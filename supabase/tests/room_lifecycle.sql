-- Run in the development SQL editor as postgres. Roll back all fixtures.
begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); d uuid:=gen_random_uuid();
 t uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); s uuid; next_id uuid;
begin
 insert into auth.users(id) values (a),(b),(c),(d);
 insert into public.profiles(id,username,display_name)
 select u, 'test_'||left(replace(u::text,'-',''),16),'Fixture' from unnest(array[a,b,c,d]) u;
 insert into public.rooms(id,owner_id,title,lifetime) values(t,a,'T','temporary'),(p,a,'P','permanent');
 insert into public.room_members(room_id,user_id,role) values(t,b,'admin'),(p,b,'admin'),(p,c,'member'),(p,d,'guest');
 insert into public.room_member_permissions values(p,c,'control_playback',true);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',c::text,true);
 begin perform public.start_room_session(p); raise exception 'member started';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',d::text,true);
 begin perform public.start_room_session(p); raise exception 'guest started';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 begin perform public.start_room_session(t); raise exception 'temporary admin started';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 s:=public.start_room_session(t);
 insert into public.room_messages(room_id,sender_id,body) values(t,a,'fixture');
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.join_room_session(t,s);
 perform public.leave_room_session(t,s);
 perform public.join_room_session(t,s);
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform public.leave_room_session(t,s);
 reset role;
 if exists(select from public.rooms where id=t) or exists(select from public.room_sessions where id=s)
 or exists(select from public.room_messages where room_id=t) or exists(select from public.session_participants where session_id=s)
 then raise exception 'temporary cleanup failed'; end if;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',b::text,true);
 s:=public.start_room_session(p);
 perform set_config('request.jwt.claim.sub',a::text,true);
 begin perform public.start_room_session(p); raise exception 'duplicate start';
 exception when unique_violation then null; end;
 perform public.join_room_session(p,s);
 perform public.leave_room_session(p,s);
 if not exists(select from public.room_sessions where id=s and ended_at is null) then raise exception 'premature end'; end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.leave_room_session(p,s);
 perform set_config('request.jwt.claim.sub',a::text,true);
 next_id:=public.start_room_session(p);
 begin perform public.leave_room_session(p,s); raise exception 'stale leave';
 exception when invalid_parameter_value then null; end;
 reset role;
 if not exists(select from public.rooms where id=p and owner_id=a)
 or not exists(select from public.session_participants where session_id=next_id and user_id=a)
 or not exists(select from public.room_sessions where id=s and ended_at is not null)
 or (select count(*) from public.room_members where room_id=p)<>3 then raise exception 'permanent state lost'; end if;
end $$;
rollback;
