begin;
do $$
declare a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); sa uuid:=gen_random_uuid();
 sb uuid:=gen_random_uuid(); r uuid:=gen_random_uuid(); sid uuid; qid uuid; ctx jsonb;
 claims jsonb:=jsonb_build_object('app_metadata',jsonb_build_object('provider','google'));
begin
 insert into auth.users(id) values(a),(b);
 insert into auth.sessions(id,user_id) values(sa,a),(sb,b);
 insert into public.profiles(id,username,display_name)
 select u,'media_'||left(replace(u::text,'-',''),16),'Fixture' from unnest(array[a,b]) u;
 insert into public.rooms(id,owner_id,title,lifetime,capacity) values(r,a,'Test','permanent',2);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 sid:=public.start_room_session(r);
 insert into public.media_queue(session_id,provider,media_id,requester_id)
 values(sid,'audius','fixture',a) returning id into qid;
 ctx:=public.queue_context(sid,qid,0);
 if ctx->>'actor' is distinct from a::text or ctx->>'control' is distinct from 'true' then raise exception 'context'; end if;
 begin perform public.apply_playback(a,sid,qid,0,'approve',null,'fake'); raise exception 'elevation';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sb))::text,true);
 begin perform public.queue_context(sid,qid,0); raise exception 'outsider'; exception when insufficient_privilege then null; end;
 set local role service_role;
 ctx:=public.apply_playback(a,sid,qid,0,'approve',null,'Label');
 if ctx#>>'{item,media_label}' is distinct from 'Label' then raise exception 'label'; end if;
 if public.apply_playback(a,sid,qid,0,'play',null,null)->>'error' is distinct from 'stale'
  then raise exception 'stale'; end if;
end $$;
rollback;
