# Rhove database reference

What the Supabase database provides for each functional requirement (FR) and test case (TC), and how the iOS app should use it. Setup and verification are in [supabase/README.md](../supabase/README.md); the original design is in [DATABASE_DESIGN.md](DATABASE_DESIGN.md).

**Conventions.** Every table has row level security. Signed-out (`anon`) clients can only call `username_available`. Signed-in clients see their own private rows, published catalog rows, and public profile fields of other hikers. Distances are meters, times are `timestamptz`, difficulty is `easy` / `moderate` / `hard`. Client-generated UUIDs are accepted as ids so offline retries are safe. Admin actions go through `admin_*` functions, which check `app_admins` and write the audit log.

## Requirements coverage

| FR | Requirement | Database objects |
|---|---|---|
| FR001 | Registration | Supabase Auth sign-up with metadata `{username, display_name}`; trigger `handle_new_auth_user` creates `profiles` (and `user_preferences`). Duplicate email: Auth. Duplicate or invalid username: sign-up fails (code `23505` / `23514`). `username_available(text)` for a pre-check. |
| FR002 | Login | Supabase Auth (bcrypt, sessions). Invalid credentials return `invalid_credentials`. |
| FR003 | Hiking preferences | `user_preferences`: difficulty, `min_distance_m` / `max_distance_m`, area or `home_latitude`/`home_longitude` + `search_radius_m`, `dog_friendly`, `accessible`, motivations, top priorities |
| FR004 | Pet profile | `user_preferences.hikes_with_pets`; `pets` (name, type) |
| FR005 | Trail search | `search_trails(p_query, ...)`: name, city or park; trimmed, case-insensitive, wildcard-safe, max 100 characters |
| FR006 | Trail filters | `search_trails` parameters: difficulty, max distance, max ascent, dogs, accessible, min rating, near point + radius |
| FR007 | Trail details | `trails` (+ `pet_rules`, `parking`, `best_time_to_visit`, `congestion_level`, `average_rating`, `review_count`, `trailhead`), `trail_routes`, `trail_review_feed`, `upcoming_events(p_trail_id)` |
| FR008 | Record activity | `user_interactions`: `view` (app inserts), `like`/`pass`/`undo` (from `trail_swipes`), `save`/`unsave` (from `interested_trails`), `rate` (from `trail_reviews`), `complete` (from `hike_sessions`) |
| FR009 | Match rating | `recommended_trails(p_limit)` → `match_score` 0-100 + `reasons` from difficulty, distance, location, pets, rating, adjusted by likes/dismissals |
| FR010 | Recommendation feed | `recommended_trails`; swipes in `trail_swipes` (like / dismiss; delete = undo); pin = `interested_trails`; hiker media in `trail_user_media` (+ private `trail-media` storage bucket); testimonials = reviews |
| FR011 | Save trail | `interested_trails (user_id, trail_id, added_at)` |
| FR012 | Rate trail | `trail_reviews.rating` 1-5; `trails.average_rating` / `review_count` recalculated by trigger |
| FR013 | Write review | `trail_reviews.body` (≤ 500 characters, plain text), `created_at`, `edited_at` |
| FR014-016 | Track hike, GPS, completion | `hike_sessions`, `gps_points` (existing; window and completion rules from earlier migrations) |
| FR017 | Buddy preferences | `buddy_preferences` (opt-in `discoverable`, difficulty, distance, pace, pets, availability, location + radius) |
| FR018 | Match score | `buddy_recommendations(p_limit)`: location 25 + difficulty 25 + pace 20 + pets 15 + shared trails 15; returns `match_score`, `shared_interests` (e.g. "Moderate trails", "10 mile radius"), distance band only |
| FR019 | Profile cards | `buddy_recommendations` columns + `public_profiles.avatar_path` |
| FR020 | Mutual match | `buddy_requests (sender_id, receiver_id, status)`; one active request per pair; mutual requests auto-accept; `my_buddies` view |
| FR021 | Conversations | `conversations`, created automatically when a request is accepted |
| FR022 | Messages | `messages` (id, conversation_id, sender_id, body, created_at, read_at, client_message_id); Realtime publication where installed |
| FR023 | Create event | `hiking_events` (name, trail, starts_at, difficulty, max_participants 2-50, description, requirements) |
| FR024 | Join event | `event_participants`; trigger checks open/future/capacity with a row lock; primary key prevents double registration |
| FR025 | Manage event | Organizer updates/cancels `hiking_events`, deletes participants, posts `event_announcements` |
| FR026 | View events | `upcoming_events(near point / trail)`, `event_summaries` (joined, created) |
| FR027 | Trail submission | `trail_submissions` (status pending → approved / rejected / changes_requested / withdrawn); duplicate check |
| FR028, FR030 | Reports and reasons | `content_reports` on user / review / message / event / trail; reasons spam, harassment, false_information, inappropriate_content, safety_concern, other |
| FR031 | Admin views | `admin_dashboard_counts()`, `admin_list_users()`; admins can read all reports, submissions, reviews, events, profiles, audit log, and reported messages only |
| FR032 | Manage trails | `admin_review_trail_submission(id, 'approve' / 'reject' / 'request_changes', note)`, `admin_remove_content('trail', id)`, `admin_restore_content` |
| FR033 | Moderate users | `admin_moderate_user(user, 'warn' / 'suspend' / 'ban' / 'restore', reason, days)`; `user_sanctions`; `my_account_status()`, `acknowledge_warning()` |
| FR034 | Moderate content | `admin_remove_content('review' / 'message' / 'event' / 'trail' / 'media', id)`; `admin_resolve_report(report, action)` |
| FR035 | Security | Supabase Auth bcrypt hashes and expiring tokens; RLS everywhere; no anon table access |
| FR036 | Logging | `audit_log`: account creation, login failures and lockouts (Auth hook), reports, admin actions, trail approvals/rejections, suspensions |

