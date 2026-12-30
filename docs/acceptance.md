# Two-device acceptance plan

This is a test plan. Record each observation on the actual devices before
changing the [readiness checklist](readiness.md). Use approved development
accounts, non-sensitive test data, authorized recordings and a disposable
room. Do not remove existing data or run a database reset.

## Preparation

1. Record the Git revision, platform, OS, device model, app build number,
   network and time zone. Keep authorization headers, personal information,
   device tokens, signed URLs, OAuth callbacks and file contents out of logs.
2. Follow [mobile setup](mobile.md) and [service activation](services.md).
   Prepare A as owner and B as participant. Use a third independent account C
   for isolation, conflict or simultaneous admission checks when available.
3. Verify that every provider is on an approved plan. Stop on unexpected
   billing prompts, unreviewed media, a real customer account or a worker
   requesting credentials in the client.

## Test cases

| Test | Steps | Expected observation |
| --- | --- | --- |
| Cold start | Open with and without Reduce Motion, then resume from background | White particles form the single monogram. Reduced motion shows a static sky on Welcome. No replay on resume. Record frame timings in profile mode. |
| Account picker | Tap Continue with Google twice, cancel once, pick an account on retry. Interrupt the picker with process recreation on a test device. | One system picker, no external browser launch by Mosaic, no localhost. An interruption allows manual retry. No replay on resume or session before verification. |
| Glass layout | Drag the lens in both orientations, try large text, slide through all four tabs, tap the separate plus, type a room name, dismiss the sheet and reopen it. Test Appearance and Reduce Motion. | The lens stays in the artwork, buttons remain reachable, drafts persist across tab switches and reduced motion suppresses animation. |
| Public audience | Verify client types, signer, audience and Supabase signup policy. Try a new authorized Google account outside the configured test list and a returning one. | Both use their own native account with no configuration fields. The new user starts onboarding and the returning user reaches their own profile. |
| Saved music | Find a song from Home, save it, restart, then switch accounts. Return to the original account. | Only the original account sees the saved label. No stream, credentials or playback grant are stored in the library. |
| Playback admission | Use separate approved personal-only and shared-only fixtures. Try each operation, withdraw a test grant and let the player recheck. | Individual and shared grants stay independent. Denied songs never enter the queue through the app. A stale save cannot start playback. |
| Message filters | Read a conversation, try Unread and Online, then switch the other account to invisible. | Unread reflects server counts. Hidden presence stays absent after refresh. |
| Native Google sign-in | Cancel once, sign in, relaunch during onboarding and complete the remaining steps | Resume on the same device, handle uniqueness is enforced, birthday remains private and returning users reach Home. |
| Privacy | Search the exact handle, send and accept a request, toggle invisible mode, then block | Profile presence respects settings. Blocked contacts leave the list. An already open thread cannot send, edit or react. |
| Roles | A creates a private permanent room and invites B. Grant role-level playback and deny it to B individually | B cannot control playback or edit permissions. C cannot join or read files. Remove the override and verify role fallback. |
| Capacity | Set a limit of two including A, then let B and C join simultaneously | Exactly one succeeds. Lowering below occupancy fails. Increasing capacity permits the other eligible entrant. |
| Lifecycle | Background A, reconnect, then have everyone leave a permanent room | Backgrounding alone leaves the room intact. The session ends on final departure. History and membership remain. |
| Temporary exit | Use a new, empty temporary test room. Verify the owner confirmation without confirming deletion on existing data | No ownership transfer. Test actual closure only on approved disposable fixtures. |
| Chat | Reply, react, edit, pin, time out a message, use search and mentions | Other devices reflect authorized changes. Expired messages disappear. Replies do not expose removed content. |
| Queue | A and B request the same eligible item. Approve one, issue simultaneous seek commands and refresh | One revision wins, the other client refreshes, and the participant can vote only once. Record clock drift. |
| Music | With approved rights, follow a track, lock the phone, pause locally and resync | Lock-screen controls work. Audio ceases on grant expiry or loss of authorization. |
| YouTube | Follow in the foreground, watch independently, switch tabs and lock the phone | Official player controls stay visible. Playback stops when hidden. No extracted audio. |
| Voice | Only after verified rotation, join as listener, raise hand, approve, press to talk, mute and revoke | No unsolicited microphone access. Removal reaches the connected transport. Rejoining requires fresh authorization. |
| Files | Share a harmless supported document below 10 MB, test oversize denial, page, zoom and annotation, then revoke access | Only eligible members receive the protected content. Disabled downloads and expiry deny new original-byte access. |
| Notifications | Opt in, send a test message, enable quiet hours, mute one room, then opt out | Eligible devices refresh once. No private text appears in the push payload. Check foreground, background and terminated app delivery separately. |
| Review | Submit a synthetic case. With an approved independent reviewer, process an appeal once | Conflicted reviewers cannot see the case. The decision is recorded once and an overturned action is revoked. |
| Logout | Sign out other devices and finally sign out locally | Re-authorize protected actions, release active media and ensure the next user cannot see the previous account's inbox. |

Record pass, fail or blocked for each case with a sanitized observation,
date and reviewer. Report service timeouts separately from local validation
failures. A successful SDK build does not prove a device test passed.
