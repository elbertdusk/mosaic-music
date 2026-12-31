# Mosaic development contracts

The 19 SQL migrations are ordered by their hosted versions. Keep applied history
immutable. The original eight files define the foundation, private room storage,
social graph, hybrid permissions, lifecycle, capacity, feature controls and
private account guards. Later files extend the same objects.

Use [check.sql](check.sql) for a read-only check on the development project.
Run [the database harness](../tools/database/test.sh) on a disposable Unix
socket cluster only. See [room transitions](../docs/rooms.md), [Edge services](../docs/services.md)
and [readiness](../docs/readiness.md) for evidence and activation gates.

## Rooms and membership

- Each new room gets room settings and separate Audius and YouTube controls.
  Temporary rooms end when their owner leaves. Permanent rooms preserve
  membership, history and playlists between sessions. Only the owner or an
  admin can start a permanent session. All capacity changes lock the room.
- Individual overrides have priority over role overrides and defaults.
  Permission management and deleting a room remain owner actions. A provider
  can impose a lower limit than the room capacity.
- Signed-in clients use the caller's JWT for the lobby, roster, chat,
  invitation, presentation, playback and voice RPCs. Public RPCs use invoker
  security. Privileged implementations in the private schema use a pinned
  search path and explicit caller checks. Keep the private schema outside
  the Data API.

## Activities

| Area | Implemented in development | Remaining work |
| --- | --- | --- |
| Voice | Open or stage, hands, promotion, microphone intent, speaker limits, push-to-talk, deafen, output switch, individual volume and activity. Voice admission validates the session. Existing grants enter a revocation queue on access changes. | Rotate the old pair, validate immediate removal and retries. Test route changes, supported suppression, priority and background transitions on physical devices. |
| Music | Artist photo and profile search, creator-bound paginated public tracks, two bundled recordings, local saved songs, personal listening, separate per-item room and personal rights checks, approvals, limits, votes, revisioned controls, resync, shared playlist snapshots and background handler with lock-screen actions. | Establish provider and recording rights, test entitlement renewal, audio focus and multi-device drift. Advance, shuffle and repeat use controller actions. |
| YouTube | Metadata search, eligibility check, visible official IFrame, local viewing and follow modes, protected queue controls. | Verify embed and quota behavior on both devices. No extraction, hidden playback or backgrounding. |
| Files | Private upload reservation, 10,000,000-byte ceiling, configurable smaller limits, expiry and download policy. Images, static PDF subset, plain text, MP4, M4A and PCM WAV. Presentation state includes page, zoom and point annotations. | Malware scanning, metadata stripping, additional document formats, renderer hardening and approved Storage deletion tests. Unsupported or download-disabled originals stay inaccessible. |
| Privacy | Friends-only profile and DM defaults, blocks, mutual friendship, request approval, visibility, private birthday, short-lived presence and typing. Minors have additional audience limits. | Independent age assurance, safeguarding review and device-level privacy tests. Presence never determines room exit. |
| Messages | Room and DM text, emoji, replies, reactions, edits, removal, pins, search of loaded history, disappearing messages, themes, room mentions and optional DM receipts. Forwarding copies only the sender's durable text to another accepted friend. | Private attachment and voice-note delivery, GIF and sticker catalogs, full-history search and retention operations. |
| Notifications | Inbox events, read markers, category and room settings, quiet hours, mute, DND, preview, sound and vibration preferences. Push registration is session-bound. An acceptance alert complements incoming requests. One-time, recipient-independent dispatch IDs trigger FCM HTTP v1 alerts with generic visible text. | Configure APNs and the sender, test opt-in, deduplication, device ownership, token replacement and native presentation. |
| Moderation | Room hierarchy, kick, ban, mute, timeout, filters, throttling, report submission, appeal workflow, device list and a time-limited review queue. | Operational escalation, review access governance, abuse monitoring, account recovery and supervised rollout. |

## Safety review

An active Google session, an adult safety record cleared for review and a
non-expired entry in `mosaic_private.reviewers` are all required. No reviewer is
seeded. A trusted database operator must verify staff identity and set an
expiry for the correct existing profile. No mobile role can grant access.
A room admin or owner has no platform review rights through that role.

Profile → Safety review presents up to 30 oldest eligible cases. Reviewers
see submitted statements and original moderation reasons. The RPC excludes
conflicted parties and does not fetch DM bodies or stored files. A report
can be dismissed or escalated for separate investigation. Escalation records
a decision without imposing a sanction. Overturning an appeal revokes the
action without recreating removed membership. Decisions are recorded once
in `mosaic_private.review_log`. No external escalation destination is configured.

## Operational gates

The development [push migration](migrations/20261231014110_friend_acceptance_and_push.sql)
uses pg_net and single-use job IDs. Only an authenticated service role can
claim the private job. Do not install the legacy dispatch script on this
project. The existing [retry and cleanup scripts](operations/prepare_schedules.sql)
require private database queues and remain disabled. LiveKit key rotation
and cleanup authorization are separate requirements. See the
[operational checks](../docs/verification-040.md).
