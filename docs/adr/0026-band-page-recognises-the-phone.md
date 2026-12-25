# 0026 The Band page recognises the phone by any sign (Band 9 fork)

Status: implemented in RPK versionCode 46. On 2026-12-25 the owner reported that it recognised the phone and showed the map; cases 3 and 4 are still open. The Band then left the app, see [ADR 0027](0027-band-display-and-lit-screen.md).

## Context

On 2026-12-25 a full package opened and stayed open on a Band 9 for the first time: firmware 2.3.98, iOS 0.6.0 (48) and the package with versionCode 41, built with toolkit 1.1.4. The page then stayed on "ĐANG CHỜ KẾT NỐI…". The Debug log, newest line last:

```text
15:50:39.789 tx 20/4 launchApp uri=/pages/index
15:50:40.884 rx 20/6 requestPhoneStatus package=dev.lordierclaw.bluebandmap.band
15:50:40.902 tx 20/7 phoneStatus connection=1
15:50:54.812 tx 20/8 phoneMessage count=1
15:51:02.794 tx 20/8 phoneMessage count=10
```

No `rx 20/9` followed, so the page acknowledged none of the ten messages. The exported file was cut after 1,025 bytes again and does not show what happened before the launch.

The page left the waiting screen only when `getReadyState` answered `status: 1`. Until then it dropped every message, and `onopen` did no more than repeat the question. After a lost link the page did not listen at all. The packed page of v41, run against models of the Band's interconnect, reproduces the photo and the log whenever `getReadyState` is missing, silent or answers in another form than documented, and works when it answers as documented.

Others report that the Band 9 differs from Xiaomi's documentation:

- `diagnosis()` is missing on a Band 9 with firmware 2.2.90 ([Gadgetbridge issue 7218](https://codeberg.org/Freeyourgadget/Gadgetbridge/issues/7218)).
- band-remote runs on a Band 9 and was stuck while it waited for `onopen` or `getReadyState`. Its working version sends first and takes the phone's answer as the connection ([source](https://github.com/Re-fanren/band-remote/blob/6e04fcf2f0f4fc99a0c32a867ccb2a6331f33643/band-quickapp/src/common/transport.js)). It also found no code in the second argument of `send`'s `fail`.

This is the most likely cause, not a proven one. The Band could also drop 20/7 or 20/8 itself, which a package cannot repair.

## Decision

The page is connected when the first of these arrives:

1. `onopen`.
2. A valid application message from the phone, acknowledgements included. The message is then handled as usual.
3. `getReadyState` with `status: 1`, as before.

While it waits, it repeats three steps every 2 s: open the channel if `interconnect.instance()` gave none, ask `getReadyState`, and send `system.hello` to the phone. The phone acknowledges every valid message, iOS 0.6.0 (48) included, so an iPhone that is there produces sign 2 even when the Band reports nothing.

When the link is lost, the waiting screen comes back and the page keeps listening. Messages count as a sign again from the next 2 s step on, because the Band may first hand over what it queued before the break.

The handlers are bound once for the life of the page. [Xiaomi's published interconnect](https://github.com/open-vela/frameworks_runtimes_feature/blob/e20440fe7d970609bd3f02e9335b1a85e4fcb148/modules/interconnect_impl.cpp) calls `onopen` from inside its setter when the phone answered early and clears that mark only after the call, so binding again inside the handler could recurse.

The waiting screen shows what the Band passed on, for example `mở 0 · hỏi không có · tin 0 · gửi ok`:

| Word | Meaning |
|---|---|
| `mở` | Number of `onopen` calls |
| `hỏi` | Last answer of `getReadyState`: `…` none yet, `không có` the function is missing, `2` not connected, `lỗi N` failed; an answer in another form is shown as it came, with `?` after it |
| `tin` | Number of messages from the phone, valid or not |
| `gửi` | Last failed send or last `system.hello`: `ok`, or the error code (`1006` not connected, `204` timeout, `?` no code) |
| `đóng`, `lỗi` | Code of the last `onclose` and `onerror` |

`không mở được kênh` replaces the line when there is no channel.

### Package

`apps/band/scripts/build-band9-rpk.sh` repeats the recipe of v41, and the workflow "Band package checks" uploads the result as `band9-rpk-v46`. Before that, `check-band9-rpk.mjs` compares everything but the page with v41 and runs the packed page. Each build signs with a throw-away key, so the iPhone has to trust the new fingerprint once.

The source manifest stays at `0.7.0 (40)`, and the page still reports build 40 to the phone, because iOS 0.6.0 (48) accepts only that pair for its measurements.

## Vectors

The message uses the existing [application envelope](../protocol/application-envelope-v1.md) in the existing 20/9, and its answer the existing 20/8. No Xiaomi wire byte changes.

```json
{"v":1,"id":"b-1000-1","src":"band","type":"message","topic":"system.hello","body":{}}
{"v":1,"id":"b-1000-1","src":"ios","type":"ack"}
```

## Hardware acceptance cases

1. Remove BlueBandMap from the Band, install v46, tap "Reset trusted fingerprint" once and connect. The Band opens BlueBandMap, and within about 3 s "CHỜ LỆNH TỪ IPHONE…" replaces the waiting screen.
2. Tap "Bắt đầu điều hướng". The map appears, and the Debug log has `rx 20/9`.
3. Leave the app open on the Band, tap "Ngắt kết nối" and connect again. The waiting screen appears and goes away without touching the Band.
4. Repeat case 3 by taking the Band out of range and back.

If the waiting screen stays, photograph it and export the Debug log:

- `tin 0 · gửi ok` with `rx 20/9` in the log: the Band sends but does not pass on what the phone says. Look at 20/7 and 20/8, not at the package.
- `tin 0 · gửi ok` without `rx 20/9`: the Band accepted the message but did not send it, or the phone was not connected.
- `gửi 1006` or `gửi 204`: the Band considers the phone absent although it received 20/7.
- `tin` above 0: messages arrive, but not as valid application messages, or they stopped before the last loss of the link.
- `không mở được kênh`: the Band gave no channel.

## Unknowns

- Which of the signs a Band 9 with firmware 2.3.98 gives.
- Whether the Band repeats `onopen` when the phone comes back.
- Whether the Band ever starts a new page before it destroys the old one, for example on 20/4 while the app is open. The old page would then clear the handlers of the new one, because both share the channel, and the new page would hear nothing until the app is closed and opened again.
