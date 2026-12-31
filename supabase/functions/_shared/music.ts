import { Failure, type Fields, isObject, required, result, type Runtime, send } from "./http.ts";

function eligible(value: unknown): asserts value {
  if (!value) throw new Failure(403, "media_unavailable");
}

function label(value: unknown): value is string {
  return typeof value === "string" && !!value.trim() && value.length <= 256;
}

export function catalogRights(rt: Runtime): Fields {
  try {
    const rights: unknown = JSON.parse(rt.env("MOSAIC_AUDIUS_RIGHTS") ?? "{}");
    if (isObject(rights)) return rights;
  } catch {
    // An invalid review file must never grant access or break catalog search.
  }
  return {};
}

function review(rights: Fields, id: string, personal = false) {
  const grant = Object.hasOwn(rights, id) ? rights[id] : null;
  if (
    !isObject(grant) || grant.public_domain !== true || grant.worldwide !== true ||
    (personal ? grant.personal !== true : grant.shared !== true) || grant.background !== true ||
    !label(grant.license) ||
    !label(grant.expires_at) || !(Date.parse(grant.expires_at) > Date.now())
  ) return null;
  return { license: grant.license, expires_at: grant.expires_at };
}

function approved(id: string, track: Fields, grant: { license: string; expires_at: string }) {
  if (
    !(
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
      Number.isFinite(track.duration) && track.duration >= 0.001 && track.duration <= 2147483 &&
      Date.parse(grant.expires_at) > Date.now()
    )
  ) return null;
  return {
    title: track.title,
    artist: track.user.name,
    duration_ms: Math.round(track.duration * 1000),
    expires_at: grant.expires_at,
  };
}

export function eligibleTrack(rights: Fields, track: Fields, personal = false) {
  if (typeof track.id !== "string" || !/^[a-zA-Z0-9_-]{1,64}$/.test(track.id)) return false;
  const grant = review(rights, track.id, personal);
  return !!grant && !!approved(track.id, track, grant);
}

// Only the authenticated Edge handlers may perform this metadata check.
// Never fetch audio, expose the provider key or issue a reusable playback grant.
export async function music(rt: Runtime, id: string, personal = false) {
  eligible(/^[a-zA-Z0-9_-]{1,64}$/.test(id));
  // Reserved identifiers are bound to audio distributed with Mosaic.
  // They never resolve to an external artist or URL.
  if (id.startsWith("mosaic_original_")) {
    const recording = id === "mosaic_original_blue"
      ? ["Blue Hour", 92000] as const
      : id === "mosaic_original_window"
      ? ["Window Seat", 84000] as const
      : null;
    eligible(recording);
    return {
      title: recording[0],
      artist: "Mosaic Studio",
      duration_ms: recording[1],
      original: id,
      expires_at: new Date(Date.now() + 300000).toISOString(),
    };
  }
  const grant = review(catalogRights(rt), id, personal);
  eligible(grant);
  const url = new URL("https://api.audius.co/v1/tracks/" + id);
  url.searchParams.set("api_key", required(rt, "AUDIUS_API_KEY"));
  const data = await result(await send(rt, url, {}));
  eligible(isObject(data) && isObject(data.data));

  const metadata = approved(id, data.data, grant);
  eligible(metadata);
  return metadata;
}
