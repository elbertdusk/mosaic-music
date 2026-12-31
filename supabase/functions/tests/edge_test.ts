import { Image } from "imagescript";
import { exportPKCS8, generateKeyPair, jwtVerify } from "jose";
import { endpoint, type Fields, isObject, rawEndpoint, type Runtime } from "../_shared/http.ts";
import { media } from "../mosaic-media/handler.ts";
import { voice } from "../mosaic-voice/handler.ts";
import { upload } from "../mosaic-upload/handler.ts";
import { worker } from "../mosaic-worker/handler.ts";

// No fixture values in assertion messages. Credentials and keys are ephemeral.
function check(value: unknown): asserts value {
  if (!value) throw new Error("Contract check failed");
}
const uid = crypto.randomUUID();
const sid = crypto.randomUUID();
const id = crypto.randomUUID();
const user = {
  id: uid,
  app_metadata: { provider: "google" },
  role: "authenticated",
  is_anonymous: false,
};
const search = { provider: "audius", query: "demo" };
const join = { session_id: sid };
const notify = { task: "notify", notification_id: id };
const auth = "Bearer " + Array.from({ length: 3 }, () => crypto.randomUUID()).join(".");

function mock(...responses: unknown[]) {
  const env: Record<string, string> = {
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: crypto.randomUUID() }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_" + crypto.randomUUID() }),
    YOUTUBE_API_KEY: crypto.randomUUID(),
    AUDIUS_API_KEY: crypto.randomUUID(),
    LIVEKIT_URL: "wss://example.livekit.cloud",
    LIVEKIT_API_KEY: crypto.randomUUID(),
    LIVEKIT_API_SECRET: crypto.randomUUID(),
    MOSAIC_WORKER_SECRET: crypto.randomUUID(),
  };
  const calls: { url: URL; headers: Headers; options: RequestInit }[] = [];
  const reads: string[] = [];
  const rt: Runtime = {
    env: (key) => {
      reads.push(key);
      return env[key];
    },
    fetch: (url, options) => {
      calls.push({ url, options, headers: new Headers(options.headers) });
      check(responses.length && options.redirect === "error" && options.signal);
      const response = responses.shift();
      if (response instanceof Error) throw response;
      return Promise.resolve(response instanceof Response ? response : Response.json(response));
    },
  };

  async function invoke(
    handler: Parameters<typeof endpoint>[0],
    input: unknown,
    status = 200,
    headers: Record<string, string> = handler === worker
      ? { "x-mosaic-worker": env.MOSAIC_WORKER_SECRET }
      : { Authorization: auth },
  ) {
    const request = new Request("https://example.invalid/", {
      method: "POST",
      headers: { "content-type": "application/json", ...headers },
      body: JSON.stringify(input),
    });
    const res = await endpoint(handler, rt)(request);
    check(res.status === status && res.headers.get("cache-control") === "no-store");
    const data: Fields = await res.json();
    if (status >= 400) check(Object.keys(data).length === 1 && typeof data.error === "string");
    return data;
  }

  return { env, reads, invoke, calls, rt };
}

Deno.test("rejects malformed, oversize, ambiguous and forged requests before any fetch", async () => {
  const m = mock();
  await m.invoke(media, [], 400);
  await m.invoke(media, { ...search, query: "a".repeat(2049) }, 413);
  await m.invoke(media, { ...search, provider: "custom" }, 400);
  await m.invoke(voice, { ...join, can_publish: true }, 400);
  await m.invoke(voice, { session_id: "abc" }, 400);
  await m.invoke(voice, join, 401, {});
  await m.invoke(worker, notify, 401, { Authorization: auth });
  await m.invoke(worker, notify, 401, { "x-mosaic-worker": crypto.randomUUID() });
  await m.invoke(worker, { ...notify, device_token: crypto.randomUUID() }, 400);
  await m.invoke(worker, { task: "cleanup", path: "avatars" }, 400);
  check(!m.calls.length);
});

Deno.test("push wakes reference one job only; replays never reach Google or expose target counts", async () => {
  const m = mock([]);
  const wake = { task: "deliver", job: crypto.randomUUID() };
  await m.invoke(worker, wake, 503, {});
  m.env.MOSAIC_PUSH_ENABLED = "true";
  await m.invoke(worker, { ...wake, notification_id: id }, 400, {});
  await m.invoke(worker, { ...wake, job: "bad" }, 400, {});
  await m.invoke(worker, { ...wake, task: "revoke" }, 401, {});
  const response = await m.invoke(worker, wake, 200, {});
  check(m.calls.length === 1 && m.calls[0].url.pathname.endsWith("/rpc/claim_push"));
  check(
    response.received === true && !("accepted" in response) &&
      !m.reads.includes("FCM_SERVICE_ACCOUNT_JSON"),
  );
});

