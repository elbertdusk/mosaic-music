# Mosaic development environment

This branch contains environment setup only. Keep development and production separate.

## Supabase

Apply supabase/migrations in timestamp order to an empty Supabase project once. The hosted development project already has these migrations. Run supabase/check.sql in SQL Editor. Expect three true flags. This verifies grants, RLS enablement, private buckets and publication membership only. Test cross-user access before opening signups. Room membership writes and room-file access are intentionally closed until authorization rules are implemented.

## Authentication

Copy config/example.json to config/dev.json locally. Use only a project URL and publishable key. Configure a Google OAuth web client for the Supabase callback shown in Auth > Providers > Google. Add a development tester and store the secret in the provider dashboard. Validate Google sign-in before turning off email. Run python3 tools/check_auth.py to check the intended Google-only provider flags. This is not an end-to-end login test.

## Other services

- Keep Firebase Cloud Messaging in the development Google Cloud project. Register Android and iOS after confirming the application IDs.
- Keep LiveKit API credentials and YouTube Data API search credentials in server-side secret storage. Restrict credentials to the necessary services.
- Review Spotify developer eligibility and playback restrictions before enabling any Spotify API access. External Jam invites require no Mosaic client secret.
- Keep production signing keys, Apple push credentials, service accounts and environment files outside Git.
