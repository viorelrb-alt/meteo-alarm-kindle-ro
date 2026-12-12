# Meteo Alarm Kindle: changelog (latest: v2.070)

Weather clock with MeteoAlarm warnings for the Kindle Paperwhite 1: a KUAL extension (shell
script + FBInk). It runs through KUAL (Kindle Unified Application Launcher) and grew out of
rekindle, an earlier clock and weather script.
Weather, UV index, air quality and pollen from Open-Meteo (MET Norway as the fallback forecast), warnings from MeteoAlarm (ANM, Romania).

## Version

2.070: warnings asked for once every WARN_MINUTES (not at every weather round), the weather drawn before them, a screen signature that works on the Kindle (no cksum), a charge protection that follows the battery level and answers each new connection of the socket. 2.069: new weather icons (14) and redesigned portrait and landscape screens; hail for codes 96/99, strong wind for gusts of 50 km/h or more (also for the next days); pressure trend over 4 h; a landscape box that rotates between sun, moon, air quality and pollen. 2.068: rain in 3-hour boxes shaped like the day boxes (only the wet ones, the next days fill the rest); false taps during a full screen refresh and on the top edge are ignored (one closed the app). 2.067: landscape with codes: temperature and icon centred side by side under the codes; Pressure box says what the next 4 hours bring; one rounded status box for "Protecție baterie ON" / charging / charge me. 2.066: Protecție 80% (battery care on the charger). 2.065: the 12-hour precipitation chart becomes 12 small hourly boxes (hour, probability, amount), titled PLOI or ZĂPADĂ. 2.064: codes of the same color in one box, one details bubble for all codes that shows at once and closes by itself after 5 s. 2.063: MET Norway fallback forecast, automatic Wi-Fi restart and slower retries without network, warnings of the same color and period in one box with a details bubble, 5-day log with a separate file of unsolved errors. 2.062: UV index from the air quality service (humidity without it), moon / pressure / air quality boxes, low-battery light blink and pause. 2.061: portrait no-codes layout side by side, ☰ menu order, fixes from the 2.06 log. 2.06: menus close at once, Kobo-style light bar, battery text fix, version in the log. 2.055: larger box titles, separate boxes, capitals for the info lines, icon fixes. 2.054: no-codes layout, "now" marker, light panel fixes. 2.053: faster city picker, pressed buttons, larger light panel. 2.052: renamed to Meteo Alarm Kindle. 2.051: small design fixes. 2.05: layout fixes after the second Kindle test. 2.04: Back / Close / Next row in the city picker. 2.03: the city picker is a speech bubble. 2.02: fixes from the first test on the Kindle. 2.01 was the first release of the new interface (2.xx).
The 1.xx series is the old interface (last: 1.35).

## What is new in 2.070

Found in the log of 6-12 December 2026 (17,072 lines of v2.069):

- **Warnings once per period.** The weather round asked for the warnings and the air quality every
  time (~70 requests a day instead of 48; a retry branch called `fetch_round all`) and then drew
  a black-flash full redraw. Now `fetch_round` fetches the weather only and draws it at once
  (a full redraw only when something on the screen changed). The warnings follow, every
  `WARN_MINUTES` (30): `extras_round`, with its own `next_warn`. After a failure: one retry in
  5 minutes, then back to `WARN_MINUTES`. `fetch_round all` remains for a new city, a manual
  refresh and the network coming back.
- **Slow MeteoAlarm.** The feed answered in 12 s (median) to 44 s and 37 of 70 requests failed on
  12 December. Time-out 15 s when warnings are saved (30 s when not); HTTPS is tried only if
  HTTP did not time out. The old warnings stay on the screen; over 2 hours old they get a note
  ("vechi 3 h" / "old 3 h") after the period. The log says `warn: … în N s`, also on failure.
- **Screen signature without cksum.** BusyBox on the Kindle has no `cksum`: the signature was
  always empty and `screen_changed` never saw a change ("cksum: not found" 1,341 times).
  Now md5sum, else sha1sum, else the text itself is compared (looked for once with
  `command -v`). A full redraw when the weather, the warnings, the air, the settings or the hour
  change; the black flash only after `GHOST_HOURS` without one.
