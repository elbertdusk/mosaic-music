-- Run as postgres in development. Test fixtures are rolled back.
begin;
insert into auth.users(id) values ('51fa4100-0000-4000-8000-000000000001'),('51fa4100-0000-4000-8000-000000000002'),('51fa4100-0000-4000-8000-000000000003'),('51fa4100-0000-4000-8000-000000000004');
insert into public.profiles(id,username,display_name) values ('51fa4100-0000-4000-8000-000000000001','mosaic_fixture1','Test'),('51fa4100-0000-4000-8000-000000000002','mosaic_fixture2','Test'),('51fa4100-0000-4000-8000-000000000003','mosaic_fixture3','Test'),('51fa4100-0000-4000-8000-000000000004','mosaic_fixture4','Test');
insert into public.rooms(id,owner_id,title,lifetime,visibility) values
 ('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000001','Test','temporary','private'),('51fa4100-0000-4000-8000-000000000006','51fa4100-0000-4000-8000-000000000004','Other','permanent','public');
insert into public.room_members(room_id,user_id,role) values
 ('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000002','member'),('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000003','guest');
set local role authenticated;
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000002';
do $$ begin if (public.room_can('51fa4100-0000-4000-8000-000000000005','chat') and not public.room_can('51fa4100-0000-4000-8000-000000000005','control_playback') and not public.room_can('51fa4100-0000-4000-8000-000000000006','chat')) is not true then raise exception 'Defaults or room isolation'; end if; end $$;
insert into public.room_messages(room_id,sender_id,body) values ('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000002','ok');
update public.room_members set role='admin' where room_id='51fa4100-0000-4000-8000-000000000005';
do $$ begin if (not public.room_can('51fa4100-0000-4000-8000-000000000005','kick')) is not true then raise exception 'Self elevation'; end if; end $$;
do $$ begin insert into public.room_member_permissions values('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000002','kick',true); raise exception 'Unexpected write'; exception when insufficient_privilege then null; end $$;
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000001';
do $$ begin if (public.room_can('51fa4100-0000-4000-8000-000000000005','manage_permissions') and public.room_can('51fa4100-0000-4000-8000-000000000005','delete_room') and not public.room_can('51fa4100-0000-4000-8000-000000000005','invented')) is not true then raise exception 'Owner privileges'; end if; end $$;
insert into public.room_role_permissions values ('51fa4100-0000-4000-8000-000000000005','member','chat',false),('51fa4100-0000-4000-8000-000000000005','guest','voice',false);
insert into public.room_member_permissions values ('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000002','control_playback',true),('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000002','voice',false);
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000002';
do $$ begin if (public.room_can('51fa4100-0000-4000-8000-000000000005','control_playback') and not public.room_can('51fa4100-0000-4000-8000-000000000005','chat') and not public.room_can('51fa4100-0000-4000-8000-000000000005','voice') and not public.room_can('51fa4100-0000-4000-8000-000000000005','manage_permissions')) is not true then raise exception 'Member overrides'; end if; end $$;
do $$ begin insert into public.room_messages(room_id,sender_id,body) values ('51fa4100-0000-4000-8000-000000000005','51fa4100-0000-4000-8000-000000000002','denied'); raise exception 'Unexpected write'; exception when insufficient_privilege then null; end $$;
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000003';
do $$ begin if (not public.room_can('51fa4100-0000-4000-8000-000000000005','voice') and public.room_can('51fa4100-0000-4000-8000-000000000005','request_song') and not public.room_can('51fa4100-0000-4000-8000-000000000005','control_playback')) is not true then raise exception 'Guest permissions'; end if; end $$;
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000001';
update public.room_members set role='admin' where user_id='51fa4100-0000-4000-8000-000000000002' and room_id='51fa4100-0000-4000-8000-000000000005';
delete from public.room_member_permissions where room_id='51fa4100-0000-4000-8000-000000000005' and capability='control_playback';
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000002';
do $$ begin if (public.room_can('51fa4100-0000-4000-8000-000000000005','control_playback') and public.room_can('51fa4100-0000-4000-8000-000000000005','ban') and not public.room_can('51fa4100-0000-4000-8000-000000000005','voice') and not public.room_can('51fa4100-0000-4000-8000-000000000005','delete_room')) is not true then raise exception 'Admin and explicit deny'; end if; end $$;
update public.rooms set title='Admin edit' where id='51fa4100-0000-4000-8000-000000000005';
do $$ begin if (exists(select from public.rooms where id='51fa4100-0000-4000-8000-000000000005' and title='Admin edit')) is not true then raise exception 'Admin edit'; end if; end $$;
do $$ begin insert into public.room_role_permissions values ('51fa4100-0000-4000-8000-000000000005','admin','voice',true); raise exception 'Unexpected write'; exception when insufficient_privilege then null; end $$;
set local request.jwt.claim.sub='51fa4100-0000-4000-8000-000000000004';
do $$ begin if (not public.room_can('51fa4100-0000-4000-8000-000000000005','voice') and not public.room_can('51fa4100-0000-4000-8000-000000000005','chat') and not public.room_can('51fa4100-0000-4000-8000-000000000005','manage_permissions')) is not true then raise exception 'Outsider'; end if; end $$;
reset role;
delete from public.room_members where user_id='51fa4100-0000-4000-8000-000000000002' and room_id='51fa4100-0000-4000-8000-000000000005';
do $$ begin if (not exists(select from public.room_member_permissions where room_id='51fa4100-0000-4000-8000-000000000005')) is not true then raise exception 'Stale overrides'; end if; end $$;
rollback;
