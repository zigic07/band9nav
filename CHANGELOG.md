# Changelog

## Band 9 fork: iOS 0.6.0 (51) - 2026-12-27

RPK 47 opened on a real Band 9 on 26 December, showed the map and vibrated. The owner then asked for the arrangement of their other navigation app, with a map on the iPhone. This build changes only the iPhone app; the Band keeps RPK 47. Not yet tried on hardware.

- Three tabs instead of one long page: "Đồng hồ" (link, picture of the Band, display settings), "Dẫn đường" (map, search, routes, ride) and "Cài đặt" (vehicle, limit, turns, keys, help, logs). Every tab can stop a ride.
- A large map to move and zoom. It follows the rider and turns with the ride (ADR 0029).
- Up to three routes to choose from, with distance and time, for a motorcycle or a car. After a missed turn the new route stays near the picked one.
- "Đồng hồ" draws what the Band shows, from the guidance and the map that the Band has acknowledged. During a ride the app says when the Band shows the text view, and one tap brings the map back.
- "HUD khi không dẫn đường": map, speed and limit on the Band without a destination, off by default (ADR 0028).
- The Band's map is light by default and the limit has a red ring. Settings saved by an earlier build get the map view and the light map once; a later choice stays.
- Coordinates can be typed or pasted where a place is searched.
- Fix: in the first ride of 26 December the Band had one still picture until the end. Its page was clearing old files when the app asked for the moving map, and the app never asked again. It now asks up to four times, and tries again 20 s later.
- Fix: of two turns that the provider places at the same point of the route, the Band announced only the first.
- Fix: at a standstill the speed changed between a number and `--`, because iOS then gives no speed. It is 0 now.
- The exported log has clock times and keeps the ride before the last one.
- "iOS checks" draws every screen on a simulator and keeps the pictures with its artifacts. It also checks the large map with the real library and a style from a file.
- Name the map library and its licences in `THIRD_PARTY_NOTICES.md` and on the page "Phiên bản".
- Bump iOS to `0.6.0 (51)`. RPK stays at `0.7.0 (47)`, and Xiaomi wire bytes are unchanged.

## Band 9 fork: iOS 0.6.0 (50) and RPK 0.7.0 (47) - 2026-12-26

RPK 46 recognised the phone and showed the map on a real Band 9, but the Band went back to its watch face. These two keep the screen lit and add the speed display and warnings that the owner asked for (ADR 0027). Not yet tried on hardware.

- Keep the Band's screen lit during navigation, and give it back 15 s after a stop, 30 s after arrival and 5 minutes after the last guidance.
- New layout: clock on top, limit and speed as large signs at the left, the next turn, street and rest of the trip at the bottom.
- Turn the speed red above the chosen limit plus tolerance and vibrate three times. Vibrate twice before a turn.
- Show guidance and speed from the first second, before the first map has arrived.
- Open the app on the Band again when the Band leaves it during navigation, also while the iPhone is locked. A new page on the Band gets its map again.
- Tell the Band when navigation stops, so that an old map cannot pass for the present place.
- Fix: after a stop in the middle of a map transfer the next navigation got no map.
- Fix: an update that waited for its acknowledgement could hold back the guidance of the next navigation.
- Fix: the next turn was hidden behind instructions that only name another street. Screen and vibration now give the next real turn.
- Fix: where a route uses a road twice, such as around a U-turn, the position could jump to the way back and skip the turn. Waiting near a corner, or starting in a yard beside one, could show the turn after it. The direction of the ride now helps to tell the roads apart.
- Fix: beside the road, for example in a car park, the app asked for one new route after the other without moving.
- Fix: after a failed map the next one came only after the rider had moved on.
- Fix: a ride began on the map of the last one if that one had arrived, failed or been an automatic test, or if the Band had missed its end.
- Fix: after a lost link in the middle of a ride the Band could show the map of a place far behind.
- Send an arrival again when the Band has not acknowledged it.
- Keep the arrow to the destination clear of the signs, the clock and the panel. Shorten long street names from the front ("Đường") instead of cutting their end.
- Choose a dark or light map, or a view with large text and without a map.
- "Cấu hình" has the new sections "Giao diện vòng", "Tốc độ" and "Rung", with buttons to try the vibrations.
- Report every GPS fix instead of one per metre, so that the speed falls to 0 at a standstill.
- Build two packages with the same key: 47, and 48 as a spare without lit screen and vibration.
- Show the build number of the iPhone app under "Build".
- Bump iOS to `0.6.0 (50)`. Do not use the builds with number 49: they can miss a turn. The source manifest stays at `0.7.0 (40)`, RPK 46 keeps its old layout with this build, and Xiaomi wire bytes are unchanged.

