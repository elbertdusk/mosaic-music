-- Requires local PostgreSQL test fixtures or an isolated Supabase test project.
-- No provider, OAuth credential or Storage API is used.
begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 r uuid:=gen_random_uuid(); sid uuid; job uuid; note uuid; f uuid; obj text;
 sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); sc uuid:=gen_random_uuid();
 claims jsonb:=jsonb_build_object('app_metadata',jsonb_build_object('provider','google'));
begin
 insert into auth.users(id) values(a),(b),(c);
 insert into auth.sessions(id,user_id) values(sa,a),(sb,b),(sc,c);
 insert into public.profiles(id,username,display_name)
 select u,'edge_'||left(replace(u::text,'-',''),16),'Fixture' from unnest(array[a,b,c]) u;
 insert into public.preferences(user_id,profile_visibility) values(a,'everyone');
 insert into public.rooms(id,owner_id,title,lifetime,capacity) values(r,a,'Test','permanent',3);
 insert into public.room_members(room_id,user_id) values(r,b);
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 sid:=public.start_room_session(r);
 update public.room_settings set file_ttl_seconds=60 where room_id=r;
 perform set_config('request.jwt.claim.sub',b::text,true);
 if not exists(select from public.profiles where id=a) then raise exception 'profile not visible'; end if;
 update public.profiles set display_name='Other' where id=a;
 if found then raise exception 'write to another profile'; end if;
 begin perform public.edge_quota('youtube'); raise exception 'session mismatch';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('session_id',sb,
  'user_metadata',jsonb_build_object('provider','google'))::text,true);
 begin perform public.edge_quota('youtube'); raise exception 'editable metadata accepted';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sb))::text,true);
 for i in 1..3 loop
  if public.edge_quota('youtube') is not true then raise exception 'quota early denial'; end if;
 end loop;
 if public.edge_quota('youtube') is not false or not public.edge_quota('audius') then raise exception 'quota scope'; end if;
 begin perform public.edge_quota('unknown'); raise exception 'bad quota accepted';
 exception when insufficient_privilege then null; end;
 if public.voice_access(sid) is not null then raise exception 'offline member'; end if;
 perform public.join_room_session(r,sid);
 if public.voice_access(sid) is distinct from '{"can_publish":false}'::jsonb then raise exception 'auto mute'; end if;
 perform public.room_voice_action(sid,b,'speak');
 if public.voice_access(sid) is distinct from '{"can_publish":true}'::jsonb then raise exception 'mic'; end if;
 begin perform public.moderate_room(r,a,'ban','test'); raise exception 'owner ban';
 exception when insufficient_privilege then null; end;
 begin perform public.voice_revocations(); raise exception 'worker rpc exposed';
 exception when insufficient_privilege then null; end;
 if public.reserve_file(r,128,'image/png') is not null then raise exception 'no grant'; end if;

 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 insert into public.room_member_permissions values(r,b,'voice',false),(r,b,'upload_file',true);
 if exists(select from public.session_participants where user_id=b and session_id=sid and mic_granted)
 then raise exception 'revoked mic still active'; end if;
 reset role;
 set local role service_role;
 select id into strict job from public.voice_revocations() where session_id=sid and user_id=b;
 perform public.complete_voice_revocation(job);
 reset role;
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sb))::text,true);
 if public.voice_access(sid) is not null then raise exception 'individual deny'; end if;
 if public.reserve_file(r,10000001,'image/png') is not null or public.reserve_file(r,128,'text/html') is not null
 then raise exception 'size or type bypass'; end if;
 f:=public.reserve_file(r,128,'image/png');
 if f is null then raise exception 'reservation'; end if;
 obj:=r::text||'/'||f::text;
 begin insert into storage.objects(bucket_id,name) values('room-files',obj);
  raise exception 'untrusted upload'; exception when insufficient_privilege then null; end;
 begin perform public.register_file(r,f); raise exception 'missing blob';
 exception when insufficient_privilege then null; end;
 reset role;
 insert into storage.objects(bucket_id,name,metadata) values('room-files',obj,'{"size":127,"mimetype":"image/png"}');
 set local role authenticated;
 begin perform public.register_file(r,f); raise exception 'size mismatch';
 exception when insufficient_privilege then null; end;
 reset role;
 update storage.objects set metadata='{"size":128,"mimetype":"image/png"}' where name=obj;
 set local role authenticated;
 if public.register_file(r,f) is distinct from f then raise exception 'registration'; end if;
 if exists(select from storage.objects where name=obj) then raise exception 'download disabled'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 update public.room_settings set allow_download=true where room_id=r;
 if not exists(select from storage.objects where name=obj) then raise exception 'missing download'; end if;
 perform set_config('request.jwt.claim.sub',c::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sc))::text,true);
 if exists(select from storage.objects where name=obj) or exists(select from public.room_files where id=f)
  or public.voice_access(sid) is not null then raise exception 'room isolation'; end if;
 begin perform public.claim_expired_files(); raise exception 'cleanup exposed';
 exception when insufficient_privilege then null; end;
 reset role;
 if exists(select from public.claim_expired_files() where id=f) then raise exception 'early claim'; end if;
 update public.room_files set expires_at=now()-interval '1 hour' where id=f;
 select id into strict job from public.claim_expired_files() where object_path=obj;
 if exists(select from public.claim_expired_files() where id=job) then raise exception 'duplicate claim'; end if;
 begin perform public.complete_file_cleanup(job); raise exception 'false acknowledgement';
 exception when check_violation then if sqlerrm<>'cleanup_unconfirmed' then raise; end if; end;

 insert into mosaic_private.push_bindings(session_id,device_token) values(sb,gen_random_uuid()::text);
 insert into public.notifications(user_id,kind,room_id) values(b,'mention',r) returning id into note;
 set local role service_role;
 if (select count(*) from public.notification_targets(note))<>1 then raise exception 'target missing'; end if;
 reset role;
 insert into public.preferences(user_id,do_not_disturb) values(b,true);
 if exists(select from public.notification_targets(note)) then raise exception 'DND ignored'; end if;
 set local role authenticated;
 begin perform public.notification_targets(note); raise exception 'targets exposed';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 if exists(select from storage.objects where name=obj) then raise exception 'expired object'; end if;
 delete from public.room_member_permissions where room_id=r and user_id=b and capability='voice';
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sb))::text,true);
 if public.voice_access(sid) is null then raise exception 'restored voice missing'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 insert into public.blocked_users values(a,b);
 reset role;
 if not exists(select from public.voice_revocations() where session_id=sid and user_id=b)
 then raise exception 'block revocation'; end if;
 set local role authenticated;
 if public.voice_access(sid) is null then raise exception 'owner voice'; end if;
 perform public.moderate_room(r,b,'ban','fixture');
 if exists(select from public.room_members where room_id=r and user_id=b) then raise exception 'member not removed'; end if;
 reset role;
 update auth.sessions set not_after=now()-interval '1 second' where id=sa;
 if not exists(select from public.voice_revocations() where session_id=sid and user_id=a)
 then raise exception 'expired session revocation'; end if;
 set local role authenticated;
 if public.voice_access(sid) is not null then raise exception 'expired session'; end if;
 reset role;
end $$;
rollback;