## Test case coverage

Database tests live in `supabase/tests/database/`. "App" means the behavior is in the iOS app (message wording, UI state), with the database providing the rule or error underneath.

| Test cases | Covered by | Notes |
|---|---|---|
| TC-F1-01..12 | `003_accounts_test.sql`, e2e check | F1-03/04/05 field validation messages are app; Auth enforces 8+ characters. F1-06/07/09 are Auth. F1-12 double tap: one Auth account per email. |
| TC-F2-01..09 | `004_catalog_search_feed_test.sql` | F2-04 traffic to arrival comes from maps in the app. F2-06 empty search: app shows the prompt. |
| TC-F3-01..08 | `004_catalog_search_feed_test.sql` | F3-06 offline message and F3-08 snap-back are app; replays are idempotent. |
| TC-F4-01..08 | `005_reviews_test.sql` | F4-07 render as plain text in the app. |
| TC-F5-01..07 | `001`, `002`, `session_point_window.sql`, Swift `HikeSessionTests` | Location permission, background tracking and restart recovery are in the app's `HikeRecorder`. |
| TC-F6-01..06 | `006_buddies_messaging_test.sql` | |
| TC-F7-01..07 | `006_buddies_messaging_test.sql` | F7-02 notification and F7-06 "Not sent, tap to retry" are app. |
| TC-F8-01..07 | `007_events_test.sql` | |
| TC-F9-01..05 | `008_submissions_reports_moderation_test.sql` | F9-05 offline error is app. |
| TC-F10-01..06 | `008_submissions_reports_moderation_test.sql` | F10-05: the app hides "Report User" on your own profile; the database also refuses it. |
| TC-F11-01..08 | `008_submissions_reports_moderation_test.sql` | Admin Dashboard: Profile → Settings in the app. |
| TC-F12-01..07 | `003`, `009_security_test.sql`, e2e check | F12-02 idle timeout, F12-05 server down and F12-06 slow network are app. F12-04: queries are parameterized by the Supabase client. |

## Errors the app should translate

| Situation | Database response | Suggested message |
|---|---|---|
| Username taken at sign-up | `23505` (`profiles_username_ci`) | "This username is already taken." |
| Username format (sign-up) | `23514` (`profiles_username_check`) | "Username must be 3 to 20 characters." |
| Required text blank (event name, trail name, message) | `23514` | "This field is required." / "Event name is required." |
| Review without stars | `23502` (rating) | "Please select a rating." |
| Second review, second report, second registration | `23505` | "Only one review per trail." / "You already reported this user." / "You're already registered." |
| Past event date | `23514` "Event date must be in the future." | Show the message |
| Full event | `23514` "This event is full." | Show the message, disable Join |
| Duplicate trail submission | `23505` "This trail already exists." (detail `existing_trail_id=...`) | Show the message and link to the trail |
| Out-of-range numbers | `23514` | "Max attendees must be 2 to 50." / "Distance must be between 0.1 and 50 miles." |
| Not allowed (RLS / admin) | `42501` | "Access denied." |
| Report already handled | `23514` "This report was already resolved." | Show the message |
| Locked account (Auth hook) | Auth error "Too many attempts. Try again in 15 minutes." | Show the message |