## Band 9 fork: RPK 0.7.0 (46) - 2026-12-25

With iOS 0.6.0 (48) a Band 9 opened the full package built with toolkit 1.1.4 (versionCode 41) and kept it open, but its page stayed on "ĐANG CHỜ KẾT NỐI…" and answered nothing. This package corrects the page. Not yet tried on hardware.

- Leave the waiting screen on `onopen` or on any valid message from the phone, not only when `getReadyState` reports it, because the Band 9 probably does not answer it as Xiaomi documents (the most likely cause, not proven; ADR 0026).
- Ask the phone with `system.hello` every 2 s while waiting. iOS 0.6.0 (48) already acknowledges it.
- Keep listening after a lost link. Until now the page needed `getReadyState` to hear anything again.
- Open the channel again when the Band did not offer one at the start.
- Show on the waiting screen which signs of the phone arrived, so that one photo tells where the link stops.
- Build one package, `band9-rpk-v46`, the way version 41 was built, instead of five trial variants. The workflow checks that everything but the page equals version 41 and that the packed page connects and reconnects.
- iOS stays at `0.6.0 (48)`, the source manifest at `0.7.0 (40)`, and Xiaomi wire bytes are unchanged.

## Band 9 fork: iOS 0.6.0 (48) - 2026-12-25

Corrects messages and log lines that named the wrong reason. Connections, sign-ins and launches send the same bytes as build 47.

- Say that the link was lost when the Band hangs up before BlueBandMap has answered, instead of "chưa trả lời", "chưa sẵn sàng" or "không gửi được lệnh mở", and stop waiting for the app at once. Show nothing when the owner disconnected.
- Remove the message about a missing app list or a failed activation when BlueBandMap answers after all, and keep the reason on screen when it is refused.
- Stop offering navigation, and do not start it, once the owner disconnects. When the Band was out of range, a launch that ended during the disconnect could start navigation without a Band.
- Do not report BlueBandMap as not installed when the Band refuses to list its apps.
- Log `launch result=failed reason=disconnected` when the connection ends before the app list arrives, another app's sign-in while ours waits for its answer, and in `answered=` only the questions that the Band did not refuse.
- Try a library download again also when the connection breaks, and report a library as not downloaded only after a refused or broken download.
- Correct how to read the log after a failed activation, and add the first hardware log (ADR 0025).
- Give the simulator tests up to 60 s for the exported trace, because the disk of a loaded runner needed more than 10 s, and keep source lines out of the public error annotation.
- Bump only iOS to `0.6.0 (48)`. RPK remains `0.7.0 (40)`.

## Band 9 fork: iOS 0.6.0 (47) - 2026-12-25

BlueBandMap does not open on a Band 9 with firmware 2.3.98 although the Band lists it. This build tests the most likely cause and records what the Band answers. Not yet tried on hardware.

