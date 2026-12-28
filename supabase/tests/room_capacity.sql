-- Execute in the Supabase development SQL editor. No fixture is retained.
begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 r uuid:=gen_random_uuid(); s uuid;
begin
 insert into auth.users(id) values (a),(b),(c);
 insert into public.profiles(id,username,display_name)
 select u,'cap_'||left(replace(u::text,'-',''),16),'Test' from unnest(array[a,b,c]) u;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 begin
  insert into public.rooms(owner_id,title,lifetime) values(a,'missing','temporary');
  raise exception 'missing limit accepted';
 exception when insufficient_privilege then null; end;
 begin
  insert into public.rooms(owner_id,title,lifetime,capacity) values(a,'zero','temporary',0);
  raise exception 'zero accepted';
 exception when check_violation then null; end;
 insert into public.rooms(id,owner_id,title,lifetime,visibility,capacity) values
 (r,a,'Custom','permanent','public',2);
 reset role;
 insert into public.room_members(room_id,user_id,role) values(r,b,'admin'),(r,c,'guest');
 set local role authenticated;
 s:=public.start_room_session(r);
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.join_room_session(r,s);
 perform public.join_room_session(r,s);
 begin perform public.set_room_capacity(r,100);
  raise exception 'admin resized'; exception when insufficient_privilege then null; end;
 begin update public.rooms set capacity=5 where id=r;
  raise exception 'direct resize'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',c::text,true);
 begin perform public.join_room_session(r,s);
  raise exception 'extra guest accepted';
 exception when check_violation then if sqlerrm<>'room_full' then raise; end if; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 begin perform public.set_room_capacity(r,1);
  raise exception 'shrank below participant count';
 exception when check_violation then if sqlerrm<>'capacity_below_occupancy' then raise; end if; end;
 if (select count(*) from public.session_participants where session_id=s)<>2 then raise exception 'count'; end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.leave_room_session(r,s);
 perform set_config('request.jwt.claim.sub',c::text,true);
 perform public.join_room_session(r,s);
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform public.set_room_capacity(r,61);
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.join_room_session(r,s);
 if (select count(*) from public.session_participants where session_id=s)<>3 then raise exception 'resize'; end if;
 reset role;
end $$;
rollback;
