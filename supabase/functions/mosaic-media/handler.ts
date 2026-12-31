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

function portrait(value: unknown): string | null {
  if (!isObject(value)) return null;
  for (const key of ["480x480", "150x150", "1000x1000"]) {
    const source = value[key];
    if (typeof source !== "string" || source.length > 2048) continue;
    try {
      const uri = new URL(source);
      if (
        uri.protocol === "https:" && !uri.port && !uri.username && !uri.password && !uri.search &&
        !uri.hash &&
        /(^|\.)(audius\.co|audius\.org|audius\.network|audiuscontent\.com|ipfs\.io|w3s\.link)$/
          .test(uri.hostname)
      ) return uri.href;
    } catch {
      continue;
    }
  }
  return null;
}
function count(n: unknown) {
  return typeof n === "number" && Number.isSafeInteger(n) && n >= 0 ? n : null;
}

function artist(user: unknown) {
  if (
    !isObject(user) || user.is_available !== true || user.is_deactivated !== false ||
    !label(user.id) || !label(user.name) || !label(user.handle)
  ) return null;
  if (!/^[a-zA-Z0-9_-]{1,64}$/.test(user.id)) return null;
  return {
    id: user.id,
    name: user.name,
    handle: user.handle,
    verified: user.is_verified === true,
    photo: portrait(user.profile_picture),
    track_count: count(user.track_count),
    follower_count: count(user.follower_count),
    bio: typeof user.bio === "string" ? user.bio.trim().slice(0, 420) || null : null,
  };
}

function track(item: Fields, rights: Fields, includeCatalogOnly = false) {
  const creator = artist(item.user);
  if (
    !creator || !label(item.id) || item.id.startsWith("mosaic_original_") || !label(item.title) ||
    item.is_available !== true ||
    item.is_unlisted !== false || !/^[a-zA-Z0-9_-]{1,64}$/.test(item.id) ||
    (!includeCatalogOnly && (item.is_stream_gated !== false ||
      item.is_streamable === false || !isObject(item.access) || item.access.stream !== true ||
      item.stream_conditions ||
      (Array.isArray(item.access_authorities) && item.access_authorities.length)))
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
  if (input.kind === "artistTracks") {
    fields(input, ["provider", "kind", "id", "offset"]);
    const offset = input.offset === undefined ? 0 : input.offset;
    valid(
      typeof offset === "number" && Number.isSafeInteger(offset) && offset >= 0 &&
        offset <= 2147483600,
    );
    valid(
      input.provider === "audius" && typeof input.id === "string" &&
        /^[a-zA-Z0-9_-]{1,64}$/.test(input.id),
    );
    await authorize(rt, req, "audius");
    const url = new URL("https://api.audius.co/v1/users/" + input.id + "/tracks");
    url.search = new URLSearchParams({
      limit: "25",
      offset: String(offset),
      filter_tracks: "public",
      sort: "date",
      api_key: required(rt, "AUDIUS_API_KEY"),
      app_name: "Mosaic",
    }).toString();
    const response = await result(await send(rt, url, {}));
    if (!isObject(response) || !Array.isArray(response.data)) throw new Failure(502, "bad_catalog");
    const rights = catalogRights(rt);
    const items = response.data.slice(0, 25).filter(isObject).map((t) => track(t, rights, true))
      .filter(
        (t) => t && t.artist.id === input.id,
      );
    return {
      provider: "audius",
      kind: "track",
      items,
      next_offset: response.data.length >= 25 ? offset + 25 : null,
    };
  }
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