Deno.test("rejects revoked, anonymous, non-Google and throttled calls", async () => {
  for (
    const remote of [
      new Response(null, { status: 401 }),
      { ...user, is_anonymous: true },
      { ...user, app_metadata: { provider: "email" } },
    ]
  ) {
    const m = mock(remote);
    await m.invoke(media, search, remote instanceof Response ? 401 : 403);
    check(m.calls.length === 1);
  }
  const m = mock(user, false);
  await m.invoke(media, search, 429);
  check(m.calls.length === 2 && !m.reads.includes("AUDIUS_API_KEY"));
});

Deno.test("voice admission uses the user identity and denies malformed or absent grants", async () => {
  for (const access of [null, {}, { can_publish: "true" }]) {
    const m = mock(user, true, access);
    await m.invoke(voice, join, 403);
    check(m.calls[2].url.pathname === "/rest/v1/rpc/voice_access");
    check(m.calls[2].options.body === JSON.stringify({ p_session: sid }));
    check(m.calls.every((call) => call.headers.get("Authorization") === auth));
    check(!m.reads.includes("LIVEKIT_API_SECRET") && !m.reads.includes("SUPABASE_SECRET_KEYS"));
  }
});

Deno.test("all LiveKit operations stop before credential access until rotation is confirmed", async () => {
  const m = mock(user, true, { can_publish: true });
  await m.invoke(voice, join, 503);
  await m.invoke(worker, { task: "revoke" }, 503);
  check(!m.reads.some((key) => key.startsWith("LIVEKIT_")));
  check(m.calls.length === 3);
});

Deno.test("signed voice tokens are session-scoped and grant at most microphone publishing", async () => {
  for (const can_publish of [true, false]) {
    const m = mock(user, true, { can_publish });
    m.env.MOSAIC_LIVEKIT_ROTATION_CONFIRMED = "true";
    const result = await m.invoke(voice, join);
    check(typeof result.token === "string" && result.url === m.env.LIVEKIT_URL);
    const key = new TextEncoder().encode(m.env.LIVEKIT_API_SECRET);
    const { payload } = await jwtVerify(result.token, key, {
      algorithms: ["HS256"],
      issuer: m.env.LIVEKIT_API_KEY,
      subject: uid,
    });
    check(payload.exp && payload.nbf && payload.exp - payload.nbf <= 61);
    const grant = payload.video;
    check(isObject(grant) && grant.room === "mosaic-" + sid && grant.roomJoin);
    check(grant.canSubscribe && grant.canPublish === can_publish && !grant.roomAdmin);
    check(grant.canPublishData === false && grant.canUpdateOwnMetadata === false);
    check(JSON.stringify(grant.canPublishSources) === (can_publish ? '["microphone"]' : undefined));
  }
});

Deno.test("Audius returns eligible catalog metadata only, never licenses shared playback", async () => {
  const artist = {
    is_available: true,
    is_deactivated: false,
    id: "artist",
    name: "Name",
    handle: "handle",
  };
  const item = {
    id: "track",
    title: "Name",
    user: artist,
    is_unlisted: false,
    access: { stream: true },
    is_available: true,
    is_stream_gated: false,
    stream: crypto.randomUUID(),
  };
  const m = mock(
    user,
    true,
    {
      data: [item, { ...item, access: {} }, { ...item, is_unlisted: true }, {
        ...item,
        is_stream_gated: true,
      }, { ...item, is_available: false }],
    },
    user,
    true,
    { data: [artist, { ...artist, is_deactivated: true }] },
  );
  const { items } = await m.invoke(media, search);
  check(Array.isArray(items) && items.length === 1 && !("stream" in items[0]));
  check(items[0].shared_playback_allowed === false);
  check(
    m.calls[2].url.pathname === "/v1/tracks/search" && !m.calls[2].headers.has("Authorization"),
  );
  const result = await m.invoke(media, { ...search, kind: "artist" });
  check(Array.isArray(result.items) && result.items.length === 1);
  check(m.calls[5].url.pathname === "/v1/users/search");
});

