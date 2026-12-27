# 0028 Map and speed on the Band without a route (Band 9 fork)

Status: implemented in iOS 0.6.0 (51), hardware acceptance pending. Extends [ADR 0027](0027-band-display-and-lit-screen.md) and [ADR 0013](0013-background-navigation-session.md).

## Context

The owner's other navigation app shows map, speed and limit on the Band also while no destination is set, behind a switch. They want the same here. RPK 47 already draws guidance with `free: true`, so the package does not change.

## Decision

"HUD khi không dẫn đường" on the tab "Đồng hồ" turns it on. It is off by default, because it keeps GPS, Bluetooth and the Band's screen busy.

**When it runs.** It starts when the switch is on, the Band is connected, its page has announced `hud: 1`, the iPhone app is open and nothing else uses the display. iOS starts no GPS from the background, but once started it goes on while the iPhone is locked, with the background session of ADR 0013. It ends with the switch, with the link, and when a ride begins. A ride takes over without `nav.stop`, so the Band does not go dark in between. After a ride it returns 5 s after a stop and 30 s after an arrival, so that the last words can be read. An automatic test keeps it away.

**What the Band shows.** Map, clock, speed and limit as in a ride, "Không dẫn đường" instead of a street, and neither turn nor destination. Until the first map has arrived the guidance says `view: text`; otherwise the page would say that it loads a map. Speed warnings and their vibration work as in a ride.

**The map.** It is asked for like in a ride, with the moving map where the page has it, and has no line. The course of a rider who moves at 1 m/s or more turns it. A standing rider does not, and the wandering of the GPS by a few metres asks for no new picture.

**The screen.** After 10 minutes within 30 m the iPhone leaves the screen to the Band (`screen: auto`). It is lit again when the rider moves on.

## Consequences

Nothing new leaves the iPhone: the pictures come from the same provider as in a ride, for the present place.

The place of a ride is never touched: `navigationState` stays `idle`, and the ride log names these events `free.start` and `free.failed`.

## Hardware acceptance cases

Use iOS 0.6.0 (51) and RPK 47.

1. Connect, turn the switch on and wait outdoors. The Band shows the map within about 15 s, speed and limit, and "Không dẫn đường".
2. Lock the iPhone and ride. Map and speed go on.
3. Start a ride. The Band changes to the guidance without going dark. Stop it: after about 5 s the free display is back.
4. Turn the switch off. The Band shows "ĐÃ DỪNG DẪN ĐƯỜNG" and may turn its screen off.
5. Note the battery of the Band and of the iPhone before and after 30 minutes.

## Unknowns

- How much battery it costs on both sides.
- Whether "ĐÃ DỪNG DẪN ĐƯỜNG" is understood when nothing was guided. Another text needs another package.