- Add "Kích hoạt app trên vòng": one short sign-in with the Android identity, then a normal iPhone sign-in and the launch (ADR 0025). Ordinary connections send the same bytes as build 46.
- Send the start page `/pages/index` instead of the package name in field 2 of the launch command 20/4 (ADR 0024).
- Record every sign-in, quick-app packet (type 20) and lost link in the Debug log and its export, including what the Band answered to the sign-in and why a packet was refused or no launch was sent, and whether another app signed in over the connection. App messages (20/8, 20/9) are counted instead of listed one by one. Keys, fingerprints and message contents are never recorded.
- Let a Bluetooth connection attempt be withdrawn, so an absent Band cannot block the activation.
- End a sign-in at its 10 s limit also when the Band connects but never answers the session configuration, for example while another app holds its session. Until now the app waited without end.
- Keep a message from the Band when the link ends before it can be acknowledged, so that an answer followed by a hang-up is not lost.
- Answer BlueBandMap when it is already open at connect time. Its request can arrive while the battery and firmware are still being read, and was dropped until now.
- Save both log files through one dialog. The two dialogs that were chained on the same screen are not supported by SwiftUI.
- Take Vietmap's library from its git repository, at the same revision and checksum as before. GitHub answers 429 (too many requests) for the address in Vietmap's own package, which stopped the macOS builds on 2026-12-25. Other refused downloads are tried again. A failed package download or simulator test run names its first errors in a public annotation.
- Bump only iOS to `0.6.0 (47)`. RPK remains `0.7.0 (40)`.

## Band 9 fork: iOS 0.6.0 / RPK 0.7.0 - 2026-12-19

Changes made in this fork of blueband-map; not part of the upstream project and not yet accepted on hardware.

- Target the Xiaomi Smart Band 9 panel: the render viewport is 192x490 instead of 212x520 on both sides (`RenderProtocol`, RPK limits and page layout, `designWidth` 192). The fixed marker moves to (96, 353), the corridor shows 8 cells at the origin, and the production mask is `BandDisplaySafeMask.smartBand9Estimate`, a geometric estimate that still needs calibration on a real Band 9. The Band 10 mask stays available and tested.
- Add destination search over Vietmap Autocomplete v4 and Place v4 (`VietmapPlaceClient`, `PlaceSearchView`): debounced suggestions, optional GPS bias, and one Place lookup for the picked result. Coordinates can still be typed in the configuration sheet.
- Import the AuthKey from the Mi Fitness folder picked in Files (`MiFitnessKeyReader`, adapted from Freeband, MIT).
- Add the `Band 9 IPA` workflow that builds the unsigned IPA without the simulator suite.
- Bump iOS to `0.6.0 (46)` and RPK to `0.7.0 (40)`; the pair must be installed together because the viewport is part of the render contract. Xiaomi wire bytes are unchanged.
- Verified so far: RPK tests on the build host. The Swift changes have not been compiled or run yet, and nothing has been tried on a Band 9.

## iOS 0.5.29 / RPK 0.6.24 - 2026-10-15

- Remove the Band's per-send callback bookkeeping (ADR 0023, added in RPK 0.6.22). Both hardware runs of 0.5.28/0.6.23 froze during the first full-frame transfer, while 0.6.21 without it completed; the full-frame path now matches 0.6.21 again.
- iOS no longer requests `callbacks:true` diagnostics. The 540-byte corridor cell chunks and shared HTTP connection stay.

## iOS 0.5.28 / RPK 0.6.23 - 2026-10-12

- Package the review fixes for the next latency hardware round: 540-byte negotiated corridor cell chunks and one shared HTTP connection per Vietmap transport.
- Bump iOS to `0.5.28 (44)` and RPK to `0.6.23 (38)` because both packaged components changed; the full-flow automatic test now requires this RPK pair. Xiaomi wire bytes are unchanged.

## iOS 0.5.15 / RPK 0.6.11 - 2026-09-04

- Restore the conservative stop-and-wait map transfer default after iOS 0.5.14 still stalled at 7/18 application ACKs with `TRANSFER_TIMEOUT` under a two-message window.
- Keep explicit windows 2/4 available for controlled tests, but require real-device evidence before using them in production again.
- Make the CI artifact verifier read the expected version and build from the project metadata instead of accepting a stale hard-coded release.
- Bump only iOS to `0.5.15 (31)`. RPK, map payload limits, UI, GPS, render pipeline, Xiaomi bytes, and application schemas remain unchanged.

## iOS 0.5.14 / RPK 0.6.11 - 2026-09-03

- Retry the same immutable application command once after a one-second ACK timeout, then retain the final three-second timeout and reconnect boundary.
- Keep duplicate map chunks idempotent on the Band and preserve all encoded command bytes.
- Bump only iOS to `0.5.14 (30)`. RPK remains `0.6.11 (26)`.

