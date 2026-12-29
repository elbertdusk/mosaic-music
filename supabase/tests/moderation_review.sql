begin;
do $$
declare
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 sa uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); sc uuid:=gen_random_uuid();
 act uuid:=gen_random_uuid(); rid uuid:=gen_random_uuid(); report_id uuid; claims jsonb:=jsonb_build_object('app_metadata',jsonb_build_object('provider','google'));
begin
 insert into auth.users(id) values(a),(b),(c);
 insert into auth.sessions(id,user_id) values(sa,a),(sb,b),(sc,c);
 insert into public.profiles(id,username,display_name) values(a,'review_a','Owner'),(b,'review_b','Member'),(c,'review_c','Reviewer');
 insert into public.rooms(id,owner_id,title,lifetime) values(rid,a,'Review','permanent');
 insert into public.moderation_actions(id,room_id,actor_id,target_id,action,reason) values(act,rid,a,b,'mute','first');
 insert into public.appeals(action_id,appellant_id,statement) values(act,b,'please review');
 insert into public.reports(reporter_id,target_id,target_type,reason) values(b,a,'user','fixture') returning id into report_id;
 insert into mosaic_private.account_safety(user_id,age_group,review_required) values(a,'adult',false),(c,'adult',false);
 insert into mosaic_private.reviewers values(a,now()+interval '1 hour');
 set local role authenticated;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sa))::text,true);
 if not public.can_review() or exists(select from public.review_inbox()) then raise exception 'conflict visible'; end if;
 begin perform public.review_case('appeal',act,'upheld'); raise exception 'self review'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',c::text,true);
 perform set_config('request.jwt.claims',(claims||jsonb_build_object('session_id',sc))::text,true);
 begin insert into mosaic_private.reviewers values(c,now()+interval '1 hour'); raise exception 'self appointment';
 exception when insufficient_privilege then null; end;
 begin perform public.review_inbox(); raise exception 'unauthorized cases'; exception when insufficient_privilege then null; end;
 reset role;
 insert into mosaic_private.reviewers values(c,now()+interval '1 hour');
 set local role authenticated;
 if (select count(*) from public.review_inbox())<>2 then raise exception 'wrong inbox'; end if;
 begin perform public.review_case('appeal',act,'escalated'); raise exception 'mismatched decision'; exception when check_violation then null; end;
 perform public.review_case('appeal',act,'overturned');
 perform public.review_case('report',report_id,'escalated');
 begin perform public.review_case('appeal',act,'upheld'); raise exception 'duplicate'; exception when insufficient_privilege then null; end;
 if exists(select from public.review_inbox()) then raise exception 'stale inbox'; end if;
 reset role;
 if not exists(select from public.moderation_actions where id=act and revoked_at is not null)
  or (select count(*) from mosaic_private.review_log where reviewer=c)<>2 then raise exception 'audit failure'; end if;
 update mosaic_private.reviewers set valid_until=now()-interval '1 minute' where user_id=c;
 set local role authenticated;
 if public.can_review() then raise exception 'expired grant'; end if;
 reset role;
end $$;
rollback;
