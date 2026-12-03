# Rhove — Academic Evaluation Edition

**CMPE 131 | Restricted academic access | Source review snapshot**

This independent repository contains the application source from the development main branch as of December 2, 2026 (revision 8d822533d4e6), with an isolated backend configuration and local test credentials. It is intended solely for authorized academic grading, testing, verification and evaluation. See [ACADEMIC_ACCESS.md](ACADEMIC_ACCESS.md) for proposed access terms, subject to developer approval and university requirements. This is not an open-source release.

## Source and testing

| Location | Contents |
| --- | --- |
| [Rhove/](Rhove/) | SwiftUI application, models, backend client, discovery, registration, preferences, safety and hike-session logic |
| [Rhove.xcodeproj/](Rhove.xcodeproj/) | Xcode project and shared scheme |
| [Package.swift](Package.swift), [Tests/](Tests/) | Swift package and four unit test files |
| [RhoveUITests/](RhoveUITests/) | Xcode UI test source |
| [supabase/migrations/](supabase/migrations/) | Eleven SQL migrations, including access policies and data integrity |
| [supabase/tests/database/](supabase/tests/database/) | Ten SQL verification and security test files |
| [scripts/](scripts/) | Local build and database utilities |
| [docs/](docs/) | Selected technical and evaluation documentation |

## Review and run

For source review, browse the folders directly in GitHub. For unit tests on a compatible Swift installation, run:

```sh
swift test
```

For local database testing, install Docker and the Supabase CLI, then from the repository root run:

```sh
supabase start
supabase db reset
supabase test db
```

For iOS, open Rhove.xcodeproj in Xcode and choose the Rhove scheme and an iPhone simulator (iOS 17+). **The original binary logo, photos and video are not yet included in this source-only transfer. Restore these original bundled assets before building the unmodified Xcode project or running media-dependent UI tests.** See [MEDIA_CREDITS.md](MEDIA_CREDITS.md) for attribution. The academic snapshot has not been independently built or tested.

The academic app defaults to local demo mode. For a separately authorized Supabase project, set RHOVE_SUPABASE_URL and RHOVE_SUPABASE_PUBLISHABLE_KEY in the Xcode Run scheme environment. Do not use a secret or service-role key. Local demo authentication is simulated. Database schema coverage does not imply all database features have app screens.

## Scope and status

Included: application source, build definitions, test source, database schema and selected technical documentation. Excluded: private development history, internal founder notes, hosted credentials, hosted account setup scripts, and unrelated development branches. Original binary assets and separately submitted course PDFs are not included in this transfer. The academic access notice remains a draft; no university acceptance is implied.

Copyright © 2026 the respective Rhove copyright owners. All rights reserved, subject to third-party licenses and applicable law.