## iOS 0.5.13 / RPK 0.6.11 - 2026-09-03

- Front-load the latest navigation event so a truncated 1 KiB export still contains the terminal failure.
- Export the last Band transfer terminal, acknowledged/expected message count, maximum ACK time, transfer time, and window without logging payloads, identifiers, or credentials.
- Keep map rendering, UI, GPS behavior, Xiaomi wire bytes, and RPK unchanged while isolating the still-reproducing hardware failure.
- Bump only iOS to `0.5.13 (29)`. RPK remains `0.6.11 (26)`.

## iOS 0.5.12 / RPK 0.6.11 - 2026-09-03

- Keep every map chunk below the 1,024-byte Xiaomi ThirdPartyApp command ceiling after package, fingerprint, and protobuf framing are added; the previous app-envelope-only limit produced commands up to 1,076 bytes and could end as `TRANSFER_TIMEOUT`.
- Restore the application ACK window from four to two to avoid overdriving the real Band while retaining bounded pipelining and the existing atomic publication flow.
- Bump only iOS to `0.5.12 (28)`. RPK remains `0.6.11 (26)`; UI, GPS, route, marker, image payload, Xiaomi authentication, and application message schemas are unchanged.

## iOS 0.5.9 / RPK 0.6.11 - 2026-09-02

- Pair the next Vietmap maneuver and trimmed destination street with the provider distance remaining to that turn, including overlapping instruction intervals observed in hardware logs.
- Refresh the heading-up snapshot after one second of meaningful movement or a 30-degree bearing change, keep only the newest pending refresh, and remove the route-turn ellipse while preserving the fixed lower-centre cursor and accepted destination marker.
- Keep location and Bluetooth active only during an explicit navigation session so locked-screen updates can continue; stop releases the Core Location background activity. A displayed update within five seconds remains a real-device acceptance target.
- Remove the RPK echo/ping screen in favour of a clean iPhone-command waiting state, and keep live guidance visible while a replacement map scene is transferred and published.
- Bump iOS to `0.5.9 (25)` and RPK to `0.6.11 (26)` because both packaged components change. Application-envelope, render/navigation payload, Xiaomi BLE/SPP/authentication, `212×520`, and `8192-byte` contracts remain unchanged.

## iOS 0.5.7 / RPK 0.6.9 - 2026-09-02

- Render heading-up Vietmap snapshots at 2× and downsample once before the existing 16-colour, 212×520, ≤8192-byte admission path; use high-quality interpolation in the iPhone preview.
- Replace the cached triangular Band marker path with the approved dark-green, borderless cursor resource whose tip/notch axis is fixed on the route centreline.
- Move only the off-screen destination chevron from a 6 px to a 2 px visual margin while retaining full curved-mask containment, and widen the transparent street label to x=198.
- Bump iOS to `0.5.7 (23)` and RPK to `0.6.9 (24)` because both packaged components change. Xiaomi BLE/SPP/authentication bytes and the 8192-byte render protocol remain unchanged.

## iOS 0.5.1 / RPK 0.6.0 - 2026-09-01

- Encode the existing 16-color snapshot palette at its native 4-bit indexed PNG depth instead of wasting 8 bits per pixel.
- If every full-detail style still exceeds 8 KiB, retry the already-rendered snapshots with bounded 2×, 4×, then 8× spatial blocks so navigation starts instead of failing with `MAP_PAYLOAD_TOO_LARGE`.
- Bump only iOS to `0.5.1 (17)` because snapshot encoding changes the IPA. RPK remains `0.6.0 (15)`.

## iOS 0.5.0 / RPK 0.6.0 - 2026-09-01

- Keep the road-snapped marker and active route continuous at the exact fractional route match without changing monotonic progress, off-route thresholds, reroute cooldown, or Vietmap Route v4.
- Skip only GPS-indistinguishable completed guidance, use route-tangent heading while stationary, and adopt GPS course after two reliable moving fixes with three-fix fallback and bounded refresh hysteresis.
- Add a curved-safe destination pin and off-screen edge ring, enlarge the green user marker and maneuver arrow, move the HUD inward, and include a Band display calibration screen estimated from the supplied hardware photographs.
- Bump iOS to `0.5.0 (16)` and RPK to `0.6.0 (15)` because both packaged artifacts change. Xiaomi BLE/SPP/authentication bytes remain unchanged.

