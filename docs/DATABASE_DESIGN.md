# Functional release database design

Checkpoint 02 / step 4 — 2026-11-29. Proposed technical design, not a provisioned or tested database. See [Founder's Journal](FOUNDERS_JOURNAL.md) for scope.

## Architecture and authority

Use Supabase Auth + PostgreSQL with PostGIS for the shared backend, subject to classroom permission and project provisioning. Keep the current SwiftUI demo operational until cloud-backed repositories are implemented. Do not silently mix local demo profiles with real accounts. Use a separate explicitly labeled offline demo mode, never an authentication bypass.

- Supabase Auth owns email/password identity, recovery, and session issuance. The app stores session credentials using secure Keychain-backed storage, not JSON snapshots. Never persist plaintext passwords or embed a service-role key.
- Profile ID equals the authenticated user's UUID (`auth.users.id`). Username uniqueness is enforced server-side, case-insensitively, and follows class validation (3–20 ASCII letters/numbers/underscores). Reserved fixture email behavior remains local-demo-only; create actual fictional test users via the Auth admin path rather than spoofing identities in a production signup flow.
- PostgreSQL owns shared catalog data, saved plans and preferences. The phone owns in-progress GPS capture and an account-scoped durable offline queue. On synchronization, use stable client-generated session IDs and point sequence numbers to retry idempotently. Persist before upload and acknowledge only confirmed writes; pause synchronization on logout and isolate caches by account.
- Keep raw GPS paths private by default. An explicit hazard report is a separate user action with its own point and content; never expose an entire track with a report.
- Store UTC timestamps as timestamptz; store IANA trail time zones for local-day rules and park hours. Use SI units in storage (meters, seconds) and convert for display. WGS84/SRID 4326; GeoJSON coordinate order is longitude, latitude.
- Create PostGIS in a non-public extensions schema on a fresh database. Do not relocate an already installed extension without checking environment support. Prefer spatial indexes and geography for meter-distance queries; use validated LineString route geometry, not an estimated straight line. Unknown values remain null.

## Initial relational schema (migration 001)

| Table | Primary key and relationships | Principal fields/constraints |
|---|---|---|
| profiles | id UUID FK auth.users ON DELETE CASCADE | username case-insensitive unique, name, created_at; no email/password in public profile data |
| user_preferences | user_id UUID PK/FK profiles | experience, difficulty, max_distance_m, dog/accessibility preferences, motivation/ranked priorities, completion; align with HikingPreferences |
| parks | id text | name, area, timezone, source URL, verified_at, closure/hours details when known |
| trails | id text PK, park_id FK parks | name, city, difficulty, distance_m, ascent_m, pet/accessibility flags, summary, parking, tags, trailhead geography(Point,4326), source/license, verification status, verified_at; rating optional |
| trail_routes | id UUID PK, trail_id FK trails | geometry(LineString,4326), route revision, source/license, verified_at, total length; unique trail/revision |
| trail_media | id text PK, trail_id FK trails | photo/video kind, object path or approved URL, caption, credit/license; catalog only |
| user_interactions | id UUID PK, user_id FK profiles, trail_id FK trails, post_id FK trail_media | action, playback fraction [0,1] when applicable, occurred_at; event ID for retries |
| interested_trails | (user_id, trail_id) PK | added_at |
| planned_hikes | (user_id, trail_id) PK | scheduled_at nullable, position, preparation details, updated_at; ordering is explicit and independent of dates |
| hike_sessions | id UUID PK, user_id FK profiles, trail_id FK trails, route_id nullable FK trail_routes | started_at, ended_at, status, elapsed_seconds, moving_seconds if available, distance_m, ascent_m, last update; owner immutable; route must belong to selected trail |
| gps_points | (session_id, sequence) PK, session_id FK hike_sessions | observed_at, geography(Point,4326), horizontal/vertical accuracy, altitude nullable, segment number; session ownership enforced through parent or composite FK |
| hazard_reports | id UUID PK, reporter_id FK profiles, trail_id FK trails | category, separately chosen hazard point, observation time, description, expiry; moderation/official status server-controlled; private reporter identity not exposed in shared view |

Catalog IDs may retain existing fixture identifiers during explicit local demo use. Never mark approximate demo trailheads or illustrative media as verified. Cloud seed records must be clearly synthetic unless sourced and checked. Import authoritative catalog separately from schema migrations. Do not import local user identities or saved tracks automatically.

Follow-up migrations (not blocking initial authentication/GPS): trail_conditions and confirmations, trail_reviews, notifications, weather_cache, park date-specific hours/closures, private moderation records and storage bucket policies. A public read model for hazard reports should omit reporter UUID and unnecessary personal metadata. Use a server-owned projection or carefully restricted invoker/RPC with explicit columns; never expose raw reporter rows to other users. Public condition reads and private owner report writes should have independent tests.

## Security policy matrix

Enable RLS on every exposed table with explicit grants and default-deny. Use `auth.uid()` ownership checks for SELECT/DELETE (USING) and INSERT/UPDATE (WITH CHECK), both sides for UPDATE. Separate read-only catalog from write access. Avoid SECURITY DEFINER functions unless strictly required; pin search_path, use qualified names, and revoke default execute privileges.

| Entity | Anonymous client | Authenticated owner | Other authenticated user | Trusted import/admin |
|---|---|---|---|---|
| Catalog parks/trails/routes/media | No access initially | Read published records | Read published records | Import/manage |
| Profiles/preferences/interactions | None | Own rows only | None | Restricted maintenance |
| Interested/planned | None | Own rows only | None | Restricted maintenance |
| Sessions/points | None | Own rows only; parent session must belong to user | None | Restricted maintenance |
| Hazard raw reports | None | Own report, limited submission/edit rights | None | Moderate/publish |
| Hazard public projection | None | Read permitted published fields | Read permitted published fields | Manage |
| Auth credentials | Managed by Auth | Auth API only | None | Auth administration |

Do not grant clients update rights over moderation status, verification fields, owner identifiers, or catalog content. Define user deletion/retention before class data collection; use cascading deletion where appropriate and an explicit report cleanup policy. Apply Storage RLS before enabling any client uploads. Reject unauthorized writes even if a caller bypasses SwiftUI.

## App integration boundaries

Introduce repository protocols incrementally: Auth, Profile/Preferences, TrailCatalog, SavedHikes/Plans, Interactions, HikeSession, HazardReport, Weather. Keep pure feed/safety logic in Rhove/Core and native adapters outside portable SwiftPM target. Existing AppStore stays the UI-facing state coordinator while repositories replace direct DemoData and JSON access. Require explicit loading/error/empty/stale states and keep prior valid catalog data available offline. Implement conflict handling for concurrent plan reordering (transactional update) and idempotent GPS uploads before cross-device claims.

## Verification and migration workflow

1. Install supported Supabase CLI and Docker locally. Initialize repository configuration with `supabase init`; start local services with `supabase start`.
2. Create timestamped SQL migrations under `supabase/migrations/`, plus synthetic `supabase/seed.sql` and pgTAP tests under `supabase/tests/database/`. Enable extension and table constraints in migrations; do not rely on untracked dashboard edits.
3. Run `supabase db reset --local` only against disposable local development data, then `supabase test db`. Verify all expected tables/indexes/FKs, duplicate username rejection, valid coordinate bounds and session ownership. Test anonymous access, owner A, owner B, spoofed IDs, cross-user reads/writes/deletes, parent-session point injection, catalog writes and restricted report fields. Verify migrations on a clean reset twice.
4. Once the instructor permits managed backend use and the owner creates a class project, link the CLI to that dedicated project, review `supabase db push --dry-run`, then apply migrations intentionally. Never run a remote reset. Do not commit project secrets; provide a configuration example with placeholders. Use publishable client credentials only and restrict project access.
5. Create fictional test users through authorized Auth APIs. Test signup, email verification settings, login, logout, expiry, token refresh, recovery, uniqueness, cross-device plans and row-level isolation before replacing local registration.
6. Verify native baseline on each checkpoint with the iOS Actions workflow, which runs Swift core tests, simulator build and UI smoke tests. On Mac:
   ```sh
   git fetch origin
   git switch feature/functional-release
   git pull --ff-only
   swift test
   xcodebuild -project Rhove.xcodeproj -scheme Rhove -configuration Debug \
     -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
     -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
   ```
   Then run Xcode Test on an available iPhone simulator and verify device-only tracking with a signed physical iPhone build. No database or Xcode verification has been executed in this checkpoint.

## References

- [Supabase local migrations](https://supabase.com/docs/guides/local-development/database-migrations)
- [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security)
- [Supabase PostGIS](https://supabase.com/docs/guides/database/extensions/postgis)
- [Supabase Auth architecture](https://supabase.com/docs/guides/auth/architecture)

## Gate to step 5

Start version-controlled schema and RLS implementation locally even before hosted provisioning. No claim of operational cloud backend until migrations, tests, and an authenticated connection to a dedicated class project succeed. This document is the design contract, not an executed migration.
