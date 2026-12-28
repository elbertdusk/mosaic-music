import {
  Failure,
  type Fields,
  isObject,
  required,
  result,
  type Runtime,
  send,
  uuid,
} from "./http.ts";

export function api(rt: Runtime, authorization?: string) {
  const url = new URL(required(rt, "SUPABASE_URL"));
  const keys = rt.env(authorization ? "SUPABASE_PUBLISHABLE_KEYS" : "SUPABASE_SECRET_KEYS");
  const apikey = (keys && JSON.parse(keys).default) ||
    required(rt, authorization ? "SUPABASE_ANON_KEY" : "SUPABASE_SERVICE_ROLE_KEY");
  const headers = new Headers({ apikey, "content-type": "application/json" });
  if (authorization) headers.set("Authorization", authorization);
  else if (!apikey.startsWith("sb_secret_")) headers.set("Authorization", "Bearer " + apikey);

  async function request(path: string, method: string, body?: Fields) {
    const res = await send(rt, new URL(path, url), { method, headers, body: JSON.stringify(body) });
    if (authorization && [401, 403].includes(res.status)) {
      await res.body?.cancel();
      throw new Failure(res.status, "access_denied");
    }
    return await result(res);
  }

  return {
    getUser: () => request("/auth/v1/user", "GET"),
    rpc: (name: string, params: Fields = {}) => request("/rest/v1/rpc/" + name, "POST", params),
    upload: async (room: string, id: string, mime: string, bytes: Uint8Array<ArrayBuffer>) => {
      const path = new URL("/storage/v1/object/room-files/" + room + "/" + id, url);
      const uploadHeaders = new Headers(headers);
      uploadHeaders.set("content-type", mime);
      uploadHeaders.set("cache-control", "max-age=0");
      uploadHeaders.set("x-upsert", "false");
      return await result(
        await send(rt, path, { method: "POST", headers: uploadHeaders, body: bytes }),
      );
    },
    removeFiles: (paths: string[]) =>
      request("/storage/v1/object/room-files", "DELETE", { prefixes: paths }),
  };
}

export async function authorize(
  rt: Runtime,
  req: Request,
  scope: "livekit" | "audius" | "youtube" | "upload",
) {
  const auth = req.headers.get("authorization");
  if (!auth || !/^Bearer [\w-]+\.[\w-]+\.[\w-]+$/i.test(auth)) {
    throw new Failure(401, "authentication_required");
  }
  const client = api(rt, auth);
  const user = await client.getUser();
  if (
    !isObject(user) || !uuid(user.id) || user.role !== "authenticated" ||
    user.is_anonymous || !isObject(user.app_metadata) || user.app_metadata.provider !== "google"
  ) {
    throw new Failure(403, "access_denied");
  }

  // Forward the caller's JWT for both quota and authorization. Never elevate here.
  const allowed = await client.rpc("edge_quota", { p_scope: scope });
  if (allowed !== true) throw new Failure(429, "rate_limited");
  return { id: user.id, rpc: client.rpc };
}
