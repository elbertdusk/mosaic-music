-- Retain the verified actor for room notifications so the worker can honor
-- blocks that arrive between an event and delivery. Do not rewrite history.
create function mosaic_private.notification_actor() returns trigger
language plpgsql set search_path='' as $$
begin
 if new.actor_id is null and new.kind in ('room_chat','mention','invitation') then
  new.actor_id:=auth.uid();
 end if;
 return new;
end $$;
revoke all on function mosaic_private.notification_actor() from public,anon,authenticated,service_role;
create trigger notification_actor before insert on public.notifications
 for each row execute function mosaic_private.notification_actor();

create or replace function mosaic_private.notification_targets(p_notification uuid) returns table(device_token text)
language sql stable security definer set search_path='' as $$
 select b.device_token from public.notifications n
 join auth.sessions s on s.user_id=n.user_id and (s.not_after is null or s.not_after>now())
 join mosaic_private.push_bindings b on b.session_id=s.id
 where n.id=p_notification and n.read_at is null and n.created_at>now()-interval '15 minutes'
 and ((n.kind in ('dm','friend_request','friend_activity') and n.room_id is null)
  or (n.kind='invitation' and exists(select from public.room_invites i
   where i.room_id=n.room_id and i.recipient_id=n.user_id and i.expires_at>now()))
  or (n.kind in ('session','mention','room_chat') and
   (exists(select from public.rooms where id=n.room_id and owner_id=n.user_id)
    or exists(select from public.room_members where room_id=n.room_id and user_id=n.user_id))))
 and not exists(select from mosaic_private.account_safety where user_id=n.user_id and restricted_until>now())
 and not exists(select from public.moderation_actions where room_id=n.room_id and target_id=n.user_id
  and action in ('ban','timeout') and revoked_at is null and (expires_at is null or expires_at>now()))
 and not exists(select from public.blocked_users u where
  (u.blocker_id,u.blocked_id) in ((n.actor_id,n.user_id),(n.user_id,n.actor_id)))
 and public.notification_allowed(n.user_id,n.kind,n.room_id)
 order by b.registered_at desc limit 5
$$;

-- Re-check blocks on pending unread alerts even if the sender was previously allowed.
create policy hide_blocked_notifications on public.notifications as restrictive for select to authenticated
 using (actor_id is null or mosaic_private.audience_allows(actor_id,'accept'));
