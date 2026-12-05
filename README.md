# Rhove — CMPE 131 Academic Evaluation Edition

**Restricted academic access | Classroom source and test package | December 5, 2026**

This independent academic repository contains the classroom implementation corresponding to development revision `ae7625eb8fa6bef60dec8c96dcba0b461f98492e` (through PR 15), with evaluation-only configuration. It is not a mirror of the development repository or a commercial release. See [ACADEMIC_ACCESS.md](ACADEMIC_ACCESS.md) for proposed terms, subject to developer approval and university requirements.

## 1. Repository contents

| Path | Evaluation purpose |
|---|---|
| Rhove/ | SwiftUI app, models, discovery, preferences, account management, GPS recording, community, reviews, events, messaging, moderation and backend interfaces |
| Rhove.xcodeproj/ | Xcode project, shared scheme, native iOS targets |
| Package.swift and Tests/ | Portable Swift core and backend tests |
| RhoveUITests/ | Two Xcode UI test flows, including mock-backed community and administration screens |
| supabase/ | 12 SQL migrations, local-only fictional seed data, 10 database test files |
| scripts/db/ | Local database tests, Auth/API integration check and fictional extra catalog |
| web/email-return/ | Local email confirmation page source (no live deployment configuration) |
| docs/ | Requirements-to-database mapping, safety and test instructions |
| Rhove/Media/ and assets | Bundled illustrative scenery and branding; see MEDIA_CREDITS.md |

No production backend configuration, private development history, internal founder documentation, hosted setup scripts, or live user records are included. Classroom source necessary to review and reproduce the submitted product is included, including the database and ranking rules that form part of the course requirements. Do not use these materials as verified outdoor safety guidance.

## 2. Tools and dependencies

- macOS with Xcode and an iOS 17+ iPhone simulator; Swift 5.9+ toolchain for `swift test`.
- Apple frameworks only for the native app; no CocoaPods, external Swift packages or paid Apple account needed for simulator use.
- For database tests: Docker-compatible runtime, Supabase CLI, PostgreSQL, PostGIS and pgTAP (included in local stack); shell, Python 3 and curl for the integration script.

## 3. Build and run

Clone this repository, then from its root:

```sh
open Rhove.xcodeproj
swift test
xcodebuild -project Rhove.xcodeproj -scheme Rhove -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
```

In Xcode choose the **Rhove** scheme and an available iPhone simulator, then press Command-R. The default is local demo mode; use fictional registration details. It supports discovery, planning and GPS recording without a hosted account, but does not exercise real authentication or multi-user database flows. On a physical iPhone select a development team and unique bundle ID if required. Location is requested only when needed; grant permission for GPS tests.

## 4. Isolated full-stack evaluation

Run the following from the academic repository only. Stop any conflicting local stack first. **Reset is destructive to this local test database; never use --linked or --db-url with these instructions.**

```sh
supabase start
supabase db reset
supabase test db
supabase status
```

In Xcode → Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables, set RHOVE_SUPABASE_URL to the local API URL printed by the CLI and RHOVE_SUPABASE_PUBLISHABLE_KEY to its publishable/legacy anon key. Do not use a service-role key. Use a simulator on the same Mac and remove any -RhoveLocalDemo or -RhoveStubBackend launch argument when testing real backend behavior. The local seed accounts are documented in supabase/seed.sql; these are fictional local fixtures, not authorization to access any hosted project. The local app will use the isolated database.

The local stack disables signup email confirmations for repeatable test accounts. For a separate email-confirmation exercise, enable confirmations in the local config, restart the local stack, and run `python3 -m http.server 8080 --bind 127.0.0.1 --directory web/email-return` in another terminal; use the local mail inbox printed by Supabase status. Password reset uses the app's registered rhove:// callback. These academic redirect settings are not intended for a physical iPhone or public deployment.

For additional fictional feed fixtures, run `psql` against the **local** database URL from supabase status with `-f scripts/db/sample_trails.sql`. A physical phone cannot use the Mac's 127.0.0.1 address; use the local demo for GPS tests or separately authorize a reachable test backend.

## 5. Testing and grading evidence

| Type | Reproduce |
|---|---|
| Swift unit and backend contract tests | swift test |
| Xcode UI tests | Product → Test (Command-U), Rhove scheme and iPhone simulator; tests use demo and mock transport, not hosted accounts |
| Database/integration | supabase test db; optionally bash scripts/db/supabase_e2e_check.sh (resets/restarts only a disposable local stack) |
| Manual/device GPS | [docs/TEST_CHECKLIST.md](docs/TEST_CHECKLIST.md) and [docs/EVALUATION_STATUS.md](docs/EVALUATION_STATUS.md) |

Use [docs/DATABASE_REFERENCE.md](docs/DATABASE_REFERENCE.md) for FR001–FR036 database traceability. The separately submitted course documentation and Test Cases PDF contain the full expected results; this repository does not replace them.

## 6. Known limits

The academic snapshot has not yet been independently built or run on an iPhone. Development test evidence is historical, not a substitute for academic-repo test results. Photo uploads, live weather and account pause/cancel are not implemented in the source baseline. Closed-app push notifications are not implemented. Local fixtures and mock UI tests do not demonstrate real multi-user behavior. Physical GPS, recovery and background checks remain subject to device testing. See the evaluation status document for precise evidence and outstanding gates.

Copyright © 2026 the respective Rhove copyright owners. All rights reserved, subject to third-party licenses and applicable law.
