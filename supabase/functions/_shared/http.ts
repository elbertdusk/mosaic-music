// Dependencies are injectable so tests run without the network or any environment access.
export interface Runtime {
  env(name: string): string | undefined;
  fetch(url: URL, options: RequestInit): Promise<Response>;
}

export const runtime: Runtime = {
  env: (name) => Deno.env.get(name),
  fetch: (url, options) => fetch(url, options),
};

export class Failure extends Error {
  constructor(readonly status: number, code: string) {
    super(code);
  }
}

export function required(rt: Runtime, name: string): string {
  const value = rt.env(name);
  if (!value) throw new Failure(503, "not_configured");
  return value;
}

export function enabled(rt: Runtime, flag: string) {
  if (rt.env(flag) !== "true") throw new Failure(503, "disabled");
}

export type Fields = Record<string, unknown>;
export function isObject(value: unknown): value is Fields {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function uuid(value: unknown): value is string {
  return typeof value === "string" &&
    /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(value);
}

export function valid(condition: unknown): asserts condition {
  if (!condition) throw new Failure(400, "invalid_request");
}

export function fields(input: Fields, allowed: string[]) {
  valid(Object.keys(input).every((key) => allowed.includes(key)));
}

export async function readBytes(req: Request, limit: number) {
  valid(req.body);
  const length = req.headers.get("content-length");
  const declared = Number(length ?? limit);
  if (declared > limit) throw new Failure(413, "too_large");
  valid(Number.isInteger(declared) && declared > 0);
  const buffer = new Uint8Array(declared);
  let size = 0;
  for await (const chunk of req.body) {
    if (size + chunk.length > buffer.length) throw new Failure(413, "too_large");
    buffer.set(chunk, size);
    size += chunk.length;
  }
  valid(size > 0 && (length === null || size === declared));
  return buffer.subarray(0, size);
}

async function body(req: Request): Promise<Fields> {
  if (req.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    throw new Failure(415, "json_required");
  }
  const buffer = await readBytes(req, 2048);
  try {
    const data = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(buffer));
    if (isObject(data)) return data;
  } catch { /* Do not include the input in errors. */ }
  throw new Failure(400, "invalid_request");
}

type Handler = (rt: Runtime, req: Request, input: Fields) => Promise<Fields>;

export function endpoint(handler: Handler, rt: Runtime = runtime) {
  return rawEndpoint(async (rt, req) => handler(rt, req, await body(req)), rt);
}

export function rawEndpoint(
  handler: (rt: Runtime, req: Request) => Promise<Fields>,
  rt: Runtime = runtime,
) {
  return async (req: Request): Promise<Response> => {
    const headers = { "cache-control": "no-store" };
    try {
      if (req.method !== "POST") throw new Failure(405, "post_required");
      return Response.json(await handler(rt, req), { headers });
    } catch (error) {
      // Network errors may contain credentials, signed URLs or provider data.
      const safe = error instanceof Failure ? error : new Failure(502, "upstream_error");
      return Response.json({ error: safe.message }, { status: safe.status, headers });
    }
  };
}

export async function send(rt: Runtime, url: URL, options: RequestInit): Promise<Response> {
  return await rt.fetch(url, {
    ...options,
    redirect: "error",
    signal: AbortSignal.timeout(6000),
  });
}

export async function result(res: Response): Promise<unknown> {
  if (!res.ok) {
    await res.body?.cancel();
    throw new Failure(res.status === 429 ? 429 : 502, "upstream_error");
  }
  return res.status === 204 ? null : await res.json();
}
