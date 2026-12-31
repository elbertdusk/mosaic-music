# Mosaic Edge service contracts

All routes use HTTPS POST under `/functions/v1/`. Client routes keep Supabase
gateway JWT verification enabled. Send the project's publishable key in
`apikey` and the signed-in user's bearer JWT in `Authorization`. Never send
service credentials to the app. Use JSON bodies of at most 2,048 bytes except
for the binary upload route. Use lowercase hyphenated UUIDs.

| Function | Request | Response | Per-user development quota |
| --- | --- | --- | --- |
| `mosaic-media` | `{"provider":"audius","query":"artist name","kind":"artist"}` | Provider, kind and up to ten artist or track items | 20/minute |
| `mosaic-media` | `{"provider":"youtube","query":"video title"}` | Provider, video kind and up to ten video items | 3/minute and 10/UTC day |
| `mosaic-playback` | JSON with `session_id`, `item_id`, `revision`, `command` and `offset_ms` for seeks only | Current item, server time and metadata on listen | 40 queue context checks/minute, two per listen |
| `mosaic-voice` | JSON with only `session_id` | `url`, `token`, `expires_in` in seconds | 10/minute |
| `mosaic-upload` | Raw file and `x-mosaic-room` UUID | `file_id` | 5/minute |

Media, voice and upload handlers resolve identity with Auth, require
non-anonymous Google accounts and call `edge_quota` with the user's JWT.
Playback uses PostgREST with the user's JWT and `queue_context`. SQL checks
the current Auth session and account restrictions. Limits use fixed windows. Configure provider
quotas separately, since these limits do not cap project-wide use.
The handler never follows upstream redirects or returns upstream errors,
request bodies, object locations or service credentials. Responses use
`Cache-Control: no-store`. Do not log headers, query strings, bodies or JWTs
in clients, ingress, tracing, reverse proxies or function debugging.

Errors have an `error` code. Expect 400 for invalid fields, 401 for missing or
invalid authentication, 403 for denied actions, 405 for wrong methods, 413
for size, 415 for media type, 429 for throttling, 502 for upstream failure
and 503 for disabled or unconfigured features. Gateway errors can differ.
Reauthenticate on 401. Refresh authorization on 403. Avoid retrying
non-idempotent uploads after timeouts until room state has been reconciled.

## Provider boundaries

- Search accepts 2–100 characters after trimming. Audius defaults to
  `kind: track` and also supports `artist`. Artist entries include the public
  handle, verification flag, bio, counts and a sanitized HTTPS photo URL if
  available. Request `kind: artistTracks` with an artist `id`, provider
  `audius` and numeric `offset` instead of a query for public releases.
  This endpoint includes catalog-only releases. Match each track's own user
  ID. Advance by the returned `next_offset` even if the filtered page is
  empty. A null offset ends the list. The catalog uses the public
  app identifier from `AUDIUS_API_KEY` in the SDK's `api_key` query parameter.
  Do not put a delegated bearer credential there. Track search omits gated,
  unavailable, unlisted and access-denied items, expose the reported license
  if present and return two advisory flags, `personal_playback_allowed` and
  `shared_playback_allowed`. Missing reviews, unknown metadata or malformed
  rights fail closed. No stream URL is returned. Check the current Audius terms, regional availability,
  attribution, track license and each listener's entitlement before any
  shared playback. No playback rights have been approved here.
- YouTube uses `YOUTUBE_API_KEY` in an API key header and requests strict
  filtering, video-only results, syndication and embeddability. Only the
  ID, title and channel are returned. The client must use a visible official
  IFrame Player and handle current playback restrictions. No audio extraction,
  background playback, mirroring or caching of media is implemented.
- For voice, request a token only after joining the active session. Use
  `room_voice_action` for microphone intent. The caller cannot supply a room
  name, participant ID, role or grant. The `voice_access` RPC checks the
  current participant, permissions, restrictions and pending revocation.
  Tokens use the user's UUID in `mosaic-{session UUID}`. Listener tokens
  cannot publish. A mic grant allows only microphone tracks. Data publishing,
  administrative access and self-managed metadata are excluded.
