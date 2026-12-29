import {
  Failure,
  type Fields,
  fields,
  isObject,
  required,
  result,
  type Runtime,
  send,
  uuid,
  valid,
} from "../_shared/http.ts";
import { api } from "../_shared/supabase.ts";

function eligible(value: unknown): asserts value {
  if (!value) throw new Failure(403, "media_unavailable");
}

function label(value: unknown): value is string {
  return typeof value === "string" && !!value.trim() && value.length <= 256;
}

// Only the visible official player resolves audio/video. No media URLs here.
async function video(rt: Runtime, id: string) {
  eligible(/^[\w-]{11}$/.test(id));
  const url = new URL("https://youtube.googleapis.com/youtube/v3/videos");
  url.search = new URLSearchParams({ part: "snippet,status,contentDetails", id }).toString();
  const data = await result(
    await send(rt, url, { headers: { "X-Goog-Api-Key": required(rt, "YOUTUBE_API_KEY") } }),
  );
  eligible(isObject(data) && Array.isArray(data.items) && data.items.length === 1);
  const item = data.items[0];
  eligible(
    item.id === id && item.status?.privacyStatus === "public" && item.status.embeddable === true &&
      item.status.uploadStatus === "processed" && item.snippet?.liveBroadcastContent === "none" &&
      !item.contentDetails?.regionRestriction && label(item.snippet.title) &&
      label(item.snippet.channelTitle),
  );
  const match = /^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$/.exec(item.contentDetails?.duration);
  eligible(match);
  const seconds = Number(match[1] ?? 0) * 3600 + Number(match[2] ?? 0) * 60 + Number(match[3] ?? 0);
  eligible(Number.isSafeInteger(seconds) && seconds > 0);
  return {
    title: item.snippet.title,
    artist: item.snippet.channelTitle,
    duration_ms: seconds * 1000,
  };
}

async function music(rt: Runtime, id: string) {
  eligible(/^[a-zA-Z0-9_-]{1,64}$/.test(id));
  // A provider's streamable flag is not a shared listening license. No track
  // is approved by default. Only reviewed worldwide public-domain recordings.
  const rights = JSON.parse(rt.env("MOSAIC_AUDIUS_RIGHTS") ?? "{}");
  const grant = isObject(rights) && Object.hasOwn(rights, id) ? rights[id] : null;
  eligible(
    isObject(grant) && grant.public_domain === true && grant.worldwide === true &&
      grant.shared === true && grant.background === true && label(grant.license) &&
      label(grant.expires_at) && Date.parse(grant.expires_at) > Date.now(),
  );
  const url = new URL("https://api.audius.co/v1/tracks/" + id);
  url.searchParams.set("api_key", required(rt, "AUDIUS_API_KEY"));
  const data = await result(await send(rt, url, {}));
  eligible(isObject(data) && isObject(data.data));
  const track = data.data;
  eligible(
    track.id === id && track.license === grant.license && track.is_streamable === true &&
      track.is_available === true && track.is_unlisted === false &&
      track.is_stream_gated === false &&
      !track.stream_conditions &&
      (!track.access_authorities || (Array.isArray(track.access_authorities) &&
        !track.access_authorities.length)) &&
      isObject(track.access) && track.access.stream === true &&
      isObject(track.user) && track.user.is_available === true &&
      track.user.is_deactivated === false &&
      label(track.title) && label(track.user.name) && typeof track.duration === "number" &&
      track.duration > 0,
  );
  return {
    title: track.title,
    artist: track.user.name,
    duration_ms: Math.round(track.duration * 1000),
    expires_at: grant.expires_at,
  };
}

function checked(output: unknown) {
  if (!isObject(output)) throw new Failure(403, "access_denied");
  if (output.error === "stale") throw new Failure(409, "refresh_queue");
  if (output.error === "limit") throw new Failure(429, "rate_limited");
  if (output.error === "votes") throw new Failure(409, "waiting_for_votes");
  if (output.error || !isObject(output.item)) throw new Failure(403, "access_denied");
  return output;
}

export async function playback(rt: Runtime, req: Request, input: Fields) {
  fields(input, ["session_id", "item_id", "revision", "command", "offset_ms"]);
  const { session_id, item_id, revision, command, offset_ms } = input;
  valid(
    uuid(session_id) && uuid(item_id) && typeof revision === "number" &&
      Number.isSafeInteger(revision) && revision >= 0,
  );
  valid(
    typeof command === "string" &&
      [
        "listen",
        "approve",
        "reject",
        "play",
        "resume",
        "seek",
        "finish",
        "skip",
        "vote_skip",
        "pause",
      ].includes(command),
  );
  valid(
    command === "seek"
      ? typeof offset_ms === "number" && Number.isSafeInteger(offset_ms) && offset_ms >= 0 &&
        offset_ms <= 2147483647
      : offset_ms === undefined,
  );
  const auth = req.headers.get("authorization");
  if (!auth || !/^Bearer [\w-]+\.[\w-]+\.[\w-]+$/i.test(auth)) {
    throw new Failure(401, "authentication_required");
  }
  // PostgREST validates the JWT. queue_context derives the actor from auth.uid(),
  // verifies the active Google session, enforces the per-user quota and current membership.
  const caller = api(rt, auth);
  const args = { p_session: session_id, p_item: item_id, p_revision: revision };
  const context = checked(await caller.rpc("queue_context", args));
  const q = context.item;
  eligible(
    isObject(q) && uuid(context.actor) && q.id === item_id && q.session_id === session_id &&
      q.revision === revision && typeof q.media_id === "string",
  );
  if (command !== "listen" && command !== "vote_skip" && context.control !== true) {
    throw new Failure(403, "host_only");
  }
  if (command === "listen" && q.state !== "playing") throw new Failure(409, "refresh_queue");
  let title: string | null = null;
  if (["listen", "approve", "play", "resume", "seek"].includes(command)) {
    eligible(q.provider === "audius" || q.provider === "youtube");
    const metadata = q.provider === "audius"
      ? await music(rt, q.media_id)
      : await video(rt, q.media_id);
    if (command === "listen") {
      // Avoid returning authorization for an item that changed during provider I/O.
      const fresh = checked(await caller.rpc("queue_context", args));
      return { metadata, item: fresh.item, server_now: fresh.server_now };
    }
    if (command === "seek") {
      valid(typeof offset_ms === "number" && offset_ms < metadata.duration_ms);
    }
    title = (metadata.title + " · " + metadata.artist).slice(0, 512);
  }
  return checked(
    await api(rt).rpc("apply_playback", {
      ...args,
      p_actor: context.actor,
      p_command: command,
      p_offset_ms: offset_ms ?? null,
      p_label: title,
    }),
  );
}
