import { timingSafeEqual } from "node:crypto";
import {
  enabled,
  Failure,
  type Fields,
  fields,
  isObject,
  required,
  type Runtime,
  uuid,
  valid,
} from "../_shared/http.ts";
import { api } from "../_shared/supabase.ts";
import { notify } from "./push.ts";
import { revoke } from "./revoke.ts";

function authenticate(rt: Runtime, req: Request) {
  const encoder = new TextEncoder();
  const expected = encoder.encode(required(rt, "MOSAIC_WORKER_SECRET"));
  const supplied = encoder.encode(req.headers.get("x-mosaic-worker") ?? "");
  if (
    expected.length < 32 || expected.length !== supplied.length ||
    !timingSafeEqual(expected, supplied)
  ) {
    throw new Failure(401, "access_denied");
  }
}

async function cleanup(rt: Runtime) {
  enabled(rt, "MOSAIC_CLEANUP_ENABLED");
  const admin = api(rt);
  const rows = await admin.rpc("claim_expired_files");
  if (!Array.isArray(rows) || rows.length > 10) throw new Failure(502, "invalid_batch");
  const files = rows.map((row) => {
    if (isObject(row) && uuid(row.id) && typeof row.object_path === "string") {
      const parts = row.object_path.split("/");
      if (parts.length === 2 && uuid(parts[0]) && parts[1] === row.id) {
        return { id: row.id, path: row.object_path };
      }
    }
    throw new Failure(502, "invalid_path");
  });

  if (files.length) {
    // Storage handles physical deletion. SQL validates absence before acknowledgement.
    await admin.removeFiles(files.map((file) => file.path));
    for (const { id } of files) {
      await admin.rpc("complete_file_cleanup", { p_id: id });
    }
  }
  return { completed: files.length };
}

export async function worker(rt: Runtime, req: Request, input: Fields) {
  if (input.task === "deliver") {
    // An opaque, single-use wake-up. The caller cannot choose the recipient,
    // event, FCM content or any privileged worker operation.
    fields(input, ["task", "job"]);
    valid(uuid(input.job));
    enabled(rt, "MOSAIC_PUSH_ENABLED");
    const targets = await api(rt).rpc("claim_push", { p_job: input.job });
    await notify(rt, targets);
    return { received: true };
  }
  authenticate(rt, req);
  if (input.task === "notify") {
    fields(input, ["task", "notification_id"]);
    valid(uuid(input.notification_id));
    enabled(rt, "MOSAIC_PUSH_ENABLED");
    const targets = await api(rt).rpc("notification_targets", {
      p_notification: input.notification_id,
    });
    return await notify(rt, targets);
  }
  fields(input, ["task"]);
  if (input.task === "revoke") return await revoke(rt);
  valid(input.task === "cleanup");
  return await cleanup(rt);
}
