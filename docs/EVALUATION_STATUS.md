# Academic evaluation status — 2026-12-05

## Provenance and verification

- Classroom source baseline: development main revision ae7625eb8fa6bef60dec8c96dcba0b461f98492e, merge of PR 15. This repository has separate history.
- Development PR 15 reports 79 Swift core tests and two UI tests passing on its earlier revision 2534b92, 231 database assertions and 82 local app-server checks. These are contributor-reported historical results, not a fresh academic build or evidence for every requirement.
- Original bundled assets were restored with matching Git blob hashes.
- Academic-only changes: environment-injected backend settings, no production default; mock transport uses a non-routable example.invalid host; email return points to an isolated local web page; local Supabase project identifier and redirect allowlist are separate; local-only network exception for iOS.
- No new test results are asserted until the academic repository's checks execute.

## Manual GPS evidence (reported by developer on Dec 1–2)

| Check | Reported observation |
|---|---|
| Walk distance | Increased with movement; 34 accepted points, 188 m |
| Horizontal accuracy | Approximately ±2 to ±8 m, typically ±5 m |
| Pause | Distance held fixed |
| Resume | Distance increased again |
| Finish | Distance remained fixed when moving |

This earlier physical GPS test is not a measurement of the final academic revision, and not a validated route-distance benchmark. No raw GPS track or private location history is included. Repeat TC-F5 on a physical iPhone for the final revision, including permission denial, signal loss, discard, background recording and interrupted-session recovery. Record actual pass/fail in TEST_CHECKLIST.md.

## Scope and remaining gates

The submitted classroom implementation is inspectable, including FR001–FR036 database rules; this does not certify 100% functional acceptance. Independently run the build, core tests, Xcode UI tests, local migrations and database tests; then run multi-account and GPS checks. Photo upload, live weather and account pause/cancel are not implemented. Closed-app message push is not implemented; local stub data is not evidence of real server integration. The professor's rubric governs whether any further code or evidence is required.

The repository is private. Commercial roadmap, internal developer material, private development history, hosted configuration, live records and real credentials are not part of the submission. Course-relevant source is intentionally retained. Access terms are proposed, not a guarantee of confidentiality.
