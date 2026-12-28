# Mosaic development database

Apply migrations in order. The hosted development project already has these migrations. Run each file in supabase/tests as postgres on an isolated dev project. Each test rolls back all fixtures. The tests exercise database authorization with simulated identities, not actual device sessions.

## Contracts

- Rooms get one room_settings row and two playback_settings rows on creation. Owners can update controls. Membership alone does not grant settings writes. Permanent session starts remain owner/admin only.
- Voice starts open with auto-mute enabled and no fixed speaker limit. room_voice_action supports raise, promote, demote, speak and release. Promotion never turns a microphone on. Use the caller's JWT. A mic grant records intent. LiveKit must revalidate identity, current membership, role overrides, restrictions and the active session before issuing tokens or changing publishing rights. Revoke provider access on moderation or permission changes.
- For Audius and YouTube, use playback_allowed separately per provider. Request approval is on by default. The queue insert trigger assigns pending or queued. Only the trusted backend may approve items and advance playback. Verify active membership when tallying votes. Use eligible Audius tracks and the official visible YouTube player.
- Room files have a 10,000,000-byte metadata ceiling with smaller owner limits. Validate actual bytes and type at the trusted uploader. Keep the bucket private. Expiration hides metadata. Physical cleanup, delivery, viewer controls and presentation updates still need a trusted service.
- Accepted friends can view profiles and send text DMs by default. Birthdays stay in private preferences. Blocking removes a friendship. Activity feeds and presence must honor invisible mode and audience choices. A shared session's roster is separate from social activity.
- Text messages support throttling and optional expiration. Only unexpired messages are visible through RLS. Rich media, reactions, requests, reply and forwarding metadata are reserved for validated writers. Do not expose attachment paths or forward private content through unrestricted service access.
- The backend calls notification_allowed after checking the recipient and content access. Use local quiet hours, categories, preview preferences and per-room mute rules. Delivery still requires FCM and APNs.
- Use a trusted moderator service to authorize actions before inserting moderation_actions. Do not accept a client-supplied moderator identity. A ban removes membership and prevents re-entry. Reports and appeals require review. Private device and age records are server-only. Age verification, safeguarding policies, revocation workflows and the moderator dashboard are still pending.

## Release gates

Test concurrent joins, speaker claims and queues under load. Test background behavior, reconnection, moderation, content rights, file deletion, push delivery and token revocation on real devices. Never ship server secrets in Flutter.