## iOS 0.4.1 / RPK 0.5.0 - 2026-09-01

- Ignore low-speed or invalid GPS course when requesting the initial route so Vietmap Route v4 is not constrained by a noisy stationary heading.
- Add route-request speed diagnostics and a regression test for reliable heading selection.
- Bump only iOS to `0.4.1 (15)` because only the IPA changes. RPK remains `0.5.0 (14)`.

## iOS 0.4.0 / RPK 0.5.0 - 2026-09-01

- Preserve familiar urban context with dark road hierarchy, buildings, land use, major/secondary labels, and a bounded POI allowlist.
- Prefer PNG8 snapshots up to 5 KiB, use 1 KiB application envelopes and a four-message ACK window to reduce Band transfer round trips.
- Refresh the full map no more often than every 12 seconds unless rerouting, while keeping the latest pending location and updating guidance independently.
- Keep the compact HUD and the larger green directional marker inside Band-safe bounds; render the upcoming route as a flat dark-blue line.
- Bump iOS to `0.4.0 (14)` and RPK to `0.5.0 (14)` because both packaged artifacts changed. Xiaomi BLE/SPP/authentication bytes remain unchanged.

## iOS 0.3.0 / RPK 0.4.0 - 2026-09-01

- Request Vietmap's dark style, normalize retained map layers to a low-entropy dark palette, and draw the route as a flat cyan line without a halo.
- Prefer 16-color indexed PNG snapshots at or below 4 KiB, with the smallest valid candidate up to 8 KiB as a hard fallback.
- Show maneuver, distance, and street from `render.prepare` instead of waiting for map publication.
- Replace the rectangular Band header with the compact B1 full-width fade HUD and replace the dot with eight exact-size M1 directional PNG8 markers.
- Use an application ACK window of two while serializing complete SPP frames on the BLE wire; restore confirmed guidance when a refresh is cancelled or fails.
- Bump iOS to `0.3.0 (13)` and RPK to `0.4.0 (13)` because both packaged artifacts changed. Xiaomi authentication and verified wire bytes remain unchanged.

## 0.2.1 - 2026-08-31

- Fix the buffered `render.ready` timeout remaining active during a slow Band transfer.
- Preserve the exact Band render terminal code in navigation diagnostics and place events before route instructions in exports.
- Bump only iOS to `0.2.1 (12)`; RPK remains `0.3.0 (12)` because Band source is unchanged.

All notable changes are recorded here. The iOS app, RPK, and application-envelope versions are tracked independently in release manifests.

## Unreleased

- Replace the four-color 212×360 route card with a pinned Vietmap SDK 212×520 snapshot, semantic layer reduction, heading-up camera, native route/maneuver overlay, and 16/32-color indexed PNG admission up to 8 KiB.
- Add recent foreground GPS reuse, bounded snapshot refresh, latest-only pending locations, application ACK windows 1/2/4, atomic Band publication, full-screen translucent navigation UI, and expanded redacted timing counters.
- Bump iOS to `0.2.0 (11)` and RPK to `0.3.0 (12)` because both packaged artifacts changed. Xiaomi BLE/SPP/authentication bytes remain unchanged.
- Establish the BlueBand Map foundation design and Linux-first workspace.
- Add the live route-card slice: real Vietmap Route v4 motorcycle routing, foreground GPS progress/reroute, phone-side road-tile rasterization, ≤1,024-byte PNG transfer, and coalesced `nav.update` state for the Band.
- Fix Route v4 responses that contain multiple valid paths by selecting the shortest path, and add an in-app navigation debug export with route-step details.
- Encode the four-color route-card at 2 bits per pixel, clip crossing roads correctly, place the maneuver marker at the instruction endpoint, and export diagnostics as a real text file.