- **Charge protection on a socket that cuts the current.** Measured on the Kindle on 12 December:
  the driver sets the charging switch to 1 at every connection (2-12 s on, 2-8 s off, all day),
  and to 0 when disconnected (a 1 written then is lost). v2.069 wrote 1 on each cut and 0 on
  each return (17,345 changes on 12 December) and the battery rose from 80% to 100%. Now: the
  decision uses the battery level only (80% stop, 75% resume, nothing between); "connected"
  switches nothing; the switch is put to 0 again right after each connection when the driver
  turned it on (counted as a "driver return", not logged one by one); charging resumes at 75% at
  most every `CHG_CHECK_SECS` (300 s) and not sooner than `CHG_MIN_SWITCH_SECS` (900 s) after the
  last switch; the charger counts as away (full charge once ends, charging given back) only
  after `UNPLUG_SECS` (120 s) in a row. The message on the screen (`CHG_STABLE_SECS`), the log
  (`CHG_LOG_SECS`), the thresholds and `GHOST_HOURS` are unchanged.
- **Log:** once a day `charge: azi N verificări, M comutări, K reveniri ale driverului`.

## What is new in 2.069

- **New weather icons (14):** clear day/night, partly cloudy day/night, cloudy, fog, drizzle,
  rain, heavy rain, snow, sleet, hail, thunderstorm, strong wind. The day boxes use the same set.
  Hail is shown for weather codes 96 and 99. Strong wind means gusts of at least 50 km/h without
  precipitation (`WIND_GUST=50`), also for the next days.
- **Portrait redesigned:** city, a large temperature next to the icon, one warning band ("+N"
  when there are more; a tap shows all codes), a "today in short" block (rain, good hours to be
  outside, the night), tomorrow and four more days, and a fixed battery pill at the bottom.
- **Landscape redesigned in the same style:** left panel with the warning band, icon,
  temperature, description, feels-like and wind, max/min and the city. Right side: two 3-hour
  boxes, a "good hours outside" row, then PRESSURE (with the change over 4 h), UV (humidity at
  night or under clouds) and a box that switches every 15 minutes between sun, moon, air quality
  and pollen. The 5-day list keeps the day cards.
- Lighter warning band colors; the landscape temperature is centred in the space left of the icon.
- **Never "-0".** A temperature that rounds to zero (for example -0.3 °C) always shows as "0".
- **Full refresh only when needed.** The flashing full redraw at each quarter of an hour, and the
  one after each weather update, now happen only when something on the screen changed (weather,
  warnings, air, pollen, settings, the hour), and at least every `GHOST_HOURS` hours (6) against
  ghosting. Otherwise only the clock and the status texts are redrawn. The box that switches
  between sun, moon, air quality and pollen still turns every 15 minutes, refreshing only its own
  rectangle.
- **Light follows the sun.** From sunset: level 3 (Mediu); from 23:00: level 1 (Minim, it does not
  go out); at sunrise, in any season: off. With or without the charger. A level set by hand stays
  until the next change.
- **Steady charging message.** The "Protecție ON" / "Se încarcă" / "Încarcă bateria" box changes on
  the screen only when the new state has lasted 5 minutes (`CHG_STABLE_SECS=300`). A socket that
  cuts the current for a few seconds at a time had made it appear and disappear 577 times in
  two days. The protection decisions are logged once per 5 minutes at most (`CHG_LOG_SECS=300`),
  with a count of the ones left out; the log had 12,700 charge lines in two days.
- **Low battery: a big plug icon instead of the blinking light.** At 25% or less, with the charger
  away for 2 minutes (`UNPLUG_SECS`; a socket that cuts the current for a few seconds does not
  count), a large grey plug with a black outline covers the boxes. At 21% (`LIGHT_OFF_AT`) the
  light goes off; when the charger is back, the icon goes and the light follows the time of day.
- All buttons (☰, light, ✕, cities) and menus work as before. The screensaver did not change.

## What is new in 2.068