Deno.test("music admission binds session, fresh provider metadata and independent personal and room rights", async () => {
  const request = { id: "track", provider: "audius", kind: "check" };
  const song = {
    id: "track",
    title: "Track",
    duration: 61,
    license: "fixture",
    access: { stream: true },
    is_available: true,
    is_unlisted: false,
    is_streamable: true,
    is_stream_gated: false,
    user: {
      name: "Name",
      id: "artist",
      handle: "artist",
      is_available: true,
      is_deactivated: false,
    },
  };
  const review = {
    license: "fixture",
    worldwide: true,
    shared: true,
    background: true,
    public_domain: true,
    expires_at: new Date(Date.now() + 60000).toISOString(),
  };
  for (const rights of ["{", "{}", JSON.stringify({ track: { ...review, background: false } })]) {
    const m = mock(user, true);
    m.env.MOSAIC_AUDIUS_RIGHTS = rights;
    await m.invoke(media, request, 403);
    check(m.calls.length === 2);
  }
  const f = mock(
    user,
    true,
    { data: [song] },
    user,
    true,
    { data: song },
    user,
    true,
    user,
    true,
    { data: song },
    user,
    true,
    { data: { ...song, license: "changed" } },
  );
  f.env.MOSAIC_AUDIUS_RIGHTS = JSON.stringify({ track: review });
  const { items } = await f.invoke(media, search);
  check(
    Array.isArray(items) && items[0].shared_playback_allowed && !items[0].personal_playback_allowed,
  );
  const accepted = await f.invoke(media, request);
  check(
    accepted.id === song.id && accepted.shared_playback_allowed &&
      Object.keys(accepted).length === 2,
  );
  const personal = { ...request, kind: "personal" };
  await f.invoke(media, personal, 403);
  f.env.MOSAIC_AUDIUS_RIGHTS = JSON.stringify({
    track: { ...review, personal: true, shared: false },
  });
  const result = await f.invoke(media, personal);
  check(
    isObject(result.metadata) && result.metadata.duration_ms === 61000 &&
      typeof result.server_now === "string",
  );
  await f.invoke(media, personal, 403);
  check(f.calls.every((x) => !x.url.pathname.endsWith("/stream")));
  await mock().invoke(media, { ...request, id: "../path" }, 400);
  await mock().invoke(media, personal, 401, {});
  await mock(user, false).invoke(media, personal, 429);
});

Deno.test("bundled room music needs authentication and exact catalog IDs without external requests", async () => {
  const track = { provider: "audius", kind: "check", id: "mosaic_original_window" };
  await mock().invoke(media, track, 401, {});
  const m = mock(user, true, user, true, user, true);
  check((await m.invoke(media, track)).shared_playback_allowed === true);
  const item = await m.invoke(media, { ...track, id: "mosaic_original_blue", kind: "personal" });
  check(isObject(item.metadata) && item.metadata.duration_ms === 92000);
  await m.invoke(media, { ...track, id: "mosaic_original_unknown" }, 403);
  check(m.calls.length === 6);
});

Deno.test("artist tracks are checked against the requested creator", async () => {
  const artist = {
    id: "creator",
    name: "Artist",
    handle: "a",
    profile_picture: {
      "480x480": "https://creator.audius.co/content/picture",
      "150x150": "https://cdn.audius.co/small",
    },
    track_count: 41,
    follower_count: 8201,
    is_available: true,
    is_deactivated: false,
  };
  const track = {
    id: "song",
    title: "Track",
    user: artist,
    is_available: true,
    is_unlisted: false,
    is_stream_gated: false,
    access: { stream: true },
  };
  const req = { provider: "audius", kind: "artistTracks", id: artist.id };
  const m = mock(user, true, {
    data: [track, { ...track, user: { ...artist, id: "other" } }, {
      ...track,
      id: "gated",
      is_stream_gated: true,
    }],
  });
  const result = await m.invoke(media, req);
  check(
    Array.isArray(result.items) && result.items.length === 2 &&
      result.items[1].personal_playback_allowed === false &&
      result.items[0].artist.photo === "https://creator.audius.co/content/picture" &&
      result.items[0].artist.follower_count === 8201 &&
      m.calls[2].url.pathname === "/v1/users/creator/tracks" && result.next_offset === null,
  );
  const next = mock(
    user,
    true,
    { data: Array(25).fill({ ...track, is_unlisted: true }) },
    user,
    true,
    {
      data: [{
        ...track,
        user: { ...artist, profile_picture: { "150x150": "https://audius.co.example.com/steal" } },
      }],
    },
  );
  const page = await next.invoke(media, { ...req, offset: 25 });
  check(
    Array.isArray(page.items) && page.items.length === 0 && page.next_offset === 50 &&
      next.calls[2].url.searchParams.get("offset") === "25",
  );
  const last = await next.invoke(media, { ...req, offset: 50 });
  check(
    Array.isArray(last.items) && last.items[0].artist.photo === null && last.next_offset === null,
  );
  await mock().invoke(media, { ...req, offset: -1 }, 400);
  await mock().invoke(media, { ...req, id: "../x" }, 400);
});

