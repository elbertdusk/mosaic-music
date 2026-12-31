import { importPKCS8, SignJWT } from "jose";
import { Failure, isObject, required, result, type Runtime, send } from "../_shared/http.ts";

const project = "subtle-sublime-519102-r7";
const oauth = new URL("https://oauth2.googleapis.com/token");
const fcm = new URL("https://fcm.googleapis.com/v1/projects/" + project + "/messages:send");

// Scope service-account access to FCM only. Never use a URL from a credential file.
async function accessToken(rt: Runtime): Promise<string> {
  const service = JSON.parse(required(rt, "FCM_SERVICE_ACCOUNT_JSON"));
  if (
    service.project_id !== project || service.type !== "service_account" ||
    typeof service.client_email !== "string" || typeof service.private_key !== "string"
  ) {
    throw new Failure(503, "invalid_fcm_project");
  }
  const key = await importPKCS8(service.private_key, "RS256");
  const assertion = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256" })
    .setIssuer(service.client_email).setAudience(oauth.href)
    .setIssuedAt().setExpirationTime("5m").sign(key);

  const token = await result(
    await send(rt, oauth, {
      method: "POST",
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion,
      }),
    }),
  );
  if (!isObject(token) || typeof token.access_token !== "string" || !token.access_token) {
    throw new Failure(502, "oauth_failed");
  }
  return token.access_token;
}

export async function notify(rt: Runtime, rows: unknown) {
  if (!Array.isArray(rows) || rows.length > 5) throw new Failure(502, "invalid_targets");
  const targets = new Set(rows.map((row) => {
    if (!isObject(row) || typeof row.device_token !== "string" || !row.device_token) {
      throw new Failure(502, "invalid_target");
    }
    return row.device_token;
  }));
  if (!targets.size) return { accepted: 0 };
  const bearer = await accessToken(rt);
  // A generic OS alert and invalidation. The client must re-read authorized content under RLS.
  await Promise.all(Array.from(targets, async (token) => {
    const receipt = await result(
      await send(rt, fcm, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: "Bearer " + bearer },
        body: JSON.stringify({
          message: {
            token,
            data: { type: "notifications_changed" },
            notification: { title: "Mosaic", body: "You have new activity." },
            android: {
              collapse_key: "mosaic-notifications",
              ttl: "60s",
              notification: { tag: "mosaic-activity", visibility: "PRIVATE" },
            },
            apns: {
              headers: {
                "apns-collapse-id": "mosaic-activity",
                "apns-expiration": String(Math.floor(Date.now() / 1000) + 60),
              },
              payload: { aps: { "thread-id": "mosaic-activity" } },
            },
          },
        }),
      }),
    );
    if (!isObject(receipt) || !receipt.name) throw new Failure(502, "push_failed");
  }));
  return { accepted: targets.size };
}