- **Rain and snow in 3-hour boxes.** The 12 small hourly boxes are gone. The next 12 hours are
  split in four groups of 3 hours; each group with a wet hour (chance ≥ 60% or ≥ 0.1 mm) gets a
  box shaped like the day boxes: the hours in the gray band (e.g. 12:00–15:00), a rain or snow
  icon, the highest chance, the amount in mm and, in gray, the wet hours. At most 3 boxes, the
  nearest first; the places left show the next days. In landscape the lower row (sun / UV /
  pollen or moon / pressure / AQI) stays. In portrait the rain window and the 12-hour total
  stay on one line above the boxes. Code: rain_groups, draw_capsules.
- **The app no longer closes by itself.** The log of 12 Nov showed a tap nobody made on ✕ at
  20:00:09, in the very second the whole screen refreshed (the same on 8 Nov at 21:15:09). The
  log had 26 such false taps at the quarter-hour refresh, 20 of them on the top edge (y 19-31),
  while real taps on ✕ land at y 40-50. Now taps are ignored up to 2 s after a whole-screen
  refresh (TAP_QUIET=2) and on the top edge, under 34 px (TOP_EDGE=34), when no menu is open.
  Log lines: "tap: ignored, screen refresh" / "tap: ignored, top edge".

## What is new in 2.067

- **Landscape, simple view, with 1 or 2 warning codes**: the temperature and the icon no longer
  sit at the bottom of the panel. The free area under the codes is split in two halves: the
  temperature centred in the left one, the icon centred in the right one (draw_now_pair).
- **Pressure box: what comes next.** Under "hPa" it now says "vreme bună" (fair weather),
  "stabilă" (steady) or "vreme rea" (bad weather) instead of rising / falling. It compares the
  current pressure with the Open-Meteo forecast four hours on (hourly pressure_msl): +1 hPa or
  more = fair, -1 hPa or more = bad. With MET Norway the trend of the last three hours is used.
  Log lines: "pressure: now ..., in 4 h ..., outlook N".
- **Status bar: one rounded box, always the same size**, next to the battery level: "Protecție
  baterie ON" ("Battery protection ON") while the protection holds charging off (80% to 75%),
  "Se încarcă" while charging (also 75% to 80%), "Încarcă bateria" under 25%. A new message
  covers the old one. Without the charger only the low-battery box shows. "Protecție 80%"
  was dropped because it looked like the battery level.

## What is new in 2.066: Protecție 80%

Battery care for a Kindle left on the charger (it runs the clock all day):

- While the app runs and the charger is plugged in, charging stops at 80% (CHARGE_LIMIT) and
  starts again at 75% (CHARGE_RESUME). In between the Kindle runs from its battery (about
  65 mA, so 80% to 75% takes about an hour), then charges back to 80%.
- The status bar says "Protecție 80%" ("Protected 80%" in English) instead of "Se încarcă":
  the Kindle's own powerd does not notice and still reports charging.
- Charging is always switched back on when the charger is unplugged, when the protection is
  turned off and when the app stops (also after an unclean stop, at the next start).
- ☰ menu, a new 8th row: "Protecție 80%: oprește / pornește" (protectie.sel; the bubble is
  now 380 x 432, ui/meniu.png from tools/make_ui.py). KUAL > Meteo Alarm Kindle:
  "Încarcă o dată la 100%" (full.sel, until the charger is next unplugged).
- How: the Paperwhite 1 charger driver (aplite_charger, kernel 2.6.31) has a writable switch,
  /sys/devices/platform/aplite_charger.0/charging. Tested on the Kindle on 11 Nov 2026:
  0 stopped charging for 2 minutes (current +89 mA -> -61..-74 mA, the driver did not undo
  it), 1 started it again (+111 mA within 20 s). The battery level is read from
  /sys/devices/system/yoshi_battery/yoshi_battery0/battery_capacity. Log lines: "charge: ...".

Credit: the idea (stop at a limit, resume 5% lower, run from the charger meanwhile) comes from
**Charge Limit 1.1.0** (build e691088) by chengandre,
https://github.com/chengandre/ereader-charge-limit, a charge limiter for Kobo and Kindle readers. Its own
program does not run on the Paperwhite 1 (it needs Linux 3.2+ and knows other charger chips),
so this is a separate shell-only rewrite for the PW1's driver; no code was copied.

## What is new in 2.065

The 12-hour precipitation box (simple view) no longer has a bar chart:

