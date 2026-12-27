# 0029 An interactive map and a choice of routes on the iPhone (Band 9 fork)

Status: implemented in iOS 0.6.0 (51), hardware acceptance pending. Amends [ADR 0011](0011-vietmap-sdk-snapshot-route-map.md), which had left panning and zooming for later.

## Context

After the first ride with RPK 47 the owner asked for the arrangement of their other navigation app: a map on the iPhone, a search on it, routes to choose from and the Band's screen as a picture. The iPhone app had one long page with a small still picture of the Band's map.

The record of that day also showed that the Band had its map only for the first ride. "Kiểu hiển thị" stood on "Chữ" afterwards, and nothing on the main page said so.

## Decision

### Three tabs

"Đồng hồ" shows the link, the Band's present screen and the display settings. "Dẫn đường" is the map. "Cài đặt" holds vehicle, limit, turns, keys, help and the logs. During a ride every tab can stop it, and the map says when the Band shows the text view.

The picture of the Band is drawn by the iPhone from the last guidance that the Band acknowledged and from the map it confirmed. It is no copy of the Band's screen. `BandFace` follows the layout in `apps/band/src/pages/index/index.ux`; a change there belongs in both.

### The large map

It is the `MGLMapView` of the library that already draws the Band's pictures. No dependency is added.

- **One GPS.** The map gets places from the app's own location client through `FedLocationManager`. The manager of the library would stop the updates of a locked iPhone, and with them the guidance.
- **Only in front.** The library draws with OpenGL ES, and iOS ends an app that draws in the background. The map is created and changed only while its tab is open and the app is active.
- **If OpenGL is gone.** Apple has deprecated it, and a later iOS may end the app when the map opens. A flag is written before the map is created and removed after it has been drawn, after 20 s or when the tab is left. If the app starts with the flag set, it does not open the map by itself. Search, routes and the Band work without it.
- **The key** is part of the style's address. The address is never logged or shown, and an error is shown only by its number.
- **Colours.** The provider's style is dark. The light map is that style with the light colours of ADR 0027. Going back to dark loads the style again.
- **Lines** are sources and layers with the prefix `bb-`, below the first layer with names. They are looked up by name, because adding one twice ends the app and a style that was loaded again has none.
- **Where it looks.** It follows the rider, and turns with the course during a ride. A finger on the map ends that. During a ride it returns by itself after 15 s.

### Choice of a route

Route v4 is asked with `alternative=true` and answers with up to three routes. The app shows distance and, where the provider gives one, the travel time, and picks the shortest first. Motorcycle and car are offered; the provider has no routes for walking or cycling.

The ride begins on the picked route without asking again if the choice is less than 5 minutes old, the rider is within 40 m of where it was made and does not move away from its first road. Otherwise a new one is requested.

After a missed turn the shortest new route could lead back to a road the rider did not want. The app takes the one that keeps most of the rest of the picked route, if it keeps at least half of it and is not longer than the shortest by more than a quarter, or by 1 km on a short way.

### Settings

The Band's map is light by default, as the owner asked, and the ring around the limit is red. Settings saved by an earlier build get map view and light map once. A later choice stays.

The limit is still the number that the owner types. The provider's documented routes carry no limits and no cameras.

## Consequences

- The iPhone loads map tiles for its own screen too. They come from the same provider and count against the same key.
- Three routes are a larger answer: up to 512 KiB is accepted instead of 256 KiB.
- "iOS checks" draws every screen on a simulator and keeps the pictures with its artifacts. It also checks the order of the layers with the real library and a style from a file.

## Hardware acceptance cases

Use iOS 0.6.0 (51) and RPK 47.

1. Open "Dẫn đường". The map appears within some seconds and shows the present place.
2. Search a place and pick it. Up to three routes appear, on the map and as cards. A tap on either picks a route.
3. Start. The map turns with the course, and the picture under "Đồng hồ" agrees with the Band.
4. Move the map with a finger. It stays, and returns to the rider after 15 s.
5. Lock the iPhone for a minute during a ride. The guidance on the Band goes on, and the map is right when the iPhone is opened again.
6. Change to "Chữ" and back. The panel under the map says what the Band shows.
7. Miss a turn. The new route stays near the picked one.

Never read the iPhone or tap anything while riding.

## Unknowns

- Whether the OpenGL map runs well on iOS 27; it has been drawn on simulators only.
- How warm the iPhone gets and how much battery the large map costs.
- How often the provider offers more than one route in the owner's town.
