# Room transitions and shared queue

## Admission

Send the authenticated Supabase user's JWT. SQL derives the actor from
`auth.uid()`. Start, enter, join, reconnect and leave return the session UUID.

| RPC | Behavior |
| --- | --- |
| `start_room_session(p_room)` | Owner only for temporary rooms. Owner or admin for permanent rooms. |
| `enter_room(p_room)` | Admit a new guest to the current session of a public room, an unlisted room by ID, or a private room with a valid invitation. Preserve existing membership and role. |
| `join_room_session(p_room,p_session)` | Require current membership or ownership and the specified live session. Duplicate joins consume one slot. |
| `reconnect_room_session(p_room,p_session)` | Require an existing participant and rotate the connection ID. Clear mic intent. Never create a membership or start a session. |
| `leave_room_session(p_room,p_session)` | Explicit exit. A temporary owner's departure closes the room and cascades its transient records. Permanent membership survives. The final departure ends the session. |
| `set_room_capacity(p_room,p_capacity)` | Owner only. A positive limit must cover the current occupancy. |

All admissions serialize on the room row and respect bans, timeouts and
owner/actor blocks. A failed admission rolls back new guest membership as part
of the same transaction. Persistent guest membership grants access to room
history according to the room's existing read policies. Only the UUID is needed
for unlisted discovery. Use private visibility when membership must be controlled.
Check provider seat and concurrency limits separately before enabling an activity.
Privileged membership removal releases the participant slot. Removing the final
participant also closes a permanent session, including after a profile cascade.
Lock the room first when removing a member directly. Retry the transaction on
SQLSTATE `55P03` if a transition owns the lock.

## Loss of transport

1. The trusted room transport records the participant's current `connection_id`
   after a successful join or reconnect. It identifies a generation and grants
   no authority.
2. Confirm loss of **all** room transports for this generation. App backgrounding,
   a muted microphone, losing voice alone, or a single missed heartbeat is
   insufficient. With the service role call
   `disconnect_room(p_session,p_actor,p_connection)` once. A stale or duplicate
   event returns false. The first valid event clears mic intent and reserves
   the slot for 90 seconds.
3. Reconnect with the caller's JWT before the deadline. Refresh the transport
   generation and reauthorize voice separately. A prior disconnect event
   cannot invalidate the replacement connection.
4. Run `expire_room_disconnects()` using the service role or the database
   scheduler. Each run processes up to 100 overdue records and skips locked
   rooms. Capacity is released when cleanup runs. Until then, overdue
   reconnects fail. Retry entry after a fresh lookup.

The 90-second grace period is a development default. The trusted transport
event source, provider-side disconnects, mobile background behavior and
multi-device arbitration require integration testing before enabling callbacks.
Never schedule a job that guesses disconnects from client inactivity.

## Queue and synchronization

Active users insert only `session_id`, `provider`, `media_id` and `requester_id`
into `media_queue`. The requester must equal the caller. New media IDs accept
1–200 letters, digits, hyphens or underscores. Validate old IDs separately before
enforcing the new constraint retroactively. The server checks
membership, restrictions, `request_song`, per-provider limits and approval rules.
The client cannot write state, position, timing fields or revision.

The [playback coordinator](../supabase/functions/mosaic-playback/handler.ts)
uses `queue_context` with the caller JWT. The server checks membership and
revision, validates eligible provider metadata for playback commands, then
uses service-only `apply_playback`. Its private implementation reuses the
transactional queue command and stores the provider label. The underlying
command contract is

```sql
select * from public.queue_command(
  p_actor, p_session, p_item, p_revision, p_command, p_offset_ms
);
```

The database checks connected membership, moderation, current playback
controls and optimistic revision. Each successful command increments the
item's revision. On `stale_revision`, refresh the item before issuing a new
intent. Commands are scoped to one session and provider. At most one item per
provider can occupy the playing state, including while paused.

| Command | Required prior state | Effect |
| --- | --- | --- |
| approve, reject | pending | Queue or reject the request |
| play | queued | Start at offset zero |
| pause, resume | playing | Freeze the offset or restart the clock |
| seek | playing | Set a non-negative position in milliseconds, preserving pause |
| finish, skip | playing | End this item |
| vote_skip | playing | Require vote skip enabled and the configured percentage of connected, eligible participants |

Use `p_offset_ms` only for seek. The coordinator checks actual media duration.
Subscribe to Realtime changes on `media_queue` scoped to the session. Fetch the
current rows after subscribing and on reconnect. Sort by `position`, discard
older revisions and refresh on gaps. A playing row with a null `playing_since`
is paused at `offset_ms`. Otherwise add elapsed milliseconds since the server
anchor, correcting for client clock skew. Realtime DELETE events can expose
primary keys. Keep the UUID opaque and clear local playback on session exit.

No command authorizes copying media. Shared Audius playback requires a
reviewed recording and an unexpired grant. See [eligibility](services.md).
The Flutter gateway estimates server time with half the request round trip
and a monotonic clock. The music handler and visible YouTube player follow
the resulting offsets. Personal YouTube viewing can opt out of following.
The controller's **Advance** action applies shuffle and repeat. Automatic
handoff on natural track completion, sustained drift, regional availability
and audio focus still require device verification and further work.

## Local verification

For a full local run, use PostgreSQL 17.12 binaries and Python 3 with
`psycopg[binary]==3.3.11`. Run as a non-root user. The harness initializes a
new Unix-socket-only cluster, applies each migration once on that cluster,
runs structural checks, rollback tests and lock races, and cleans up only its
own temporary directory. It ignores inherited PostgreSQL connection settings.
The bootstrap uses minimal Auth and Storage tables. It cannot verify hosted
Auth, API routing, bucket delivery or Realtime delivery.

```sh
PGBIN=/path/to/postgresql-17.12/bin tools/database/test.sh
(cd supabase/functions && deno task check)
```

The backend workflow uses a lockfile for the Linux x64 CI binaries, including
Deno 2.9.10 and a third-party PostgreSQL 17.12 distribution. It runs only on
relevant setup branch pushes, pull requests or manual dispatch. No hosted project credentials are
required.

Run individual rollback SQL tests as postgres against an isolated test database.
The concurrency test additionally requires Python 3, psycopg 3 and an
isolated local Unix socket with a database named `mosaic_test`. It commits
its generated fixtures for cross-connection visibility, verifies blocking
with `pg_blocking_pids`, then removes only its own fixture users.

```sh
PGHOST=/path/to/local/socket PGUSER=postgres PGDATABASE=mosaic_test \
  python3 supabase/tests/room_concurrency.py
```

The races cover the final room slot, final provider queue slot and final
speaker slot. They do not measure sustained load or end-to-end playback drift.

References: [Supabase database access](https://supabase.com/docs/guides/api/securing-your-api),
[Postgres Changes](https://supabase.com/docs/guides/realtime/postgres-changes)
and [PostgreSQL row locks](https://www.postgresql.org/docs/current/explicit-locking.html).