Deno.test("YouTube limits search to embeddable videos and never returns streams", async () => {
  const m = mock(user, true, {
    items: [{
      id: { videoId: "abc1234-def" },
      snippet: { title: "Name", channelTitle: "Channel", url: "hidden" },
    }],
  });
  const { items } = await m.invoke(media, { ...search, provider: "youtube" });
  const { url, headers } = m.calls[2];
  check(headers.get("X-Goog-Api-Key") === m.env.YOUTUBE_API_KEY && !url.searchParams.has("key"));
  check(
    url.searchParams.get("videoEmbeddable") === "true" && url.searchParams.get("type") === "video",
  );
  check(Array.isArray(items) && items.length === 1 && !("url" in items[0]));
});

Deno.test("provider errors do not echo credential-bearing URLs or upstream bodies", async () => {
  for (
    const error of [
      new Error(crypto.randomUUID()),
      new Response(crypto.randomUUID(), { status: 500 }),
    ]
  ) {
    const m = mock(user, true, error);
    const failure = await m.invoke(media, search, 502);
    check(failure.error === "upstream_error");
  }
});

Deno.test("file cleanup is opt-in and validates the entire batch before removal", async () => {
  const m = mock([{ id, object_path: uid + "/" + id }, { id, object_path: uid + "/../avatars" }]);
  await m.invoke(worker, { task: "cleanup" }, 503);
  check(!m.calls.length);
  m.env.MOSAIC_CLEANUP_ENABLED = "true";
  await m.invoke(worker, { task: "cleanup" }, 502);
  check(m.calls.at(-1)?.url.pathname.endsWith("/claim_expired_files"));
});

Deno.test("cleanup never acknowledges failed Storage requests", async () => {
  const path = uid + "/" + id;
  for (const success of [false, true]) {
    const m = mock(
      [{ id, object_path: path }],
      success ? [{ name: path }] : new Response(null, { status: 500 }),
      new Response(null, { status: 204 }),
    );
    m.env.MOSAIC_CLEANUP_ENABLED = "true";
    await m.invoke(worker, { task: "cleanup" }, success ? 200 : 502);
    check(
      m.calls[1].options.method === "DELETE" &&
        m.calls[1].url.pathname === "/storage/v1/object/room-files",
    );
    check(m.calls[1].options.body === JSON.stringify({ prefixes: [path] }));
    check(
      success ? m.calls[2].url.pathname.endsWith("/complete_file_cleanup") : m.calls.length === 2,
    );
  }
});

Deno.test("voice revocation scopes removal to the database job and retries transient failures", async () => {
  for (const status of [200, 404, 500]) {
    const m = mock(
      [{ id, session_id: sid, user_id: uid }],
      Response.json(status === 404 ? { code: "not_found" } : {}, { status }),
      new Response(null, { status: 204 }),
    );
    m.env.MOSAIC_LIVEKIT_ROTATION_CONFIRMED = "true";
    await m.invoke(worker, { task: "revoke" }, status === 500 ? 502 : 200);
    const call = m.calls[1];
    check(
      call.url.href === "https://example.livekit.cloud/twirp/livekit.RoomService/RemoveParticipant",
    );
    const parsed = JSON.parse(String(call.options.body));
    check(
      parsed.identity === uid && parsed.room === "mosaic-" + sid &&
        Number(parsed.revokeTokenTs) > 0,
    );
    check(
      status === 500
        ? m.calls.length === 2
        : m.calls[2].url.pathname.endsWith("/complete_voice_revocation"),
    );
  }
});

Deno.test("notification opt-out or no authorized devices skips Google entirely", async () => {
  const m = mock([]);
  await m.invoke(worker, notify, 503);
  m.env.MOSAIC_PUSH_ENABLED = "true";
  check((await m.invoke(worker, notify)).accepted === 0);
  check(m.calls.length === 1 && m.calls[0].url.pathname.endsWith("/notification_targets"));
  check(!m.reads.includes("FCM_SERVICE_ACCOUNT_JSON"));
});

