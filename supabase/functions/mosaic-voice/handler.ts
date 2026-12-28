import { AccessToken, TrackSource } from "livekit-server-sdk";
import {
  Failure,
  type Fields,
  fields,
  isObject,
  type Runtime,
  uuid,
  valid,
} from "../_shared/http.ts";
import { livekit, roomName } from "../_shared/livekit.ts";
import { authorize } from "../_shared/supabase.ts";

export async function voice(rt: Runtime, req: Request, input: Fields) {
  fields(input, ["session_id"]);
  valid(uuid(input.session_id));
  const user = await authorize(rt, req, "livekit");
  const access = await user.rpc("voice_access", { p_session: input.session_id });
  if (!isObject(access) || typeof access.can_publish !== "boolean") {
    throw new Failure(403, "voice_denied");
  }

  const { url, key, secret } = livekit(rt);
  const ttl = 60;
  const token = new AccessToken(key, secret, { identity: user.id, ttl });
  token.addGrant({
    room: roomName(input.session_id),
    roomJoin: true,
    canSubscribe: true,
    canPublish: access.can_publish,
    ...(access.can_publish ? { canPublishSources: [TrackSource.MICROPHONE] } : {}),
    canPublishData: false,
    canUpdateOwnMetadata: false,
  });
  return { url, token: await token.toJwt(), expires_in: ttl };
}
