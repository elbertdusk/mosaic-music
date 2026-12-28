import { enabled, Failure, required, type Runtime } from "./http.ts";

export function livekit(rt: Runtime) {
  // The old development credentials must never be read before verified rotation.
  enabled(rt, "MOSAIC_LIVEKIT_ROTATION_CONFIRMED");
  const url = required(rt, "LIVEKIT_URL");
  if (!/^wss:\/\/[a-z0-9-]+\.livekit\.cloud\/?$/.test(url)) {
    throw new Failure(503, "invalid_livekit_origin");
  }
  return { url, key: required(rt, "LIVEKIT_API_KEY"), secret: required(rt, "LIVEKIT_API_SECRET") };
}

export const roomName = (session: string) => "mosaic-" + session;
