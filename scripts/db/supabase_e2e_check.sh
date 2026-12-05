#!/usr/bin/env bash
# End-to-end check through the real Supabase Auth (GoTrue) and Data API (PostgREST) on a LOCAL stack.
# Restarts the local stack and resets the LOCAL database (migrations + supabase/seed.sql), then signs in
# with the fictional seed accounts. Never point this at a hosted project.
# Requires: Supabase CLI, Docker, curl, python3.   Usage: scripts/db/supabase_e2e_check.sh
set -uo pipefail
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

supabase stop >/dev/null 2>&1
supabase start -x studio,imgproxy,mailpit,edge-runtime,logflare,vector,supavisor,postgres-meta,realtime,storage-api 2>&1 | tail -2
eval "$(supabase status -o env 2>/dev/null | grep -E '^(API_URL|ANON_KEY)=')"
[ -n "${API_URL:-}" ] && [ -n "${ANON_KEY:-}" ] || { echo "stack not running"; exit 1; }
supabase db reset >/dev/null 2>&1 && echo "database reset with migrations + seed"

pass=0; fail=0
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got: $2, want: $3)"; fail=$((fail+1)); fi; }
json() { python3 -c "import sys,json; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1" 2>/dev/null; }
auth() { curl -s -X POST "$API_URL/auth/v1/$1" -H "apikey: $ANON_KEY" -H "Content-Type: application/json" -d "$2"; }
rest() { curl -s "$API_URL/rest/v1/$1" -H "apikey: $ANON_KEY" -H "Authorization: Bearer $2" -H "Content-Type: application/json" "${@:3}"; }

# Seeded test accounts sign in (Table 2).
TOKEN_A=$(auth "token?grant_type=password" '{"email":"hiker.a@rovetest.com","password":"TrailTest#1"}' | json "d['access_token']")
check "TC-F1-06 Hiker A signs in with the seeded password" "$([ -n "$TOKEN_A" ] && echo yes)" "yes"
check "TC-F1-07 wrong password is refused" \
  "$(auth "token?grant_type=password" '{"email":"hiker.a@rovetest.com","password":"WrongPass#1"}' | json "d.get('error_code') or d.get('error')")" "invalid_credentials"

# Sign-up creates the profile from metadata (TC-F1-01); duplicates and weak passwords are refused.
SIGNUP=$(auth signup '{"email":"new.hiker@rovetest.com","password":"NewHike#2026","data":{"username":"new_hiker","display_name":"New Hiker"}}')
TOKEN_N=$(echo "$SIGNUP" | json "d['access_token']")
check "TC-F1-01 sign-up returns a session" "$([ -n "$TOKEN_N" ] && echo yes)" "yes"
check "TC-F1-01 the profile was created with the username" \
  "$(rest "profiles?select=username" "$TOKEN_N" | json "d[0]['username']")" "new_hiker"
check "TC-F1-02 an already registered email is refused" \
  "$(auth signup '{"email":"hiker.a@rovetest.com","password":"TrailTest#9","data":{"username":"copy_hiker"}}' | json "d.get('error_code') or d.get('msg')")" "user_already_exists"
check "TC-F1-03 a password under 8 characters is refused" \
  "$(auth signup '{"email":"weak.pw@rovetest.com","password":"hike","data":{"username":"weak_pw"}}' | json "d.get('error_code')")" "weak_password"
check "Taken username (other case) fails the whole sign-up with 23505" \
  "$(auth signup '{"email":"dupe.name@rovetest.com","password":"TrailTest#7","data":{"username":"HIKER_A"}}' | json "d.get('code')")" "23505"

# Data API with real tokens.
check "TC-F2-01 search via the API puts Mission Peak first" \
  "$(rest "rpc/search_trails" "$TOKEN_A" -X POST -d '{"p_query":"  mIsSiOn   pEaK  "}' | json "d[0]['trail_id']")" "mission"
check "TC-F6-01 Hiker B is Hiker A's top buddy match" \
  "$(rest "rpc/buddy_recommendations" "$TOKEN_A" -X POST -d '{}' | json "d[0]['username']")" "hiker_b"
check "FR010 the feed returns scored recommendations" \
  "$(rest "rpc/recommended_trails" "$TOKEN_N" -X POST -d '{"p_limit":4}' | json "len(d)")" "4"
check "Hiker A sees their own pet (Max)" "$(rest "pets?select=name" "$TOKEN_A" | json "d[0]['name']")" "Max"
check "TC-F12-07 another hiker cannot read Hiker A's pets" "$(rest "pets?select=name" "$TOKEN_N" | json "len(d)")" "0"
check "Signed-out requests cannot read trails" \
  "$(curl -s -o /dev/null -w '%{http_code}' "$API_URL/rest/v1/trails?select=id" -H "apikey: $ANON_KEY")" "401"
check "Username availability works signed out" \
  "$(curl -s -X POST "$API_URL/rest/v1/rpc/username_available" -H "apikey: $ANON_KEY" -H "Content-Type: application/json" -d '{"p_username":"Hiker_A"}')" "false"
check "TC-F11-07 a hiker cannot use admin tools" \
  "$(rest "rpc/admin_dashboard_counts" "$TOKEN_A" -X POST -d '{}' | json "d.get('message')")" "Access denied."
TOKEN_ADMIN=$(auth "token?grant_type=password" '{"email":"admin@rovetest.com","password":"AdminTest#1"}' | json "d['access_token']")
check "TC-F11-01 the admin signs in and opens the dashboard" \
  "$(rest "rpc/admin_dashboard_counts" "$TOKEN_ADMIN" -X POST -d '{}' | json "'ok' if 'pending_trail_submissions' in d[0] else 'no'")" "ok"

# TC-F12-03: five wrong passwords lock Hiker B through the Auth hook.
for i in 1 2 3 4; do auth "token?grant_type=password" '{"email":"hiker.b@rovetest.com","password":"Wrong#1"}' >/dev/null; done
check "TC-F12-03 the 5th wrong password shows the lockout message" \
  "$(auth "token?grant_type=password" '{"email":"hiker.b@rovetest.com","password":"Wrong#1"}' | json "d.get('msg') or d.get('message') or d.get('error_description')")" \
  "Too many attempts. Try again in 15 minutes."
check "TC-F12-03 the correct password is refused while locked" \
  "$(auth "token?grant_type=password" '{"email":"hiker.b@rovetest.com","password":"TrailTest#2"}' | json "'locked' if not d.get('access_token') else 'signed in'")" "locked"

echo "== $pass passed, $fail failed"
[ "$fail" -eq 0 ]
