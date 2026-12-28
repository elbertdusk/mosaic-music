-- Run on an isolated test project. All fixtures roll back.
begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 t uuid:=gen_random_uuid(); r uuid:=gen_random_uuid(); sid uuid; tid uuid;
 conn uuid; item uuid; other uuid; q public.media_queue%rowtype;
begin
 insert into auth.users(id) values(a),(b),(c);
 insert into public.profiles(id,username,display_name)
 select u,'sync_'||left(replace(u::text,'-',''),16),'Fixture' from unnest(array[a,b,c]) u;
 insert into public.rooms(id,owner_id,title,lifetime,visibility,capacity) values
 (r,a,'Permanent','permanent','private',2),(t,a,'Temporary','temporary','unlisted',2);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 sid:=public.start_room_session(r);
 tid:=public.start_room_session(t);
 update public.playback_settings set control_mode='shared' where room_id=r;
 perform set_config('request.jwt.claim.sub',b::text,true);
 begin perform public.enter_room(r); raise exception 'private entry without invitation';
 exception when insufficient_privilege then null; end;
 if public.enter_room(t)<>tid then raise exception 'unlisted entry failed'; end if;
 reset role;
 insert into public.room_invites(room_id,recipient_id,expires_at) values
 (r,b,now()+interval '1 hour'),(r,c,now()+interval '1 hour');
 set local role authenticated;
 if public.enter_room(r)<>sid then raise exception 'invitation entry'; end if;
 if not exists(
  select from public.room_members where room_id=r and user_id=b and role='guest'
 ) then raise exception 'private guest admission'; end if;
 perform public.room_voice_action(sid,b,'speak');
 select connection_id into strict conn from public.session_participants where session_id=sid and user_id=b;
 begin perform public.disconnect_room(sid,a,conn); raise exception 'forged disconnect';
 exception when insufficient_privilege then null; end;
 begin perform public.expire_room_disconnects(); raise exception 'client expiry';
 exception when insufficient_privilege then null; end;
 reset role;
 set local role service_role;
 if not public.disconnect_room(sid,b,conn) then raise exception 'disconnect missing'; end if;
 if public.disconnect_room(sid,b,conn) then raise exception 'duplicate disconnect extended grace'; end if;
 reset role;
 set local role authenticated;
 if exists(select from public.session_participants where user_id=b and session_id=sid and mic_granted)
 then raise exception 'stale microphone'; end if;
 begin
  insert into public.media_queue(session_id,provider,media_id,requester_id) values(sid,'audius','offline',b);
  raise exception 'disconnected queue admission';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',c::text,true);
 begin perform public.enter_room(r); raise exception 'grace slot stolen';
 exception when check_violation then if sqlerrm<>'room_full' then raise; end if; end;
 if exists(select from public.room_members where room_id=r and user_id=c)
 then raise exception 'failed admission leaked membership'; end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform public.reconnect_room_session(r,sid);
 if not exists(select from public.session_participants where session_id=sid and user_id=b
   and connection_id<>conn and reconnect_until is null and not mic_granted)
 then raise exception 'reconnect state'; end if;
 reset role;
 if public.disconnect_room(sid,b,conn) then raise exception 'stale disconnect'; end if;
 set local role authenticated;
 begin
  insert into public.media_queue(session_id,provider,media_id,requester_id)
   values(sid,'audius','https://example.invalid/stream',b);
  raise exception 'non-provider ID accepted';
 exception when check_violation then null; end;
 insert into public.media_queue(session_id,provider,media_id,requester_id)
 values(sid,'audius','fixture',b) returning id into item;
 insert into public.media_queue(session_id,provider,media_id,requester_id)
 values(sid,'youtube','fixture',b) returning id into other;
 begin perform public.queue_command(a,sid,item,0,'approve'); raise exception 'forged command';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 insert into public.room_member_permissions values(r,b,'control_playback',false);
 reset role;
 set local role service_role;
 begin perform public.queue_command(b,sid,item,0,'approve'); raise exception 'shared bypassed deny';
 exception when insufficient_privilege then null; end;
 begin perform public.queue_command(c,sid,item,0,'approve'); raise exception 'nonparticipant control';
 exception when insufficient_privilege then null; end;
 begin perform public.queue_command(a,sid,item,0,'play'); raise exception 'pending play';
 exception when invalid_parameter_value then null; end;
 perform public.queue_command(a,sid,item,0,'approve');
 q:=public.queue_command(a,sid,item,1,'play');
 if q.state<>'playing' or q.revision<>2 or q.playing_since is null then raise exception 'anchor missing'; end if;
 begin perform public.queue_command(a,sid,item,1,'pause'); raise exception 'stale command';
 exception when invalid_parameter_value then if sqlerrm<>'stale_revision' then raise; end if; end;
 q:=public.queue_command(a,sid,item,2,'pause');
 if q.playing_since is not null then raise exception 'pause'; end if;
 q:=public.queue_command(a,sid,item,3,'seek',12000);
 if q.offset_ms<>12000 or q.playing_since is not null then raise exception 'paused seek'; end if;
 q:=public.queue_command(a,sid,item,4,'resume');
 if q.offset_ms<>12000 or q.playing_since is null then raise exception 'resume'; end if;
 perform public.queue_command(a,sid,other,0,'approve');
 perform public.queue_command(a,sid,other,1,'play');
 reset role;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',c::text,true);
 if exists(select from public.media_queue where id=item) then raise exception 'queue leak'; end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 insert into public.skip_votes(item_id,voter_id) values(item,b);
 reset role;
 begin perform public.queue_command(b,sid,item,5,'vote_skip'); raise exception 'insufficient vote passed';
 exception when check_violation then if sqlerrm<>'insufficient_votes' then raise; end if; end;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 insert into public.skip_votes(item_id,voter_id) values(item,a);
 reset role;
 q:=public.queue_command(b,sid,item,5,'vote_skip');
 if q.state<>'skipped' or not exists(select from public.media_queue where id=other and state='playing')
 then raise exception 'provider isolation'; end if;

 insert into public.moderation_actions(room_id,actor_id,target_id,action,reason,expires_at)
 values(r,a,b,'timeout','fixture',now()+interval '1 hour');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',b::text,true);
 begin perform public.reconnect_room_session(r,sid); raise exception 'timeout reconnect';
 exception when insufficient_privilege then null; end;
 perform public.leave_room_session(r,sid);
 reset role;
 -- Simulate confirmed loss after grace without waiting 90 seconds.
 update public.session_participants set reconnect_until=statement_timestamp()-interval '1 minute'
  where user_id=a and session_id in (sid,tid);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 begin perform public.reconnect_room_session(t,tid); raise exception 'expired reconnect';
 exception when invalid_parameter_value then null; end;
 perform set_config('request.jwt.claim.sub',c::text,true);
 begin perform public.enter_room(r); raise exception 'revived expired session';
 exception when invalid_parameter_value then null; end;
 reset role;
 if public.expire_room_disconnects()<>2 then raise exception 'expired row count'; end if;
 if exists(select from public.rooms where id=t) or not exists(select from public.rooms where id=r)
  or not exists(select from public.room_members where room_id=r and user_id=b)
  or not exists(select from public.room_sessions where id=sid and ended_at is not null)
 then raise exception 'expiry lifecycle'; end if;
 -- Removing an admin through a privileged membership operation bypasses leave.
 insert into public.room_members(room_id,user_id,role) values(r,c,'admin');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',c::text,true);
 sid:=public.start_room_session(r);
 reset role;
 delete from public.room_members where room_id=r and user_id=c;
 if exists(select from public.session_participants where session_id=sid)
  or exists(select from public.room_sessions where id=sid and ended_at is null)
 then raise exception 'membership removal left stale occupancy'; end if;
end $$;
rollback;