- 12 small boxes, one per hour: the hour, the probability (%) and the expected amount (mm,
  one decimal, "2,4 mm" in Romanian). Wet hours are light gray with black text, dry hours
  white with gray text; the current hour has a 4 px outline. Portrait: 6 x 2 boxes of
  101 x 112; landscape: 3 x 4 boxes of 138 x 90. Backgrounds: ui/ora-{ud,uscat}[-acum]-{p,l}.png
  (tools/make_ui.py, hour_boxes).
- The title is "PLOI · URMĂTOARELE 12 ORE" or "ZĂPADĂ · URMĂTOARELE 12 ORE" (was PLOAIE /
  NINSOARE). Right of the rain window: "total 7,8 mm" (was "maxim 100%").
- wx_rain saves W_AMTS (hourly mm) and W_RAIN_TOT. Data saved by 2.064 has no amounts: the
  boxes then show "–" until the next download.

## What is new in 2.064

After the Kindle log of 2 Nov (two yellow codes with different periods stayed in two boxes;
the bubble took about 2 s to show and the screen came back slowly after it):

- Codes of the same color share one box, whatever their periods: one title ("COD GALBEN"),
  the types separated by commas ("VÂNT, PLOI") in the order they start, and the period of the
  oldest code. The box stays while any of them lasts (WARNi_END in warn.env).