Deno.test("FCM uses a scoped assertion and sends a generic visible alert once per device", async () => {
  const { publicKey, privateKey } = await generateKeyPair("RS256", { extractable: true });
  const device_token = crypto.randomUUID();
  const access_token = crypto.randomUUID();
  const m = mock([{ device_token }, { device_token }], { access_token }, { name: "accepted" });
  m.env.MOSAIC_PUSH_ENABLED = "true";
  m.env.FCM_SERVICE_ACCOUNT_JSON = JSON.stringify({
    type: "service_account",
    project_id: "subtle-sublime-519102-r7",
    client_email: "service@example.invalid",
    private_key: await exportPKCS8(privateKey),
  });
  check((await m.invoke(worker, notify)).accepted === 1);
  const assertion = new URLSearchParams(String(m.calls[1].options.body)).get("assertion");
  check(assertion);
  const { payload } = await jwtVerify(assertion, publicKey, {
    algorithms: ["RS256"],
    audience: "https://oauth2.googleapis.com/token",
  });
  check(payload.scope === "https://www.googleapis.com/auth/firebase.messaging");
  const message = JSON.parse(String(m.calls[2].options.body)).message;
  check(
    m.calls.length === 3 && m.calls[2].headers.get("authorization") === "Bearer " + access_token,
  );
  check(
    message.token === device_token && message.notification.title === "Mosaic" &&
      message.notification.body === "You have new activity.",
  );
  check(
    message.android.notification.visibility === "PRIVATE" &&
      message.apns.headers["apns-collapse-id"] === "mosaic-activity",
  );
  check(JSON.stringify(message.data) === '{"type":"notifications_changed"}');
});

function postImage(rt: Runtime, mime: string, body: BodyInit, length?: number) {
  const headers = new Headers({ "content-type": mime, "x-mosaic-room": sid, authorization: auth });
  if (length !== undefined) headers.set("content-length", String(length));
  const req = new Request("https://example.invalid/", { method: "POST", body, headers });
  return rawEndpoint(upload, rt)(req);
}

Deno.test("uploads use caller reservations, fixed paths, isolated service credentials and caller registration", async () => {
  const pixel = new Image(1, 1);
  for (
    const [mime, bytes] of [
      ["image/png", await pixel.encodePNG()],
      ["image/jpeg", await pixel.encodeJPEG()],
      ["image/webp", await pixel.encodeWebP({ threads: 1 })],
    ] as const
  ) {
    const m = mock(user, true, id, {}, id);
    const res = await postImage(m.rt, mime, bytes, bytes.length);
    check(
      res.status === 200 && JSON.stringify(await res.json()) === JSON.stringify({ file_id: id }),
    );
    check(m.calls[2].url.pathname.endsWith("/reserve_file"));
    check(
      m.calls[2].options.body ===
        JSON.stringify({ p_room: sid, p_bytes: bytes.length, p_mime: mime }),
    );
    const put = m.calls[3];
    check(put.url.pathname === "/storage/v1/object/room-files/" + sid + "/" + id);
    check(
      put.options.method === "POST" && put.headers.get("content-type") === mime &&
        put.headers.get("x-upsert") === "false",
    );
    check(put.headers.get("apikey")?.startsWith("sb_secret_") && !put.headers.has("authorization"));
    check(m.calls[4].url.pathname.endsWith("/register_file"));
    check(m.calls.every((call) => call === put || call.headers.get("authorization") === auth));
  }
});

Deno.test("rejects unsupported MIME, mismatched, truncated and oversized images without elevation", async () => {
  const png = await new Image(1, 1).encodePNG();
  for (
    const [mime, bytes, status] of [
      ["image/svg+xml", "<svg/>", 415],
      ["image/jpeg", png, 415],
      ["image/png", png.slice(0, 13), 415],
      ["image/png", new Uint8Array(10_000_001), 413],
    ] as const
  ) {
    const m = mock(user, true);
    check((await postImage(m.rt, mime, bytes)).status === status);
    check(!m.reads.includes("SUPABASE_SECRET_KEYS") && m.calls.length <= 2);
  }
});

Deno.test("upload denial and post-upload permission changes never expose object paths", async () => {
  const png = await new Image(1, 1).encodePNG();
  for (const allowed of [false, true]) {
    const m = mock(user, true, allowed ? id : null, {}, null);
    const res = await postImage(m.rt, "image/png", png, png.length);
    check(res.status === 403 && Object.keys(await res.json()).join() === "error");
    check(m.calls.length === (allowed ? 5 : 3));
    check(m.reads.includes("SUPABASE_SECRET_KEYS") === allowed);
  }
});
