# Mosaic development environment

This branch contains environment setup only. Keep development and production separate.

## Supabase

Apply supabase/migrations in timestamp order to an empty Supabase project once. The hosted development project already has these migrations. Run supabase/check.sql in SQL Editor. Expect three true flags. This verifies grants, RLS enablement, private buckets and publication membership only. Test cross-user access before opening signups. Room membership writes and room-file access are intentionally closed until authorization rules are implemented.

## Authentication

Copy config/example.json to config/dev.json locally. Use only a project URL and publishable key. Configure a Google OAuth web client for the Supabase callback shown in Auth > Providers > Google. Add a development tester and store the secret in the provider dashboard. Validate Google sign-in before turning off email. Run python3 tools/check_auth.py to check the intended Google-only provider flags. This is not an end-to-end login test.

## MVP media providers

| Purpose | Provider | Supabase Edge Function secret |
| --- | --- | --- |
| Music discovery and eligible audio | Audius | AUDIUS_API_KEY |
| Video search and metadata | YouTube Data API v3 | YOUTUBE_API_KEY |

1. Use the Free plan at https://api.audius.co/plans for development. Save the API key in the development project's Edge Function Secrets. Keep the bearer token in a password manager. No delegated user actions are needed for this phase.
2. Keep the existing restricted YouTube key. Use the official visible YouTube player for video. Background audio is reserved for eligible Audius tracks.
3. Before enabling playback, verify track access, attribution, license terms for shared listening and availability in Indonesia. Skip restricted tracks. Confirm credentials with metadata-only requests before integration.

These are configuration targets. This branch contains no media client or playback integration.

## Other services

- Keep Firebase Cloud Messaging in the development Google Cloud project. Register Android and iOS after confirming the application IDs.
- Keep LiveKit API credentials and YouTube Data API search credentials in server-side secret storage. Restrict credentials to the necessary services.
- Keep production signing keys, Apple push credentials, service accounts and environment files outside Git.