- Token TTL is 60 seconds for admission. An existing LiveKit session can
  outlive the join token. Run the revocation worker on changes and drain
  retries promptly. Test removal of a connected participant, re-use of a
  previous token, provider refresh, reconnect and clock skew before rollout.
  An absent participant response alone cannot prove a prior token was revoked.

## Playback authorization

Use the [room protocol](rooms.md) for command state, optimistic revision and
server clock semantics. The additional `listen` command checks participant
access and rechecks the revision after the metadata lookup. The provider
ID comes from the existing queue item. The caller cannot specify a stream
URL or replace the requester. A 409 response can mean a stale queue or a
skip vote below the threshold. Refresh before issuing another command.

YouTube requires a processed, public, embeddable, non-live video with a
known duration and no reported region restriction. Only the visible official
player resolves the media. Audius eligibility requires an entry keyed by
track ID in the server-only `MOSAIC_AUDIUS_RIGHTS` JSON object. Each reviewed
entry requires `public_domain`, `worldwide` and `background` true,
plus `personal` for individual listening or `shared` for room listening,
an exact `license` match and a future ISO `expires_at`. The development gate
is deliberately limited to reviewed public-domain recordings. The public
catalog is not a license. The server checks attribution, provider access and
streamability for each qualifying operation. The app uses the public provider
stream only after admission. No recording has been approved during setup.

### Metadata and playback checks

For `mosaic-media` send `provider` as `audius`, a single track `id` and
`kind` as one of the two values below. Both paths require an authenticated
Google identity, an active account, server quota and fresh provider metadata.

| Kind | Response | Use |
| --- | --- | --- |
| `check` | ID and true shared eligibility | Check before inserting a request from search, a saved song or a playlist. |
| `personal` | ID, server time and approved title, artist, duration and expiry | Start or recheck private listening. |

An untrusted client can skip the app's preflight. The database still controls
queue writes. The playback function independently validates room access,
revision and rights on play, resume, approval, seek and listen. Saved labels
never authorize playback. Individual playback checks access every 30 seconds
and stops on expiry, authorization loss, completion, explicit stop or logout.
UI controls use Music as the category and credit the artist. Confirm current
provider attribution requirements before public distribution.

Bundled titles use two fixed media IDs in the existing music queue. Requests
use the normal authorization path. Version 0.4.0 sends `originals: 1`
on playback calls. For these two IDs the response binds a local asset by ID,
never a path or URL. Older listeners receive an unavailable response.
Third-party tracks always require their own review.

## Room files

Use `image/jpeg`, `image/png`, `image/webp`, `application/pdf`, `text/plain`,
`video/mp4`, `audio/mp4` or `audio/wav` as the content type.
Multipart bodies, content encoding and URL query parameters are rejected.
The development decoder accepts single-frame images up to 4,000,000 pixels
and 10,000,000 input bytes, subject to the owner's smaller limit. The pixel
bound limits decoder memory on shared Edge infrastructure. Test CPU and
memory on representative phones' images before raising it. Verification
includes actual byte count, format, trailer, dimensions and decoding.
A valid image can still contain sensitive EXIF data. The original bytes are
preserved. Add metadata privacy controls and content safety review before
public sharing. UTF-8 plain text has a 1 MB ceiling. The static PDF subset
requires a classic cross-reference table and excludes common interactive
actions, embedded files, forms, object streams and encryption. Supported
containers include PCM WAV and non-fragmented MP4/M4A with corresponding track
headers. These structural checks cannot guarantee safe or decodable content.
Keep uploads in development until isolated malware scanning, renderer hardening,
rights verification and abuse review are complete.

1. The caller's JWT reserves a unique file ID through `reserve_file`.
2. The server inserts into the private `room-files` bucket without upsert,
   using only the reserved room/file UUID path.
3. The caller's JWT invokes `register_file`. The transaction rechecks
   membership, permission, object size and provider MIME metadata. Failed
   registrations stay inaccessible. Abandoned reservations are due in ten
   minutes.
4. Download through the authenticated Storage API under RLS. Expired files
   and original bytes when downloads are disabled remain inaccessible
   through this route. Do not distribute long-lived signed URLs.

## Trusted worker

