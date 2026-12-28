import { AccessToken } from "livekit-server-sdk";
import { Failure, isObject, result, type Runtime, send, uuid } from "../_shared/http.ts";
import { livekit, roomName } from "../_shared/livekit.ts";
import { api } from "../_shared/supabase.ts";

export async function revoke(rt: Runtime) {
  const { url, key, secret } = livekit(rt);
  const admin = api(rt);
  const rows = await admin.rpc("voice_revocations");
  if (!Array.isArray(rows) || rows.length > 10) throw new Failure(502, "invalid_batch");

  const jobs = rows.map((row) => {
    if (!isObject(row) || !uuid(row.id) || !uuid(row.session_id) || !uuid(row.user_id)) {
      throw new Failure(502, "invalid_revocation");
    }
    return { id: row.id, room: roomName(row.session_id), identity: row.user_id };
  });

  const endpoint = new URL(
    "/twirp/livekit.RoomService/RemoveParticipant",
    url.replace("wss:", "https:"),
  );
  await Promise.all(jobs.map(async ({ id, room, identity }) => {
    // Each short-lived admin grant stays server-side and applies to one session only.
    const adminToken = new AccessToken(key, secret, { ttl: 30 });
    adminToken.addGrant({ roomAdmin: true, room });
    const res = await send(rt, endpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer " + await adminToken.toJwt(),
      },
      body: JSON.stringify({
        room,
        identity,
        revokeTokenTs: String(Math.floor(Date.now() / 1000) + 1),
      }),
    });
    if (res.status === 404) {
      const error = await res.json();
      if (error?.code !== "not_found") throw new Failure(502, "revocation_failed");
    } else {
      await result(res);
    }
    await admin.rpc("complete_voice_revocation", { p_id: id });
  }));

  return { completed: jobs.length };
}