- One bubble for all codes, whichever box is tapped: red at the top, then orange and yellow.
  For each level: its code band, every type with its own period, and what the code means
  (ANM's wording). Larger text (700 px wide), and it grows downwards to hold everything; when
  it does not fit under the boxes it moves up. Its rounded ends are ui/bula-sus.png and
  ui/bula-jos.png (tools/make_ui.py); ui/cod-bula-1..4.png are gone.
- It closes by itself after 5 s (WARN_SECONDS=5) or from "Închide". A tap outside it in the
  first 5 s is ignored (WARN_KEEP_SECONDS=5), so it is not closed by mistake.
- Quick: after each full drawing the bubble is drawn into the framebuffer, its rows are kept
  (warnpop.band) and the screen is put back before anything shows. A tap only copies those rows
  to the screen and refreshes that part; closing copies back the rows that were under it and
  flashes only that part. The framebuffer layout comes from /sys/class/graphics/fb0 (stride,
  bits_per_pixel, pan); if it is not the turned screen's, the bubble is drawn at the tap and
  the whole screen restored, as before (also with WARN_FAST=0).
- Log: `warn: bubble drawn ahead in N s`, `popup: warn open (drawn ahead|drawn now) in N s`,
  `popup: warn closed in N s`, `popup: warn, tap outside in the first 5 s, kept`.
  `meteoalarmkindle.sh fetchwarn` fetches the warnings once (for testing).
- Tested in a PC simulator (raw framebuffer file), not on the Kindle yet.

## What was new in 2.063

After the log of 2 Nov (no network from 04:37 to 08:59: every request failed each minute
until the app was restarted):

- No network: after 3 retries 15 s apart, the Wi-Fi is switched off and on by the app
  (WIFI_RESTART=1, at most every 10 minutes), in three ways in turn: the connection manager's
  wireless switch (`lipc-set-prop com.lab126.cmd wirelessEnable 0/1`), the Wi-Fi daemon
  (`com.lab126.wifid enable 0/1`) and restarting the connection manager (`restart cmd`). It
  waits up to 60 s for `cmState=CONNECTED`. The status line says "repornesc Wi-Fi…" meanwhile.
  The framework, which normally reconnects, is stopped while the app runs; restarting the app
  started it for a moment, which is likely why that fixed the outage.
- Retries without network come after 2, 5, 10, 15, then every 30 minutes
  (NET_RETRY_MINUTES), not every minute; NTP waits until the network is back, then syncs.
  "Actualizează vremea" in the ☰ menu tries again at once (with a Wi-Fi restart if needed).
- Fallback forecast: when Open-Meteo does not answer but the network works, the forecast comes
  from MET Norway (api.met.no locationforecast 2.0 "complete", free, no key, HTTPS without
  certificate checks, then HTTP; User-Agent `MeteoAlarmKindle/2.063
  github.com/viorelrb-alt/meteo-alarm-kindle-ro`, MET_UA). Its symbols are mapped to the WMO
  codes (sleet = "Lapoviță"), sunrise and sunset are computed, feels-like as Open-Meteo
  (Steadman). The status line reads "actualizat HH:MM · MET Norway". MET_FALLBACK=0 turns it
  off. `meteoalarmkindle.sh fetchmet` tries it once.
- MeteoAlarm: warnings of the same color and the same period share one box ("VÂNT, PLOI").
  A tap on a warning box opens a bubble under it: the code band, each type with its period,
  what the code means (ANM's wording, 3 lines) and the source; "Închide" at the bottom, a tap
  outside or WARN_SECONDS (30) close it. Bubble frames: ui/cod-bula-1..4.png (tools/make_ui.py).
- Log: meteoalarmkindle.log keeps 5 days (LOG_DAYS). Each day the oldest day is cut; its
  error lines go to meteoalarmkindle-erori.log and stay there until the same kind (weather,
  warnings, air, NTP) works again. Before, only 300 lines survived a restart. New lines:
  `met:`, `wifi:` (state before / after: cmState, wireless, IP, gateway), `net:`,
  `weather: retry N in 15 s`, `ntp: synced`, `popup: warn …`.
- Tested in a PC simulator (BusyBox ash, fake FBInk, curl and lipc stubs), not on the Kindle.
  To check on the Kindle: whether `lipc` restarts the Wi-Fi with the framework stopped, and
  whether api.met.no answers the Kindle's curl 7.33 (log `met: via https|http`).

## What was new in 2.062

- Why the UV box showed "–": the weather model (`MODEL=icon_seamless`, DWD ICON) has no UV
  index, so Open-Meteo returned `uv_index_max: null`. The UV index now comes from the
  Open-Meteo air quality service (CAMS), fetched hourly with pollen, as the index now ("Low"
  under the number for 0-2). It is shown only in the daytime under a clear, mostly clear or
  partly cloudy sky; when overcast, foggy, wet, at night or without UV data the box shows the
  relative humidity (%, level and the same 5-step scale).
- Landscape, simple view: the three boxes at the bottom right take turns every 15 minutes
  (ALT_BOXES=1): Sun / UV index (or Humidity) / Pollen, then Moon / Pressure / AQI.
  Moonrise and moonset are computed on the Kindle (Open-Meteo has no moon data); checked
  against PyEphem within 3 minutes. Pressure is `pressure_msl` in hPa, with the trend over
  about 3 hours once there are readings. AQI is the European air quality index (Good, Fair,
  Moderate, Poor, Very poor, Extremely poor; 6-step scale).
- Low battery: at 21% (not charging) a lit frontlight blinks 4 times at Mediu (2 s off, 2 s
  on), then goes off, and the automatic evening light is paused until the battery is back at
  50%; then, between sunset and 23:00, it comes on again. The pause is kept in `light.pause`
  (survives a restart). Settings: LIGHT_BLINK_AT, LIGHT_BLINK_TIMES, LIGHT_RESUME. BATT_LOW
  (25%) still keeps the evening light off and shows "Charge me".
- Log: `weather:` lines add `hum=` and `press=`; `air: AIR_UV=… AIR_AQI=… POLLEN_LVL=…`
  replaces `pollen:`; also `moon:` and `battery light:`.

## What was new in 2.061

After the test of 2.06 on the Kindle (log of 29 Oct) and the mock-ups checked in Photon:

- Portrait, no warning codes (5-day, rain and simple views): the free area is split in two
  equal halves side by side. The temperature is in the left half and ends on the middle, so
  the room on its left takes the minus in winter; the weather icon is centred in the right
  half. Landscape is unchanged.
- ☰ menu: at each start the order is Orientation, View, Rotate 180°, Refresh weather,
  Temperature, Clock, Language. The first four move like the favourite cities: the last one
  used goes to the top. The language row is in the display language ("Limba: engleză",
  "Language: Romanian").
- Fix: the light pop-up's timer ran out during a long swipe and closed it mid-swipe; a ☰ menu
  opened while the screen was being redrawn then stayed on screen but ignored taps. A swipe
  now renews the timer first, and a redraw draws an open pop-up again instead of dropping it.
- Buttons near an edge of the screen take taps up to that edge (taps at y 752 in landscape
  were lost).
- A failed weather download is tried again after 15 s (up to 3 times in a row), not only at
  the next minute: right after start the Wi-Fi is often not up yet.
- The log names each ☰ menu choice (`menu: Vedere: simplă (v)`).

## What was new in 2.06

After the test of 2.055 on the Kindle (log and photos of 29 Oct):

- Pop-ups (☰ menu, light, city picker) close at once on a tap outside: the screen under them
  is saved from the framebuffer when they open and copied back when they close, with a flash.
  2.055 redrew the whole screen (several seconds), so taps outside seemed to do nothing. The
  touch loop also pauses 0.3 s after a tap instead of 1 s, so fewer taps are lost.
- Light button: the − / + / bar / MIN / MEDIU / MAX panel is gone. The button now shows, over
  the swipe dots on the left edge, a light bar like the Kobo Libra 2's (24 steps, an arrow at
  the current step), and under the button a small bubble with the step and a hint to swipe on
  the left edge. Swiping moves the arrow and the step live. The light button again, a tap
  elsewhere or `LIGHT_SECONDS` (now 10) without a swipe close it and the dots come back.
- Battery: "Încarcă bateria" and "Se încarcă" share one cleared zone (landscape: it now
  reaches the left edge of the right column), shrunk to fit, so no letters of the old message
  stay behind ("ÎncSe încarcă").
- The log's start line has the version: `start v2.06 (simple layout, landscape)`.
- Log of 28-29 Oct checked: one weather fetch and one NTP sync failed (network, both retried
  fine); "can't open …/picker" appeared only with 2.052.

## What was new in 2.055

- Box titles (the gray bands) are larger and heavier (drawn twice, 1 px apart), sized to each
  band and box. Sun, UV index and pollen share one size.
- Landscape: the 3 bottom day boxes (5-day view) and Sun / UV index / Pollen are now 3
  separate boxes each, aligned under the boxes above them.
- Sun and pollen texts are black, like the UV level.
- "RESIMȚIT", "MAX / MIN" and "VÂNT" are in capitals, one size (`TXT_INFO`, 30) on every
  screen, smaller than the weather description. The city has one size (`TXT_CITY`, 36).
- Portrait with codes: the description and the wind go right, under the temperature, as
  without codes. Landscape: the description, then RESIMȚIT, MAX / MIN, VÂNT, then the city.
- The red-code sign is a triangle with a black outline, white inside and a black "!".
- Weather icon: its white square no longer cuts the frame line (landscape, no codes) or the
  warning texts (with codes); a wide "cloudy" icon no longer covers the clock or the digits.

## What was new in 2.054

- No warning codes (portrait and landscape): the "FĂRĂ AVERTIZĂRI METEO" box is gone. The free
  area above the texts is split into two equal halves: the weather icon centred in the upper
  one, the temperature centred in the lower one (mock-ups of 28 Oct). In portrait the
  description and the wind move right, under the temperature; in landscape "Resimțit" is the
  first line under it. With codes the layout is as before.
- Negative temperatures: a short thin minus bar, centred on the height of the digits.
- Precipitation chart: "acum" with a black arrowhead and a dotted line down to the top of the
  bar, placed by the minute within the current hour.
- Light panel: MIN / MEDIU / MAX set the light and close the panel; after − / + or the bar it
  stays `LIGHT_SECONDS` (4) more. A tap on the light, ☰ or city button while its pop-up is open
  is ignored (it used to close it).
- New setting `CLOSE_OUTSIDE` (1): a tap outside an open pop-up closes it; 0 ignores such taps.
- While a pop-up is open the main loop only updates the clock, so a full redraw can no longer
  wipe the pop-up while its state says it is open.

## What was new in 2.053

- City picker: it opened only after several seconds (the whole screen was redrawn under it),
  so a second tap on the city button closed it while it was still being drawn. It is now
  drawn straight over the screen; the county and town rows are images made ahead of time
  (`ui/loc/<md5 of the names>.png`, by `tools/make_ui.py`), and pages whose names changed in
  `cities.txt` are drawn name by name. A tap on the city button while it is open is ignored,
  and taps that come while it is being drawn are not read. The bubble has the same height on
  every page, so turning a page redraws only the bubble.
- Favourites are the last three cities chosen (`recent.sel`): the current one, then the one
  before, then the one before that. They start as the current city and the `*` lines of
  `cities.txt`.
- Every tapped button, menu row, picker name and light preset turns medium gray at once.
- Closing any pop-up (menu, light panel, city picker) redraws the screen with a flash.
- Light panel 20% larger (456 x 228); MIN, MEDIU and MAX boxes as wide as their words.
- Warning codes: yellow light gray; orange and red medium gray; red also gets a black
  triangle with "!" beside the code.
- The log has `picker:` lines (open, close and why, city button ignored).
- Fixed the log error "can't open /tmp/meteoalarmkindle/picker".

## What was new in 2.052

- Renamed: the KUAL entry is "Meteo Alarm Kindle"; the folder is `extensions/meteoalarmkindle`
  (script `bin/meteoalarmkindle.sh`, settings `meteoalarmkindle.conf`, log
  `meteoalarmkindle.log`).
- Upgrading from 2.051 or older: on its first start it stops the old dashboard if it still
  runs and copies the chosen city, °C/°F, 12/24h and language from `extensions/rekindle`.
  Then delete `extensions/rekindle` from the Kindle.

## What was new in 2.051

- Portrait: the first warning box touches the line under the clock, and the line stops just
  before the box's rounded corner.
- Portrait: the last three days are in three separate boxes, like the two above.
- Landscape: the lines between the last three days also cross the gray header.
- Landscape: the weather icon is 3% smaller and kept clear of the "C".

## What was new in 2.05

- Light swipe zone narrowed to 60 px (SWIPE_W, now in screen pixels) and marked with a column
  of gray dots in the left margin, larger toward the top.
- Weather icon centred on the temperature digits (vertically) and in the space to their right,
  using the drawing's own bounds (`icons/centru.txt`, made by `tools/make_ui.py`).
- Warning code bands have rounded ends; more room under them for capitals such as "Â".
  In portrait they start below the line under the clock; in landscape inside the panel.
- Light panel: MIN / MEDIU / MAX only (no "Oprit" button; − or the bar turn the light off).

## What was new in 2.04

- City picker: its own bottom row with Back, Close and Next (2.03 had no way forward from the
  first county tab). The page number (1/2) is in the title.

## What was new in 2.03

- The city picker is a speech bubble over the screen, like the ☰ menu, pointing at the city
  button: no gray buttons, rows of names separated by thin lines, height that follows the
  number of rows. Counties are split into two tabs ("Alba – Gorj", "Harghita – Vrancea").
- Călărași favourite coordinates checked.

## What was new in 2.02

- Fixed the broken top-left corner: text was measured with FBInk, which drew stray glyphs there.
  Text is now measured from glyph width tables (`fonts/*.wid`, made by `tools/make_widths.py`).
  This also fixes warning types cut off at the right edge in portrait.
- Header bands (days, warnings, rain box, sun/UV/pollen) are light gray with black text:
  white text did not show on the Kindle.
- The ☰ menu is a speech bubble pointing at its button, and each row names the choice it
  switches to ("Orientation: portrait" while in landscape). Closing it flashes the screen once
  to clear e-ink ghosting.
- Day temperatures shrink to fit, so "-8° / -15°" stays inside the boxes.
- Current weather: when the model says cloudy or fog but there is precipitation now or this
  hour (or 60%+ chance), it shows drizzle, rain or snow. The log line now has precip, hour_mm
  and hour_pop.
- City picker: "Choose county" title and 86 more towns with coordinates from a checked list (320 in total).

## What was new in 2.01

- Native resolution layout (758x1024 portrait, 1024x758 landscape), with rounded frames.
- Top right: clock and date, then the light button and X (exit).
- One menu (☰) with 7 rows: rotate 180°, view (simple / 5-day list), orientation,
  refresh weather, °C/°F, 24h/12h, Romanian/English. Each row shows the current choice.
- Light panel like the native PW1: − / + (24 steps), tap bar, Off/Min/Mid/Max presets. Closes by itself.
- Kobo-style light swipe on the left edge is kept.
- City shown with county code ("Călărași, CL").
- Up to two MeteoAlarm warnings at once; "FĂRĂ AVERTIZĂRI METEO" when there are none.
- Big temperature with smaller "°" and "C"/"F".
- Precipitation box titled RAIN or SNOW by majority of hours; snow bars dark gray.
- Simple view without precipitation shows 3 day capsules.
- Landscape: SUN / UV / POLLEN box (Open-Meteo air-quality API).

## Install

Copy the `extensions` folder to the Kindle root (Replace). Start from KUAL.
Settings are in `extensions/meteoalarmkindle/meteoalarmkindle.conf` (new: POLLEN, POLLEN_MINUTES, MENU_SECONDS).

## Notes

- `tools/make_ui.py` (Python + Pillow) regenerates the static frame images in `extensions/meteoalarmkindle/ui/`.
- `tools/make_widths.py` (Pillow) regenerates the glyph width tables in `extensions/meteoalarmkindle/fonts/`.
- `meteoalarmkindle.sh preview LAYOUT ORIENT [menu|light|pick|pick2|pick:COUNTY]` draws a screen from cached data.
- 2.01 was tested on a Kindle PW1; 2.02 to 2.062 are tested with PC previews (see `previews/`).

---

## Pe scurt (română)

Aplicația se numește acum Meteo Alarm Kindle (folderul extensions/meteoalarmkindle). Rulează prin KUAL și a pornit de la rekindle. Dacă ai avut o versiune veche, șterge extensions/rekindle de pe Kindle. Copiază folderul `extensions` pe Kindle (Replace) și pornește din KUAL.
Nou în 2.062: UV-ul vine de la serviciul de calitate a aerului (modelul ICON nu are UV, de aceea apărea „–”); fără UV, caseta arată Umiditatea (UV doar ziua, cu Senin / Predominant senin / Parțial noros); în peisaj, vederea simplă, casetele alternează la 15 minute între Soare / UV / Polen și Lună / Presiune / ICA; la 21% lumina clipește de 4 ori, se stinge și aprinderea automată stă pe pauză până la 50%.
Nou în 2.061: în portret, fără coduri, temperatura e în stânga (se termină la mijloc, cu loc pentru minus) și icoana în dreapta; meniul ☰ are ordinea Orientare, Vedere, Întoarce ecranul, Actualizează vremea, Temperatura, Ora, Limba, iar primele 4 se reordonează ca favoritele; rândul de limbă e tradus; meniul nu mai rămâne „mort” după o glisare lungă; butoanele se pot atinge până la marginea ecranului; vremea se reîncearcă după 15 s; jurnalul scrie alegerile din meniu.
Nou în 2.06: meniurile se închid imediat la atingerea din afară; butonul de lumină arată pe marginea stângă o bară ca pe Kobo Libra 2 și o bulă cu indicații (fără −, +, MIN, MEDIU, MAX); mesajele de baterie nu se mai suprapun; jurnalul scrie versiunea la pornire.
Nou în 2.055: titlurile casetelor mai mari și îngroșate; casete separate în peisaj (zilele de jos și Soare / UV / Polen); RESIMȚIT, MAX / MIN și VÂNT cu majuscule, aceeași mărime peste tot; icoana vremii nu mai acoperă linii sau texte; triunghiul de la codul roșu, alb cu contur negru.
Nou în 2.054: fără coduri, icoana sus și temperatura jos, centrate; minus scurt; „acum” pe graficul de ploaie; MIN/MEDIU/MAX închid panoul de lumină; setarea CLOSE_OUTSIDE.
Nou în 2.053: meniul de locații se deschide repede și nu se mai închide la a doua atingere pe pin; favoritele sunt ultimele 3 localități alese; orice buton atins devine gri mediu; meniurile se închid cu flash; panoul de lumină e cu 20% mai mare; codurile portocaliu și roșu au casetă gri mediu, iar roșul are un triunghi cu „!”.
Detalii complete în `extensions/meteoalarmkindle/CITESTE.txt`. Versiunile 2.02–2.062 sunt testate în simulare pe PC.
