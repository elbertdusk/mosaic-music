import { endpoint, type Runtime } from "../_shared/http.ts";
import { playback } from "../mosaic-playback/handler.ts";

const actor = crypto.randomUUID(), session_id = crypto.randomUUID(), item_id = crypto.randomUUID();
const args = { session_id, item_id, revision: 2 };
const item = {
  session_id,
  id: item_id,
  revision: 2,
  provider: "youtube",
  media_id: "test_fixture".slice(0, 11),
  state: "playing",
};
const ctx = { item, actor, control: true, server_now: new Date().toISOString() };
const video = {
  id: item.media_id,
  snippet: { title: "Fixture", channelTitle: "Creator", liveBroadcastContent: "none" },
  status: { privacyStatus: "public", embeddable: true, uploadStatus: "processed" },
  contentDetails: { duration: "PT1M5S" },
};
const auth = "Bearer " + Array.from({ length: 3 }, () => crypto.randomUUID()).join(".");
function check(value: unknown): asserts value {
  if (!value) throw new Error("Contract mismatch");
}
async function run(input: object, responses: unknown[], expected: number, rights?: object) {
  const calls: { url: URL; options: RequestInit }[] = [];
  const env: Record<string, string> = {
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_ANON_KEY: crypto.randomUUID(),
    SUPABASE_SERVICE_ROLE_KEY: crypto.randomUUID(),
    YOUTUBE_API_KEY: crypto.randomUUID(),
    AUDIUS_API_KEY: crypto.randomUUID(),
  };
  if (rights) env.MOSAIC_AUDIUS_RIGHTS = JSON.stringify(rights);
  const rt: Runtime = {
    env: (key) => env[key],
    fetch: (url, options) => {
      calls.push({ url, options });
      check(options.redirect === "error" && responses.length);
      return Promise.resolve(Response.json(responses.shift()));
    },
  };
  const res = await endpoint(playback, rt)(
    new Request("https://example.invalid", {
      method: "POST",
      headers: { "content-type": "application/json", "authorization": auth },
      body: JSON.stringify({ ...args, ...input }),
    }),
  );
  check(res.status === expected && responses.length === 0);
  return { calls, data: await res.json() };
}
Deno.test("queue rejects actor injection, stale requests and guests before provider calls", async () => {
  check(!(await run({ command: "pause", actor }, [], 400)).calls.length);
  check((await run({ command: "play" }, [{ error: "stale" }], 409)).calls.length === 1);
  check((await run({ command: "resume" }, [{ ...ctx, control: false }], 403)).calls.length === 1);
});
Deno.test("videos require a public, embeddable item and an in-range seek", async () => {
  await run({ command: "resume" }, [ctx, {
    items: [{ ...video, status: { ...video.status, embeddable: false } }],
  }], 403);
  await run({ command: "seek", offset_ms: 65000 }, [ctx, { items: [video] }], 400);
  const { calls } = await run(
    { command: "seek", offset_ms: 64000 },
    [ctx, { items: [video] }, ctx],
    200,
  );
  check(
    calls[1].url.pathname === "/youtube/v3/videos" &&
      !new Headers(calls[1].options.headers).has("Authorization"),
  );
  check(new Headers(calls[0].options.headers).get("Authorization") === auth);
  check(
    calls[2].url.pathname.endsWith("/apply_playback") &&
      JSON.parse(String(calls[2].options.body)).p_actor === actor,
  );
});
Deno.test("Audius refuses absent, expired or gated rights and never requests audio", async () => {
  const context = { ...ctx, item: { ...item, provider: "audius" } };
  const grant = {
    license: "fixture",
    worldwide: true,
    background: true,
    shared: true,
    public_domain: true,
    expires_at: "2000-01-01",
  };
  await run({ command: "listen" }, [context], 403);
  await run({ command: "listen" }, [context], 403, { [item.media_id]: grant });
  const rights = {
    [item.media_id]: { ...grant, expires_at: new Date(Date.now() + 60000).toISOString() },
  };
  const track = {
    id: item.media_id,
    license: "fixture",
    is_streamable: true,
    is_available: true,
    is_unlisted: false,
    is_stream_gated: false,
    access: { stream: true },
    user: { name: "Creator", is_available: true, is_deactivated: false },
    title: "Fixture",
    duration: 60,
  };
  await run(
    { command: "listen" },
    [context, { data: { ...track, is_stream_gated: true } }],
    403,
    rights,
  );
  const { calls, data } = await run(
    { command: "listen" },
    [context, { data: track }, context],
    200,
    rights,
  );
  check(
    calls[1].url.pathname === "/v1/tracks/" + item.media_id && data.metadata.duration_ms === 60000,
  );
  check(calls[2].url.pathname.endsWith("/queue_context"));
});
Deno.test("vote threshold and permitted stop commands never need media access", async () => {
  await run({ command: "vote_skip" }, [{ ...ctx, control: false }, { error: "votes" }], 409);
  await run({ command: "skip" }, [ctx, ctx], 200);
});

Deno.test("bundled audio follows a fresh room revision and never resolves to provider audio", async () => {
  const local = { ...ctx, item: { ...item, provider: "audius", media_id: "mosaic_original_blue" } };
  await run({ command: "listen" }, [local], 403);
  const params = { command: "listen", originals: 1 };
  await run(params, [local, { error: "stale" }], 409);
  const { calls, data } = await run(params, [local, local], 200);
  check(calls.length === 2 && calls.every((c) => c.url.pathname.endsWith("/rpc/queue_context")));
  check(
    data.metadata.original === local.item.media_id && data.metadata.duration_ms === 92000 &&
      !("url" in data.metadata),
  );
  await run({ command: "seek", offset_ms: 92000 }, [local], 400);
  await run(
    params,
    [{ ...local, item: { ...local.item, media_id: "mosaic_original_other" } }],
    403,
  );
});
