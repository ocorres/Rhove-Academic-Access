# 90-case test checklist

Steps and test data are in the Test Cases document. Write **Pass** or **Fail** in Result after testing on a phone.

**Checked by** describes historical development-repository coverage, not results from this academic snapshot:
- **Core**: Swift tests of the rule or the request the app sends
- **DB**: database tests
- **Local**: the app's server code run against a local Supabase
- **Screen**: a screen test on a simulated iPhone with pretend data
- **—**: nothing yet; built, but only a phone test can confirm it

Automatic checks don't replace the phone test: none of them use a real iPhone and the isolated academic database together. Leave Result blank until actually tested.

## Before testing
1. Apply all 12 migrations on the isolated local database; the final migration contains the ban-login fix.
2. TC-F3-03, TC-F3-05 and TC-F3-07 need extra fictional trails. Run `scripts/db/sample_trails.sql` on the isolated local test database only.
3. Turn off **Confirm email** for made-up addresses (TC-F1-01, 11, 12).
4. new_hiker must turn on **Let other hikers find me** in Buddies → Preferences before anyone can send a request (TC-F6-06).

## Differences from the Test Cases document
- **Admin site:** it is the Admin Dashboard inside the app, at Profile → Settings.
- **Admin username:** `rove_moderator`, because `rove_admin` is reserved.
- **Reports:** Warn User also resolves the report, so there is no second Resolve tap.
- **Saved Trails** is also the Interested list in My Trails.
- **Start Hike** first shows a safety check; tap **Start Recording** there.
- **One review per trail:** for TC-F4-06 and TC-F4-07, edit or delete the earlier review, or use another account.
- **New Message** and **Create Event** are buttons at the top right of their screens.

## Can't fully pass yet
- **TC-F12-03:** the 15-minute lockout needs Supabase's paid plan. It works locally.
- **TC-F7-02:** alerts appear while Rhove is open. Alerts while it is closed need Apple's paid developer program.
- **TC-F1-01, 11, 12:** the development hosted service limited sign-up email recipients. The local stack has confirmations disabled by default; separately test mail confirmation using the local mail inbox with confirmations enabled.

| Test | Feature | Checked by | Result |
|---|---|---|---|
| TC-F1-01 | Sign up | Core, DB, Local | |
| TC-F1-02 | Email already used | Core | |
| TC-F1-03 | Weak password | Core | |
| TC-F1-04 | Bad email | Core | |
| TC-F1-05 | Blank fields | Core | |
| TC-F1-06 | Log in | Core, Local | |
| TC-F1-07 | Wrong password | Core | |
| TC-F1-08 | Edit preferences, add pet | Core, DB, Local | |
| TC-F1-09 | Log out | — | |
| TC-F1-10 | Long username | Core, DB | |
| TC-F1-11 | Emoji in name | DB, Local | |
| TC-F1-12 | Double-tap Create | — | |
| TC-F2-01 | Exact name | Core, DB | |
| TC-F2-02 | City | Core, DB | |
| TC-F2-03 | Difficulty and pets | Core, DB | |
| TC-F2-04 | Trail details | DB, Local | |
| TC-F2-05 | No matches | Core, DB | |
| TC-F2-06 | Blank search | — | |
| TC-F2-07 | Mixed case, spaces | Core, DB | |
| TC-F2-08 | 300 letters | Core, DB | |
| TC-F2-09 | Special characters | DB | |
| TC-F3-01 | Swipe right | DB, Local | |
| TC-F3-02 | Swipe left | DB | |
| TC-F3-03 | Feed adapts | Core, DB | |
| TC-F3-04 | Undo | Core, DB, Local | |
| TC-F3-05 | 20 fast swipes | — | |
| TC-F3-06 | Swipe offline | Core | |
| TC-F3-07 | End of cards | DB | |
| TC-F3-08 | Incomplete swipe | Core | |
| TC-F4-01 | Save | DB | |
| TC-F4-02 | Unsave | DB | |
| TC-F4-03 | Review | DB, Local, Screen | |
| TC-F4-04 | Edit review | DB, Local | |
| TC-F4-05 | No stars | Core, Screen | |
| TC-F4-06 | 500 and 501 characters | Core, DB | |
| TC-F4-07 | Script as text | Core, DB, Local | |
| TC-F4-08 | Double-tap Post | Core, DB, Local | |
| TC-F5-01 | Record a hike | Core, Local | |
| TC-F5-02 | Pause and resume | Core | |
| TC-F5-03 | Discard | — | |
| TC-F5-04 | Location off | — | |
| TC-F5-05 | GPS lost | — | |
| TC-F5-06 | Background | — | |
| TC-F5-07 | Battery dies | — | |
| TC-F6-01 | Matches | DB, Local, Screen | |
| TC-F6-02 | Send request | DB, Local | |
| TC-F6-03 | Accept | DB | |
| TC-F6-04 | Decline | DB | |
| TC-F6-05 | Already buddies | Core, DB, Screen | |
| TC-F6-06 | Both request | Core, DB, Local | |
| TC-F7-01 | Send message | DB, Local, Screen | |
| TC-F7-02 | Receive message | Local | |
| TC-F7-03 | Empty message | Core, DB, Screen | |
| TC-F7-04 | Only spaces | Core, DB | |
| TC-F7-05 | 1,001 characters | Core, DB | |
| TC-F7-06 | Send offline | Core | |
| TC-F7-07 | Emoji | Core, DB, Local | |
| TC-F8-01 | Create event | DB, Local | |
| TC-F8-02 | Join | DB, Local | |
| TC-F8-03 | Leave | DB, Local | |
| TC-F8-04 | Past date | Core, DB, Local | |
| TC-F8-05 | No name | Core, DB, Screen | |
| TC-F8-06 | Attendee limits | Core, DB | |
| TC-F8-07 | Full event | DB, Local | |
| TC-F9-01 | Submit trail | DB, Local | |
| TC-F9-02 | No name | Core, DB, Screen | |
| TC-F9-03 | Duplicate trail | Core, DB, Local | |
| TC-F9-04 | Bad distance | Core, DB, Screen | |
| TC-F9-05 | Offline submit | — | |
| TC-F10-01 | Report user | Core, DB, Local | |
| TC-F10-02 | Report review | DB, Local | |
| TC-F10-03 | Report message | DB, Local | |
| TC-F10-04 | No reason | — | |
| TC-F10-05 | Report yourself | DB, Local | |
| TC-F10-06 | Report twice | Core, DB, Local | |
| TC-F11-01 | Admin dashboard | DB, Local, Screen | |
| TC-F11-02 | Warn user | Core, DB, Local | |
| TC-F11-03 | Delete review | DB, Local | |
| TC-F11-04 | Approve trail | DB, Local | |
| TC-F11-05 | Reject trail | Core, DB, Local | |
| TC-F11-06 | Suspend user | Core, DB, Local | |
| TC-F11-07 | Hiker denied | Core, DB, Local | |
| TC-F11-08 | Already resolved | Core, DB, Local | |
| TC-F12-01 | Passwords hashed | DB | |
| TC-F12-02 | 30-minute logout | Core | |
| TC-F12-03 | Lockout | DB (local only) | |
| TC-F12-04 | SQL injection | Core | |
| TC-F12-05 | Server down | Core | |
| TC-F12-06 | Slow network | — | |
| TC-F12-07 | Private data hidden | Core, DB | |
