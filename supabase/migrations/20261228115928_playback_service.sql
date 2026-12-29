-- Labels come from the provider coordinator, never directly from clients.
alter table public.media_queue add column media_label text check(length(media_label) between 1 and 512);

-- The user token, validated by the gateway and PostgREST, determines the actor.
-- Bind all provider lookups to an existing item visible to a live participant.
create function mosaic_private.queue_context(p_session uuid,p_item uuid,p_revision bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid(); q public.media_queue%rowtype; r uuid;
begin
 if not mosaic_private.current_login() then raise insufficient_privilege; end if;
 if not mosaic_private.take_slot('queue_controls',40) then return jsonb_build_object('error','limit'); end if;
 select s.room_id into r from public.room_sessions s where s.id=p_session and s.ended_at is null;
 if r is null or not mosaic_private.connected(r,p_session,actor)
  or not mosaic_private.unrestricted(r,'playback') then raise insufficient_privilege; end if;
 select * into q from public.media_queue where id=p_item and session_id=p_session;
 if not found or q.revision is distinct from p_revision then return jsonb_build_object('error','stale'); end if;
 return jsonb_build_object('actor',actor,'item',to_jsonb(q),'server_now',clock_timestamp(),
  'control',public.playback_allowed(r,q.provider));
end $$;
create function public.queue_context(p_session uuid,p_item uuid,p_revision bigint)
returns jsonb language sql security invoker set search_path='' as $$
 select mosaic_private.queue_context(p_session,p_item,p_revision)
$$;
revoke all on function public.queue_context(uuid,uuid,bigint), mosaic_private.queue_context(uuid,uuid,bigint)
 from public,anon,authenticated,service_role;
grant execute on function public.queue_context(uuid,uuid,bigint), mosaic_private.queue_context(uuid,uuid,bigint)
 to authenticated;

-- Recheck authorization and revision under the existing queue lock before
-- applying the provider label. Never return internal database error details.
create function mosaic_private.apply_playback(p_actor uuid,p_session uuid,p_item uuid,p_revision bigint,
 p_command text,p_offset_ms bigint,p_label text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare q public.media_queue%rowtype;
begin
 q:=mosaic_private.queue_command(p_actor,p_session,p_item,p_revision,p_command,p_offset_ms);
 if p_label is not null then
  update public.media_queue set media_label=p_label where id=q.id returning * into q;
 end if;
 return jsonb_build_object('item',to_jsonb(q),'server_now',clock_timestamp());
exception
 when check_violation then
  if sqlerrm='insufficient_votes' then return jsonb_build_object('error','votes'); end if;
  raise;
 when invalid_parameter_value or unique_violation or no_data_found then return jsonb_build_object('error','stale');
 when insufficient_privilege then return jsonb_build_object('error','denied');
end $$;
create function public.apply_playback(p_actor uuid,p_session uuid,p_item uuid,p_revision bigint,
 p_command text,p_offset_ms bigint,p_label text)
returns jsonb language sql security invoker set search_path='' as $$
 select mosaic_private.apply_playback(p_actor,p_session,p_item,p_revision,p_command,p_offset_ms,p_label)
$$;
revoke all on function public.apply_playback(uuid,uuid,uuid,bigint,text,bigint,text),
 mosaic_private.apply_playback(uuid,uuid,uuid,bigint,text,bigint,text) from public,anon,authenticated,service_role;
grant execute on function public.apply_playback(uuid,uuid,uuid,bigint,text,bigint,text),
 mosaic_private.apply_playback(uuid,uuid,uuid,bigint,text,bigint,text) to service_role;
