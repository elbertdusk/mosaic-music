import {
  Failure,
  type Fields,
  fields,
  isObject,
  required,
  result,
  type Runtime,
  send,
  valid,
} from "../_shared/http.ts";
import { catalogRights, eligibleTrack, music } from "../_shared/music.ts";
import { authorize } from "../_shared/supabase.ts";

function label(value: unknown): value is string {
  return typeof value === "string" && value.trim().length > 0 && value.length <= 512;
}

function artist(user: unknown) {
  if (
    !isObject(user) || user.is_available !== true || user.is_deactivated !== false ||
    !label(user.id) || !label(user.name) || !label(user.handle)
  ) return null;
  return { id: user.id, name: user.name, handle: user.handle, verified: user.is_verified === true };
}

function track(item: Fields, rights: Fields) {
  const creator = artist(item.user);
  if (
    !creator || !label(item.id) || !label(item.title) || item.is_available !== true ||
    item.is_unlisted !== false || item.is_stream_gated !== false ||
    item.is_streamable === false || !isObject(item.access) || item.access.stream !== true ||
    item.stream_conditions ||
    (Array.isArray(item.access_authorities) && item.access_authorities.length)
  ) {
    return null;
  }
  return {
    id: item.id,
    title: item.title,
    artist: creator,
    license: label(item.license) ? item.license : null,
    // An advisory hint only. Request and playback both check live metadata.
    shared_playback_allowed: eligibleTrack(rights, item),
    personal_playback_allowed: eligibleTrack(rights, item, true),
  };
}

async function audius(rt: Runtime, query: string, artists: boolean) {
  const url = new URL("https://api.audius.co/v1/" + (artists ? "users" : "tracks") + "/search");
  url.search = new URLSearchParams({
    query,
    limit: "10",
    app_name: "Mosaic",
    api_key: required(rt, "AUDIUS_API_KEY"),
  }).toString();
  const data = await result(await send(rt, url, {}));
  if (!isObject(data) || !Array.isArray(data.data)) throw new Failure(502, "bad_catalog");
  const rights = artists ? {} : catalogRights(rt);
  return data.data.slice(0, 10).filter(isObject).map((item) =>
    artists ? artist(item) : track(item, rights)
  )
    .filter(Boolean);
}

async function youtube(rt: Runtime, query: string) {
  const url = new URL("https://youtube.googleapis.com/youtube/v3/search");
  url.search = new URLSearchParams({
    q: query,
    part: "snippet",
    type: "video",
    maxResults: "10",
    safeSearch: "strict",
    videoEmbeddable: "true",
    videoSyndicated: "true",
    fields: "items(id/videoId,snippet(title,channelTitle))",
  }).toString();
  const data = await result(
    await send(rt, url, {
      headers: { "X-Goog-Api-Key": required(rt, "YOUTUBE_API_KEY") },
    }),
  );
  if (!isObject(data) || !Array.isArray(data.items)) throw new Failure(502, "bad_catalog");
  return data.items.slice(0, 10).filter(isObject).flatMap(({ id, snippet }) => {
    if (
      !isObject(id) || !label(id.videoId) || !/^[\w-]{11}$/.test(id.videoId) ||
      !isObject(snippet) || !label(snippet.title) || !label(snippet.channelTitle)
    ) return [];
    return [{ id: id.videoId, title: snippet.title, channel: snippet.channelTitle }];
  });
}

export async function media(rt: Runtime, req: Request, input: Fields) {
  if (input.kind === "check" || input.kind === "personal") {
    fields(input, ["provider", "kind", "id"]);
    valid(
      input.provider === "audius" && typeof input.id === "string" &&
        /^[a-zA-Z0-9_-]{1,64}$/.test(input.id),
    );
    await authorize(rt, req, "audius");
    const metadata = await music(rt, input.id, input.kind === "personal");
    if (input.kind === "personal") {
      return { id: input.id, metadata, server_now: new Date().toISOString() };
    }
    return { id: input.id, shared_playback_allowed: true };
  }
  fields(input, ["query", "provider", "kind"]);
  const { provider, kind } = input;
  valid(typeof input.query === "string" && !/\p{Cc}/u.test(input.query));
  const query = input.query.trim();
  valid(query.length >= 2 && query.length <= 100);
  valid(provider === "audius" || provider === "youtube");
  valid(kind === undefined || (provider === "audius" && (kind === "track" || kind === "artist")));
  await authorize(rt, req, provider);
  const items = provider === "audius"
    ? await audius(rt, query, kind === "artist")
    : await youtube(rt, query);
  return { provider, kind: kind ?? (provider === "youtube" ? "video" : "track"), items };
}