`mosaic-worker` is a separate machine endpoint. Automatic delivery takes
only a one-time job ID. The other three operations use a dedicated random
`MOSAIC_WORKER_SECRET` in `x-mosaic-worker` with constant-time comparison.
Gateway JWT checks are disabled **only** here. A user JWT or an API key
alone cannot authorize a job. Keep the worker credential out of clients and
scheduler SQL. Provision a minimum of 32 random bytes encoded as base64url
in server-side secret storage. Use Vault or another protected scheduler
binding. The handler accepts neither an arbitrary target nor a file path.

| Request | Guard | Behavior |
| --- | --- | --- |
| `{"task":"revoke"}` | Confirmed LiveKit rotation | Reads up to ten pending DB revocations. Removes each participant with a room-specific admin grant and revocation timestamp. Acknowledges success or a structured provider `not_found`. |
| `{"task":"cleanup"}` | `MOSAIC_CLEANUP_ENABLED` | Claims up to ten expired or abandoned objects, verifies canonical paths, removes them through Storage and requests SQL acknowledgement only after HTTP success. SQL verifies absence. Failed claims become eligible again after five minutes. |
| `task: deliver` and `job` | `MOSAIC_PUSH_ENABLED` and an unexpired job | The service-only claim consumes a job atomically. It checks unread state, recipient eligibility and device bindings. Returns a generic acknowledgement without disclosing device counts. |
| `task: notify` and `notification_id` | `MOSAIC_PUSH_ENABLED` | Resolves eligible private device bindings through `notification_targets` and sends one generic refresh per distinct target via FCM HTTP v1. Returns an accepted count. |

A trusted producer must verify content access and recipient eligibility before
creating notifications. Bind device tokens only after verifying the device
and current session. The worker checks unread, recent events, active sessions,
room or invite eligibility, moderation and notification preferences in SQL.
Each invocation addresses up to five sessions. A generic visible alert carries
no message, room or account information. Clients must fetch content again
under RLS. Automatic wake-up acknowledgements are intentionally opaque.
Only an explicit sender acceptance count establishes FCM acceptance. Device receipt,
presentation, token refresh, invalid-token pruning, APNs and deduplication
across retries still need end-to-end tests and integration.

### Immediate dispatch

The development migration enables a pg_net wake-up on eligible new
notifications. The queue contains an opaque random job ID and a fixed task.
A device token, target account, message or worker credential must never enter
the queue. The worker accepts each job once for 90 seconds. No client can
select the recipient or grant itself delivery. A failed attempt leaves the
inbox available under RLS. Automatic retries and delivery guarantees remain
open. See [sender activation](verification-040.md).

Do not apply the legacy prepare_dispatch.sql on this project. The network
queue is unsuitable for secret-bearing calls. Voice revocations and cleanup
remain disabled pending a private transport and separate approval.

## Activation and verification

1. Verify the development project, migration history and SQL tests. Apply
   only pending migrations. Each entrypoint is under `supabase/functions`
   and has a local `deno.json`. Include referenced `_shared` modules when
   deploying. Retain the per-function gateway settings in
   `supabase/config.toml`. Keep all worker feature flags unset initially.
2. Use Supabase Edge Function Secrets for provider configuration. The
   handlers use Supabase's injected URL and default publishable/secret key
   dictionaries, with legacy fallback. Store no credential in Git.
3. In LiveKit Cloud revoke the exposed pair, create a replacement, update
   `LIVEKIT_API_KEY`, `LIVEKIT_API_SECRET` and `LIVEKIT_URL` and confirm the
   old pair is disabled. Verify the project and audit access history.
   Only after operator verification set `MOSAIC_LIVEKIT_ROTATION_CONFIRMED`
   to `true`. This flag records an operator decision. It cannot demonstrate
   rotation on its own. Disable it during every key replacement. Both
   LiveKit handlers fail before reading provider credentials without it.
4. For push, securely provision a least-privilege sender in the registered
   Firebase development project. If permitted, provision
   `FCM_SERVICE_ACCOUNT_JSON` as an Edge secret. The mobile Firebase config
   files cannot mint server access tokens. Test an enrolled device and the
   quiet-hour and block paths before enabling broader delivery.
5. Keep physical cleanup disabled until deletion is authorized. Exercise
   only approved disposable files on an isolated environment. Check object
   versioning and retention. An absent current object does not prove removal
   of noncurrent versions. After approval set the relevant worker flags
   explicitly to `true`. Trigger revocation on permission changes, notify
   from the trusted event producer and schedule cleanup in bounded batches.
   Monitor only sanitized counts and statuses. Use backoff on upstream errors.
