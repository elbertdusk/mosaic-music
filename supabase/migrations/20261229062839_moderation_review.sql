-- An operator grants temporary review access outside the app. No grants are seeded.
create table mosaic_private.reviewers (
 user_id uuid primary key references public.profiles on delete cascade,
 valid_until timestamptz not null
);
create table mosaic_private.review_log (
 kind text not null, case_id uuid not null, reviewer uuid not null,
 decision text not null, decided_at timestamptz not null default now(),
 primary key(kind,case_id),
 check((kind='report' and decision in ('dismissed','escalated')) or
       (kind='appeal' and decision in ('upheld','overturned')))
);
alter table mosaic_private.reviewers enable row level security;
alter table mosaic_private.review_log enable row level security;
revoke all on mosaic_private.reviewers,mosaic_private.review_log from public,anon,authenticated,service_role;
create policy no_client_reviewers on mosaic_private.reviewers as restrictive for all to anon,authenticated using(false) with check(false);
create policy no_client_log on mosaic_private.review_log as restrictive for all to anon,authenticated using(false) with check(false);

create function mosaic_private.can_review() returns boolean
language sql stable security definer set search_path='' as $$
 select mosaic_private.current_login() and exists(
  select from mosaic_private.reviewers r join mosaic_private.account_safety s using(user_id)
  where r.user_id=auth.uid() and r.valid_until>statement_timestamp()
   and s.age_group='adult' and not s.review_required)
$$;
create function public.can_review() returns boolean language sql stable security invoker set search_path=''
 as $$ select mosaic_private.can_review() $$;

-- Exclude the submitting party, the reported party and the original moderator.
-- Return the submitted statement, never original DM contents or file locations.
create function mosaic_private.open_reviews()
returns table(kind text,case_id uuid,subject text,statement text,reason text,created_at timestamptz)
language sql stable security definer set search_path='' as $$
 select 'report',r.id,r.target_type,r.reason,null,r.created_at
 from public.reports r
 where r.reporter_id<>auth.uid() and r.target_id<>auth.uid()
 and not exists(select from mosaic_private.review_log l where l.kind='report' and l.case_id=r.id)
 and not exists(select from public.rooms where r.target_type='room' and id=r.target_id and owner_id=auth.uid())
 and not exists(select from public.room_messages where r.target_type='room_message' and id=r.target_id and sender_id=auth.uid())
 and not exists(select from public.direct_messages where r.target_type='direct_message' and id=r.target_id and auth.uid() in (sender_id,recipient_id))
 and not exists(select from public.room_files where r.target_type='file' and id=r.target_id and uploaded_by=auth.uid())
 union all
 select 'appeal',a.action_id,m.action,a.statement,m.reason,a.created_at
 from public.appeals a join public.moderation_actions m on m.id=a.action_id
  join public.rooms r on r.id=m.room_id
 where a.status='pending' and a.appellant_id<>auth.uid() and m.actor_id is distinct from auth.uid()
  and m.target_id<>auth.uid() and r.owner_id<>auth.uid()
$$;
revoke all on function mosaic_private.open_reviews() from public,anon,authenticated,service_role;

create function mosaic_private.review_inbox()
returns table(kind text,case_id uuid,subject text,statement text,reason text,created_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
 if not mosaic_private.can_review() then raise insufficient_privilege; end if;
 return query select * from mosaic_private.open_reviews() q order by q.created_at,q.case_id limit 30;
end $$;
create function public.review_inbox()
returns table(kind text,case_id uuid,subject text,statement text,reason text,created_at timestamptz)
language sql stable security invoker set search_path='' as $$ select * from mosaic_private.review_inbox() $$;

create function mosaic_private.review_case(p_kind text,p_case uuid,p_decision text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not mosaic_private.can_review() or not mosaic_private.take_slot('review_case',20)
  or not exists(select from mosaic_private.open_reviews() where case_id=p_case and kind=p_kind)
 then raise insufficient_privilege; end if;
 -- Unique claim and decision are atomic. No automatic sanction on a report.
 insert into mosaic_private.review_log(kind,case_id,reviewer,decision)
 values(p_kind,p_case,auth.uid(),p_decision);
 if p_kind='appeal' then
  update public.appeals set status=p_decision where action_id=p_case and status='pending';
  if not found then raise insufficient_privilege; end if;
  if p_decision='overturned' then
   update public.moderation_actions set revoked_at=now() where id=p_case and revoked_at is null;
  end if;
 end if;
end $$;
create function public.review_case(p_kind text,p_case uuid,p_decision text) returns void
language sql security invoker set search_path='' as $$ select mosaic_private.review_case(p_kind,p_case,p_decision) $$;

revoke all on function public.can_review(),mosaic_private.can_review(),public.review_inbox(),mosaic_private.review_inbox(),
 public.review_case(text,uuid,text),mosaic_private.review_case(text,uuid,text) from public,anon,authenticated,service_role;
grant execute on function public.can_review(),mosaic_private.can_review(),public.review_inbox(),mosaic_private.review_inbox(),
 public.review_case(text,uuid,text),mosaic_private.review_case(text,uuid,text) to authenticated;
