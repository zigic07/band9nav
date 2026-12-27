# Band display v1

Topics of the [application envelope](application-envelope-v1.md) for the display of the Band 9 fork, from iOS 0.6.0 (50) and RPK versionCode 47 on. The reasons are in [ADR 0027](../adr/0027-band-display-and-lit-screen.md) and [ADR 0028](../adr/0028-band-display-without-a-route.md). No Xiaomi wire byte changes.

Every part is optional. A page up to version 46 acknowledges the messages and ignores what is new in them. The iPhone sends the new parts only to a page that announced `hud: 1`, and never in automatic tests.

## `system.hello`, Band to iPhone

| Field | Meaning |
|---|---|
| `hud` | `1`: the page draws `hud` and understands `nav.stop` |
| `build` | versionCode of the package |
| `page` | Another one than before means that the app on the Band started again and has no picture |
| `hidden` | `true` while the Band shows something else |

The page sends it when it finds the phone, when it is left, when it is shown again and when the phone asks. Until one is acknowledged it repeats it every 3 s, five times at most. Pages up to version 46 send an empty body, and only while they wait for the phone.

## `nav.update`, iPhone to Band

The body is that of the [route card](route-card-v1.md) with one more object, `hud`:

| Field | Values | Without it, or with another value |
|---|---|---|
| `view` | `map`, `text` | `map` |
| `screen` | `on` keeps the screen lit, `auto` leaves it to the Band | `on` |
| `size` | 56…86, diameter of both signs in pixels of the map view | 80 |
| `speed` | 0…299 km/h, or `-1` for `--` | no speed |
| `limit` | 1…299 km/h | no limit |
| `over` | `true` turns the speed red | blue |
| `road` | `true` for the limit of the road, red ring | grey ring, the rider's own limit |
| `trip` | Text of at most 48 bytes, such as `7 phút · 2,4 km` | nothing |
| `buzz` | `{"id":n,"pattern":"ll"}`, 1…6 vibrations, `s` short and `l` long | no vibration |
| `notice` | `{"text":"…","warn":true}`, text of at most 48 bytes | nothing |
| `free`, `large`, `color` | Guidance without a turn, larger letters, `#rrggbb` | turn, normal, white |

From iOS 0.6.0 (51) on the iPhone sends `road`, unless the owner chose a grey ring, and `free` for the display without a route. It does not send `notice`, `large` and `color` yet.

With `free`, `street` says "Không dẫn đường", `destinationMode` is `hidden`, and `view` stays `text` until the Band has confirmed a picture.

Without `hud`, the page takes only an update for the picture that it shows. With `hud`, it shows the guidance of any scene, so the rider is guided before the first picture arrives. Marker and destination still need the right picture. `seq` must grow within a scene.

The same `buzz` can arrive more than once. The page plays each `id` once.

## `nav.status`, iPhone to Band

| Field | Meaning |
|---|---|
| `status` | `locating` begins a ride and covers whatever the page shows. `gpsLow` says why there is still no guidance. Other values show nothing |
| `buzz` | As above, for "Rung thử" |
| `hello` | `true` asks for a new `system.hello` |

An arrival stays on the screen until the next ride. The iPhone does not send `locating` once it has sent guidance.

## `nav.stop`, iPhone to Band

Empty body. The page covers map and guidance with "ĐÃ DỪNG DẪN ĐƯỜNG" and lets the Band turn its screen off after 15 s.

The next `nav.update` or `render.prepare` takes the cover away, as it does after a lost link. The page then deletes the picture that it had, unless the update is for that picture. It does the same after an arrival when the scene is another one, and whenever a scene `nav-…` begins: that is a ride without a picture yet.

## How long the screen stays lit

The page counts down and asks the Band to keep the screen on while time is left:

| After | Time left |
|---|---|
| Start of the page | 120 s |
| `nav.update`, `render.prepare`, `nav.status` with a known status | 300 s |
| `nav.update` with status `arrived` | 30 s |
| `nav.stop` | 15 s |
| `nav.update` with `screen` `auto` | 0 s |

## Examples

`apps/band/test/fixtures/hud-update.json` holds one complete `nav.update`. The test of the page and the test of the iPhone app both check it.

```json
{"v":1,"id":"b-1000-1","src":"band","type":"message","topic":"system.hello","body":{"hud":1,"build":47,"page":"mjm9x1c2"}}
{"v":1,"id":"i-1","src":"ios","type":"message","topic":"nav.status","body":{"status":"locating","hello":true}}
{"v":1,"id":"i-2","src":"ios","type":"message","topic":"nav.stop","body":{}}
```