6. Test Google OAuth, provider metadata, image upload and isolation with
   real development identities. Confirm rotation and exercise the LiveKit
   connection and removal path before making voice available. Keep shared
   listening disabled pending rights review.

Local checks use Deno 2.9.10 and the committed lockfile.

```sh
cd supabase/functions
deno task check
```

These tests inject synthetic upstream responses and ephemeral signing keys.
They verify token signatures, claims, request routing, decoding, error
redaction, opt-in gates and worker acknowledgements. Deno grants the test
runner access only to the protobuf runtime's `BUF_BIGINT_DISABLE` variable.
No cloud credentials or live provider calls are required to run tests after
the pinned packages have been cached.

## Development connectivity checks

Run the Python standard library checks from the repository root. For an
offline rehearsal, use the mock suite. It never reads local credentials.

```sh
python3 -B -m unittest discover -s tools -p 'test_check_auth.py'
```

1. Set `SUPABASE_PUBLISHABLE_KEY` using a protected environment binding,
   or use the ignored `config/dev.json` with the project URL and publishable
   key only. The script accepts only the designated Mosaic development host.
2. Run `python3 tools/check_auth.py`. It requires Google enabled and every
   other external provider disabled. This inspects settings only.
3. After a real Google login to the development project, run
   `python3 tools/check_auth.py --media` in a private terminal. Supply the
   short-lived Supabase user access token at the hidden prompt or through
   a protected `MOSAIC_USER_JWT` environment binding. Never use command-line
   arguments, chat, a refresh token, a service key or a provider credential.
4. The optional check consumes one metadata search per provider and stops
   at the first failure. It requires nonempty track and video results. It
   reports only stage, status and any HTTP error code. Redirects are refused.
   The script does not start a login, request voice tokens, access files,
   call workers, play media or establish content rights.

## References

- [Supabase authorization headers](https://supabase.com/docs/guides/functions/auth-headers),
  [dependencies](https://supabase.com/docs/guides/functions/dependencies),
  [secrets](https://supabase.com/docs/guides/functions/secrets) and
  [Storage deletion](https://supabase.com/docs/guides/storage/management/delete-objects).
- [LiveKit server SDK](https://www.npmjs.com/package/livekit-server-sdk/v/2.21.0)
  and [Audius SDK](https://www.npmjs.com/package/@audius/sdk/v/17.0.0).
- [YouTube search](https://developers.google.com/youtube/v3/docs/search/list),
  [IFrame Player](https://developers.google.com/youtube/iframe_api_reference)
  and [FCM HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api).

## Worker scheduling

[Prepare schedules](../supabase/operations/prepare_schedules.sql) is an optional
operator script for the named development project only. It never runs through
migrations. It prepares jobs in a single transaction with every job disabled.
The local tests do not emulate the hosted Cron, Vault or HTTP extensions.

1. Review the [scheduler documentation](https://supabase.com/docs/guides/functions/schedule-functions),
   plan limits and worker permissions. Confirm development project identity,
   existing jobs, extensions and the absence of client access to Vault and the
   HTTP queue. Keep credentials out of Cron command text and logs.
2. After authorization, enable Cron and pg_net if absent. Generate a dedicated
   random worker credential and bind it under the same name in Vault and Edge
   secrets. Avoid query strings or SQL literals. Ensure only trusted operators
   can read request headers, inspect jobs or access database diagnostics.
3. Run the preparation script once and confirm all three jobs are inactive.
   If it stops, review permissions and existing schedules. Never overwrite
   jobs or grant broader client access to make the check pass.
4. Enable departures every minute only after testing the trusted disconnect
   source. For voice, use immediate revocation plus the minute retry job only
   after LiveKit rotation. An asynchronous retry alone is insufficient for
   real-time enforcement. Authorize physical removal separately before
   enabling cleanup every 15 minutes and its Edge flag. Jobs with no pending
   work skip outgoing calls.
5. Verify the first execution on disposable fixtures. Monitor failed deliveries,
   provider limits, retained object versions and job backlog without logging
   payloads. Disable the affected job and its Edge gate on failure.
