# Daylight, closing time and weather

## Agreed product behavior — November 17, 2026

Rhove does not recommend night hikes. When a hiker chooses a start time, compare the estimated **entire outing**, including the return, breaks, viewing time and a delay allowance, with both sunset and closing time. Use the earliest applicable park, trail or parking-gate closing time. Show the estimates, their uncertainty, the limiting deadline and a clear warning when the return is close to or beyond either limit. Also flag starts before sunrise.

Sunset-viewing interest must not suppress warnings or turn an after-dark return into a recommendation. Suggest starting earlier, shortening the route or choosing another date. If a user retains a risky plan, keep the warning visible; saving or acknowledging it is not a safety clearance. Equipment does not authorize entry after closing or remove the danger of severe weather.

Prompt for at least one working flashlight or headlamp **per person**, a charge/battery check and spare power, jacket/coat and extra layers, rain protection, water, extra food, navigation and first aid. Include time at viewpoints as well as the return. Adjust preparation advice to the expected conditions over the entire outing, not only the weather at departure.

At Start Hike, re-evaluate using the actual departure time and current conditions. Show applicable official warnings again even if the user saw them during planning. For example, a sneaker-wave notice must be attached to coastal routes in its affected area and highlighted before departure. Relevant coastal dangers include sneaker waves, high surf, dangerous tides and coastal flooding; a rain forecast alone cannot determine wave risk. Recognize official Beach Hazards Statements as well as warnings/advisories, preserving the provider's title, severity and instructions.

## Working in this local demo

- Plan Hike estimates outing duration from the existing total-route mileage, difficulty and ascent fixtures. Prototype paces are 2 / 1.75 / 1.5 mph for easy / moderate / hard, with an additional hour per 1,000 feet of ascent, a 30-minute reserve, user-selected extra minutes and rounding upward to 15 minutes. This is an explicitly approximate planning allowance, not a calibrated prediction. Verified route length/geometry and personalized pace remain future work.
- Approximate sunrise/sunset are calculated offline from coordinates and the hike's calendar date. All four current fixtures use `America/Los_Angeles`; calculations are independent of the phone's time zone and account for daylight-saving offsets. The bounded calculation returns unknown for unsupported dates/latitudes rather than inventing daylight. It does not model terrain, canopy or visibility.
- The initial close-to-limit warning is **60 minutes or less**, including equality. Finishing at a limit counts as exceeding the planned window. These margins are provisional product defaults, not official guarantees. A suggested latest start is shown only when both daylight and closing time are available and the proposed start is in daylight.
- Closing time is an optional **user entry**, explicitly labeled as not verified by Rhove. It represents the earliest park/trail/gate limit for that specific date. Changing the hike date clears the entry for rechecking. Missing hours remain unknown, not “open.”
- Saving a scheduled plan with a timing warning requires reviewing a warning dialog. An after-dark/after-closing plan can only be kept as a plan to revise. Future Hikes shows that the timing needs review. Existing list order, Edit List, Done and Cancel rules are unchanged.
- Start Hike opens a full safety review, recalculates for now (and refreshes the time while open/after foregrounding), includes equipment and the reporting safety notice, and explicitly leaves GPS/Watch recording pending.
- Profile → Safety Preview Examples demonstrates near sunset, after sunset, closing first, a coastal notice with rain/cold/wind, and unavailable weather. The coastal example is invented and does not identify any real trail as being under a current warning.
- Core weather rules match official area identifiers and trip-window overlap, include notices that begin during the outing, remove cancelled/expired notices from the current list, and retain relevant cached warnings while marking stale forecasts unavailable. Unknown coastal exposure does not suppress a geographically matching coastal warning. The preview's freshness default is 30 minutes; production must also honor provider expiry.
- Additional time and the date-specific closing entry persist with a plan. The optional preparation field permits existing profiles/plans to decode without erasing saved data.

## Still required for real weather and notifications

The demo does **not** fetch forecasts, official warnings or verified park hours, and does not send local or push weather notifications. Real trail screens explicitly show weather unavailable and link to NWS near the approximate park coordinate. No alerts displayed must never mean “safe” or “all clear.”

Production requirements:

1. Obtain verified route geometry, full return distance, ascent, coastal exposure and trail time zone. Resolve all intersecting official forecast/alert zones and polygons; a park-center point alone can miss a hazard affecting another route segment. Match every coastal trail in an affected area, not unrelated coastlines or inland routes.
2. Integrate an official forecast/alert provider (NWS is a U.S. candidate) and authoritative park/operator closing hours, date exceptions, closures and parking-gate limits. Unknown hours, outages, unsupported regions and dates beyond the forecast horizon remain explicit unknowns.
3. Evaluate forecasts over departure through estimated return, including extra stops. Show source, checked/issued time, effective/expiry window, severity, area and official instructions. Track alert updates/cancellations by provider identifier; do not silently drop high-severity alerts. Recheck before starting and when route/time changes.
4. Notify users with relevant Interested/Future Hikes or an active hike when a new or materially changed official notice affects their route and time window. Keep an in-app trail banner and repeat it at Start Hike. Route subscriptions, background refresh/push delivery, notification permission handling, deduplication and acknowledgement rules are pending backend work. Permission denial must not hide in-app notices; acknowledgements must not dismiss later changes.
5. Distinguish missing, stale, expired and successfully checked data. Offline mode must show last-check age and retained relevant warnings, with a visible instruction to verify conditions. Forecast coverage does not certify a trail as safe.
6. Validate with real trail data and human field review before presenting these calculations as navigation or live safety guidance. Do not advertise GPS, background tracking or Watch protection until implemented and tested.

## Sources and calculation limits

- [NPS Ten Essentials](https://www.nps.gov/articles/10essentials.htm): lighting, spare batteries, weather-appropriate layers, navigation and other preparation.
- [NWS sneaker-wave safety](https://www.weather.gov/safety/sneaker-waves): coastal exposure, checking official surf/tide/weather information and avoiding exposed shoreline hazards.
- [NWS API documentation](https://www.weather.gov/documentation/services-web-api): forecasts and official alerts; data connection remains pending.
- [NOAA general solar equations](https://gml.noaa.gov/grad/solcalc/solareqns.PDF): the approximate offline algorithm used here.
- [NOAA calculation details](https://gml.noaa.gov/grad/solcalc/calcdetails.html): astronomical predictions vary from observed conditions; NOAA's legacy calculator is no longer maintained. Rhove does not claim NOAA certification or a guarantee of usable light.
