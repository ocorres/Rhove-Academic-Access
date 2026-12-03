# Wednesday demo checklist

Do not mark a check passed until observed on the target simulator.

Automated reference: commit `63e9263` passed 20 core tests, the simulator build, photo checks and the expanded UI smoke test in [run 44262932120](https://github.com/ocorres/Rhove/actions/runs/44262932120). These CI results do not mark the user's Mac checks below as passed.

- [x] Rhove scheme builds and launches on an iPhone simulator. User confirmed Welcome screen on Mac, November 17, 2026 (before the safety update below).
- [ ] Blank registration fields show errors; mismatched/weak passwords are rejected.
- [ ] Reserved username `hiker_a` is rejected; a new demo profile succeeds.
- [ ] Interview appears immediately after registration.
- [ ] Several motivations can be selected; top-three ranking preserves order; no fourth rank.
- [ ] Skip for Now opens discovery; interview remains accessible in Profile.
- [ ] Images and video display with demo labels; video pauses on another tab/background.
- [ ] Right swipe/heart likes; left swipe/X passes; Next neither likes nor passes.
- [ ] First like doesn't add to Interested; a qualifying later like offers an explicit choice.
- [ ] Interested can be added/removed from details and survives relaunch.
- [ ] Search by trail/city/park; combine filters; empty state and reset work.
- [ ] Explore Hike opens details; approximate park map and sample-data notice are visible.
- [ ] Plan Hike without scheduling produces Someday in Future Hikes.
- [ ] Schedule can be added, edited, and removed without losing the plan.
- [ ] Future Hikes cannot reorder before Edit List; Done saves; Cancel discards.
- [ ] Plan two trails and reorder them; order survives relaunch.
- [ ] Safety notice is shown on Start Hike preview; recording is accurately marked pending.
- [ ] Relaunch app: active profile, preferences, likes, Interested, and plans persist.
- [ ] Disconnect network: registration, media, filtering, and lists still work; maps may not load.

## Daylight and weather update — Mac verification pending

- [ ] Updated app builds and launches without losing the existing local profile/plans.
- [ ] Plan Hike: selecting a late start shows a sunset warning; before-sunrise starts also warn.
- [ ] Add viewing time: estimated return moves later and warnings update.
- [ ] Enter an earlier closing time: closing warning appears even with daylight remaining; unknown hours remain explicitly unknown.
- [ ] Change the hike date: the closing-time entry clears for rechecking. Save/reopen on the same date preserves the entry and extra time.
- [ ] Saving risky timing prompts Change Time / Save with timing warning (or Keep plan to revise after a limit). Future Hikes retains a visible timing reminder.
- [ ] Start Hike uses now, shows weather unavailable and equipment including one charged light per person, jacket/coat and rain protection; GPS/Watch still pending.
- [ ] Profile → Safety Preview Examples: near sunset, after sunset, closing first and coastal warning display correctly with explicit example labels. Coastal warning is not shown as live weather.
- [ ] Existing optional interview, likes/Interested separation, media playback and Edit List Done/Cancel/order rules still work.

Not included in the first demo: genuine online login/session security, global duplicate checks, real-time conditions, actual GPS tracking, messaging/events, user uploads, moderation, awards/reliability, Watch. These are not passing claims for the corresponding test-document cases.
