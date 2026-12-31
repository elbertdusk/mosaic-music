# Mosaic 0.4.0 · Development validation

Use two separate, approved Google test accounts and disposable rooms. This
test plan covers the private ARM build. Public CI builds intentionally omit
mobile client settings. Never use a production identity for test automation.

## Before signing in

- Review [OAuth client matching](mobile.md#register-the-client-once-per-signing-identity).
  Keep the existing Android registration for the installed signer. Check
  whether each tester is allowed by the current audience. The Android
  Firebase export matches the registered package and Web client but did
  not include an Android OAuth client. An export alone cannot confirm all
  registrations. The iOS export needs a separate Google iOS client setting.
- Use the native account chooser. Test cancellation and successful return.
  An external browser, localhost callback or repeated welcome animation on
  a warm return is a failure.
- If an Android update fails, compare the installed package signer first.
  Avoid uninstalling an existing version that contains local state.

## Enable server push

1. Confirm the Firebase project ID in [Cloud Messaging](https://console.firebase.google.com/project/subtle-sublime-519102-r7/settings/cloudmessaging)
   and the FCM HTTP v1 API. Keep the Spark plan. Check for an existing
   authorized sender before provisioning anything.
2. Use an existing dedicated service account where possible in
   [IAM](https://console.cloud.google.com/iam-admin/serviceaccounts?project=subtle-sublime-519102-r7).
   Limit it to sending messages on this project. A custom role can contain
   `cloudmessaging.messages.create`. If private keys are disallowed, respect
   that policy and use a reviewed keyless deployment before enabling push.
3. A project administrator should put the authorized service account JSON
   in `FCM_SERVICE_ACCOUNT_JSON` under
   [Edge Function Secrets](https://supabase.com/dashboard/project/axtmeyundmvaunyfxkjt/functions/secrets).
   Set `MOSAIC_PUSH_ENABLED` to `true` after verifying the sender. Do not place
   the JSON in a client, chat, logs, command arguments or Git. No separate
   Vault binding is required for automatic push. Do not enable the legacy
   dispatch or cleanup scripts.
4. On each phone open **Profile → Notifications → Push notifications**.
   Grant permission and check system notifications for Mosaic. Android 11
   can allow notifications without displaying a permission prompt. An iPhone
   also requires APNs, a signed profile and the capabilities in the
   [mobile guide](mobile.md#optional-development-push-notifications).
5. With B in the background, send a request from A. Accept it on B. Check
   A's inbox, then test messages, room invitations, session starts, chat
   and mentions on B. Tap a system alert to open the inbox. In the
   foreground verify the badge and inbox refresh. Alerts are generic for
   privacy. The app fetches authorized content after opening.
6. Repeat with DND, per-room mute, expired invitation, a block, opt-out and
   logout. Verify suppression. Never record a token or an account ID.

Use only aggregate status when troubleshooting. A claim shows a worker
attempt. A phone observation is required to establish device delivery.

```sql
select (select count(*) from mosaic_private.push_bindings) as registered_devices,
       count(*) as jobs, count(claimed_at) as claimed,
       count(*) filter (where claimed_at is null and expires_at < now()) as expired
from mosaic_private.push_jobs;
```

## Two-device acceptance

| Area | Exercise | Pass condition |
| --- | --- | --- |
| Artist search | Home → Music → Artists. Try two names, including one with multiple pages of releases. | Profile photo or initials, handle, available counts, verified badge where applicable. Load more until the control disappears. No duplicate tracks or tracks from unrelated profiles. A public listing does not imply licensing or complete discography. |
| Personal listening | Play Blue Hour and Window Seat and test pause, resume, stop and lock screen. | Each bundled Mosaic Studio recording plays only under its own title. It has no third-party artist attribution. |
| Room entry | A creates a room and copies its ID in Settings. B uses Home → Join room → Paste → Preview room. Repeat for an invitation and invalid input. | Capacity and permission checks run before admission. Explore only searches room names. A private room still needs authorization. |
| Listening together | A requests an original and uses Play for room. B taps Join listening. Try pause, resume, seek, Resync, Advance and leaving. | Both clients follow the same revision and target offset. Measure actual drift after a seek, a network interruption and a background return. The 450 ms correction threshold is not a measured synchronization guarantee. |
| Messaging | Test active friends, new conversation, requests, unread and online filters, typing, right swipe to reply, double tap, receipts, expiry and blocking. | Only permitted activity appears. Expiring text never appears in the inbox preview. Disconnect and restore the network. Both devices should converge without reopening the app. |

The optional `python3 tools/check_auth.py --media` probe accepts a temporary
development user token through a hidden prompt on a trusted machine. It
checks provider flags, search metadata, a returned profile image URL and
creator ownership. It never requests audio or displays credentials. This is
an additional diagnostic, not a requirement for ordinary app use.

## Distribution limits

Blue Hour and Window Seat were generated for Mosaic using the Sound tool
and encoded as 160 kbps MP3. Confirm applicable distribution terms before
store release. Third-party public metadata may include gated tracks.
Playback still requires a current reviewed grant and fresh provider access.
LiveKit remains disabled pending verified credential rotation. Do not
activate a paid tier or use production signing for development testing.
