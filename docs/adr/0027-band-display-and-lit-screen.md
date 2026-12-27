# 0027 The Band stays lit and shows speed, limit and warnings (Band 9 fork)

Status: implemented in iOS 0.6.0 (50) and RPK versionCode 47, hardware acceptance pending. Amended by [ADR 0028](0028-band-display-without-a-route.md) and [ADR 0029](0029-interactive-map-and-route-choice.md).

First hardware result, 2026-12-26: version 47 opened on the Band after one "Kích hoạt app trên vòng", showed the map and vibrated. The rides were shorter than 3 minutes and the Band's own display time was about 30 minutes, so they do not show whether the page keeps the screen lit.

## Context

On 2026-12-25 the owner reported that the package with versionCode 46 recognised the phone and showed the map on a Band 9 with firmware 2.3.98. The map did not stay: after a while the Band showed its watch face again, and only "Mở app trên vòng" brought the app back.

The page never asked for a lit screen. By default a Band 9 [turns its screen off after 5 s](https://www.mi.com/uk/support/faq/details/KA-231124/), and afterwards it returns to the watch face. [Navil](https://github.com/muliaabdi/navil), a navigation app for the same Band and firmware, calls `setKeepScreenOn` and describes its screen as always on. This is the most likely cause, not a proven one.

The owner also asked for the display that they know from their other navigation app: clock on top, a large limit and speed at the left, the next turn at the bottom, and vibrations before turns and above the limit.

## Decision

The messages are in [Band display v1](../protocol/band-display-v1.md).

### Screen

The page calls `system.brightness.setKeepScreenOn` from its start on, repeats the call every minute and gives the screen back when its time is over. Guidance gives it 5 minutes each time, so a lost iPhone cannot keep the Band lit for ever. "Màn hình vòng luôn sáng" turns it off for guidance.

### Opening the app again

The iPhone opens the app again during navigation when the page said that it was left and does not come back within 8 s, or when it has not answered for 12 s. It tries three times, 20 s apart. If the rider leaves the app again within a minute after it came back, that is their wish, and the app stays closed.

A new page has another number in `system.hello`. It has no picture, so the iPhone drops what was on its way and sends the guidance at once and the map again. Pages up to version 46 have no number. For them a 20/6 more than 20 s after the previous one counts as a new page.

The answer to 20/6 needs the trusted fingerprint, and the Keychain item cannot be read while the iPhone is locked. The iPhone app therefore remembers the fingerprint from the first time it reads it until it ends or the owner resets the fingerprint. The item itself stays as protected as before.

### Speed and warnings

- The speed comes from the GPS, plus a correction that the owner sets and that applies only while moving. It is `--` when there has been no fix for 5 s, and the page itself takes it away after 8 s without an update. The location client reports every fix instead of one per metre, or the Band would show the last speed while the rider stands still. A picture is not sent again for the same place.
- The limit is the owner's own, 50 km/h by default. The app does not know the limit of the road, so build 50 drew a grey ring around it, not a red one like a traffic sign. From build 51 on the ring is red, as the owner asked, and the settings say that the number is their own.
- iOS gives a bike that stands no speed at all. From build 51 on a phone that stays within 8 m for 5 s shows 0, and one fix without a speed no longer blanks the number.
- The speed turns red at limit plus tolerance (5 km/h by default) and blue again more than 2 km/h below that, so with 50 and 5 it is red from 55 and blue from 52. After 3 s above it the Band vibrates three times, once per excess and at most every 30 s.
- The Band vibrates twice at 200 m before a turn, or at the distance the owner sets. A new route to the same turn does not repeat it.
- A turn is known by its number among the instructions. The provider sometimes gives several of them the same place on the line; build 50 took two such turns for one and did not announce the second.
- An instruction that only names another street ahead is no turn. Screen and vibration skip it and give the distance to the next real one.
- The iPhone repeats a vibration until the Band has acknowledged it, for 10 s at most. Later it would no longer belong to what happens on the road. A speed warning waits while the one for a turn is on its way.

### Position on the route

Turns can only be announced in time if the iPhone knows where on the route the rider is. Where a route uses a road twice, such as before and after a U-turn, both directions are equally near. The position therefore never goes back and prefers the part just ahead: 10 m further along the route count like 1 m further away from it. After three fixes more than 40 m from the route it also accepts any later part, before the iPhone asks for a new route.

Near a corner the road before it and the one after it are equally near too, and a rider who waits there is often some metres beside the line of the route. The direction of the ride tells them apart: a later part of the route that turns away from it by a right angle counts 15 m further away, one that leads back 30 m. Only the difference to the part the rider is on counts, so the direction holds the position back but never moves it forward. A rider who leaves a yard also points along the road after the corner. The way to a later part leads over the ones between, so what holds the position back at one part also counts for those behind it. A part shorter than 10 m counts there only in proportion, because it may be a kink in the line.

The direction comes from fixes of 1 m/s and more. Below 3 m/s it is the mean of the last ones, so that one wrong course in a jam does no harm. It stays while the rider waits, and is forgotten after 25 m without a new one.

Below 1 m/s the position stays until the GPS has moved 25 m from the last fix that was used. Otherwise its noise could move the position past a corner and show the turn after it. A rider who stands at the start of a route is at its beginning, also when the yard lies nearer to another part of it.

These numbers come from a simulation, not from the road. With 5 m of GPS noise, a rider who waited 15 m before a corner and 8 m beside the line lost the turn in half of the runs without the direction, and in 2 to 3 of 100 with it. A rider who left a yard 20 m beside the road, 15 m before a turn, lost it in up to 7 of 100. With 8 m of noise, up to 9 of 100 rides showed a turn for more than 25 m after it.

Two turns close together remain difficult. If the course lagged 1 s behind the position, the second turn was never shown in up to 2 of 100 rides when it came 20 m after the first, and in up to 14 of 100 at 15 m. With a lag of 2 s it was 8 and 31. A rider who makes a U-turn 100 m or more before the one of the route still sees the old one for up to 45 m.

A new route is asked for only 20 m from where the last one began. Otherwise a rider beside the road, for example in a car park, would get one after the other at a standstill.

### Map

The owner chooses a dark map, a light one, or light from 6 to 18 h. The first trial started with the dark one, which needs less power; from build 51 on the light one is the default. The text view covers the map, so no pictures are sent then. The colours of the light map are chosen so that all 16 survive the rounding of the encoder.

The arrow to a destination outside the map keeps its direction but stays clear of clock, signs, marker and panel. A street name that is too long loses "Đường" (street) first, then gets smaller letters, and ends in dots only when it still does not fit.

### Stopping

`nav.stop` ends the display whenever navigation ends without arriving. Until now the last picture stayed on the Band and looked like the present place. For the same reason the page drops a picture from before a stop, an arrival or a lost link when guidance begins again, unless that guidance belongs to it.

The Band can miss the end of a ride: an automatic test sends no stop, and a stop or an arrival can get lost with the link. The first status of a ride, `locating`, therefore covers whatever the page shows, and guidance that has no picture yet removes the picture of another ride. The iPhone sends an arrival up to three times, because nothing follows it.

A streamed map moves on from the picture under it, maybe for kilometres. When its pieces are lost with the link, the page drops that picture too.

Stopping while a map was on its way left the link reserved for the cancelled transfer, and the next navigation got no map. The next one now waits for the end of the cancelled one and resets it on the Band.

### Packages

`system.brightness` and `system.vibrator` are new in the manifest. [Xiaomi lists `vibrate` for the Band 9](https://iot.mi.com/vela/quickapp/en/features/system/vibrator.html). Its page about [`setKeepScreenOn`](https://iot.mi.com/vela/quickapp/en/features/system/brightness.html) names no devices, but other apps for the Band 9 use it, Navil and [wrist-navigation](https://github.com/Azure-Sora/wrist-navigation) among them. No package of this project has used either on a Band. The workflow therefore builds two packages with the same key: version 47, and version 48 as a spare without the two functions. The spare can be installed over the main one without a new fingerprint.

Version 46 stays usable with iOS 0.6.0 (50) in its old layout.

## Hardware acceptance cases

Use iOS 0.6.0 (50) and RPK 47. Note the battery of the Band before and after.

1. Connect. The Band opens BlueBandMap and shows "CHỜ LỆNH TỪ IPHONE…" within about 3 s.
2. Tap both buttons under "Rung thử" on the tab "Đồng hồ". The Band vibrates twice, then three times.
3. Set the display time of the Band itself to something short, such as 10 s. Start navigation outdoors and leave the Band alone for 5 minutes. The screen stays lit, the clock goes on and the speed is 0. Indoors the speed may be "--", or the Band only says that GPS is weak.
4. Set the limit to 5 km/h and the tolerance to 0, and walk. The speed turns red, and after 3 s the Band vibrates three times, once. Below 3 km/h it turns blue.
5. Walk or ride towards a turn. The Band vibrates twice at the chosen distance, once per turn. Note also whether it announces both of two turns within 25 m.
6. Leave the app on the Band. It opens again within about 15 s, with guidance at once and the map later. Leave it again within a minute: it stays closed.
7. Lock the iPhone and repeat case 6 after more than a minute.
8. Tap stop on the iPhone. The Band shows "ĐÃ DỪNG DẪN ĐƯỜNG" and turns its screen off by itself.
9. Stop while a map is on its way and start again. The new navigation gets its map.
10. During navigation, change to the light map, to the text view and back. The Band follows within a few seconds.
11. Ride for 30 minutes with a lit screen and note the battery.
12. Only if the Band does not open version 47, also after "Kích hoạt app trên vòng" ([ADR 0025](0025-android-visit-before-launch.md)): install the spare over it, without resetting the fingerprint. It opens, without lit screen and vibration.

Never read the iPhone or tap anything while riding.

## Unknowns

- Whether firmware 2.3.98 follows `setKeepScreenOn`, also when a palm covers the screen.
- Whether the Band ends the page when it is left, and whether the page can still say so.
- How different `long` and `short` vibrations feel.
- How much battery a lit screen costs.
- How far the course of the iPhone lags behind its position in a turn.
- Whether 20/4 brings an app to the front that the Band kept running.
- After a change from the text view to the map, the last picture may show for a few seconds until the new one arrives.
