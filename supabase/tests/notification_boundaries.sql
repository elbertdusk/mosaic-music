begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid();
 note uuid; r uuid:=gen_random_uuid();
begin
 insert into auth.users(id) values(a),(b);
 insert into auth.sessions(id,user_id) values(sb,b);
 insert into public.profiles(id,username,display_name) values(a,'push_alpha','Alpha'),(b,'push_beta','Beta');
 insert into public.rooms(id,owner_id,title,lifetime) values(r,b,'Notify','permanent');
 insert into mosaic_private.push_bindings(session_id,device_token) values(sb,gen_random_uuid()::text);
 perform set_config('request.jwt.claim.sub',a::text,true);
 insert into public.notifications(user_id,kind,room_id) values(b,'mention',r) returning id into note;
 if not exists(select from public.notifications where id=note and actor_id=a)
  or not exists(select from public.notification_targets(note)) then raise exception 'missing author or target'; end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 set local role authenticated;
 if not exists(select from public.notifications where id=note) then raise exception 'missing notification'; end if;
 insert into public.blocked_users values(b,a);
 if exists(select from public.notifications where id=note) then raise exception 'blocked alert'; end if;
 reset role;
 if exists(select from public.notification_targets(note)) then raise exception 'pending push after block'; end if;
end $$;
rollback;
