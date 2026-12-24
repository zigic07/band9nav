# 0024 Phone opens the Band app (Band 9 fork)

Status: implemented, hardware acceptance pending.

## Context

On a Xiaomi Smart Band 9 paired with an iPhone, quick apps installed through AstroBox do not appear in the Band's app list. On 2026-12-19 the user installed RPK 0.7.0, a minimal test RPK and a third-party Band 9 app. AstroBox reported all three as installed, and another companion app listed them as present on the Band (firmware 2.3.98), but none had a launcher icon. That companion's own note says Xiaomi watches paired with an iPhone hide its icon and that it opens its app itself. Without a launcher the user cannot start BlueBandMap, so the 20/6 handshake never happens.

## Decision

After the device proof, the phone opens the app on the Band:

1. Send 20/0 without a body (`Rpk` app list request).
2. Read the answer `Command.rpk(22) → Rpk.rpkList(1) → repeated RpkInfoList(1) {id(1) string, sha(2) bytes, name(5) string}`. Select the entry whose id equals the expected package.
3. Send 20/4 `Command.rpk(22) → Rpk.rpkLaunch(6) → RpkLaunch {app(1): RpkInfoList {id(1), sha(2)}, wearPackage(2): id}`.
4. The Band answers with the existing 20/6 status request. The trust check, 20/7 status and 20/8 and 20/9 messages are unchanged.

`BandSession.launchApplication()` returns `launched`, `notInstalled` or `noAnswer` (5 s). After learning the app identity once on a connection (from 20/0 or an accepted 20/6), subsequent calls on that same connection send 20/4 directly without repeating 20/0; disconnect clears the cached identity. The app calls it right after a connection, from the "Mở app trên vòng" button (kept available throughout the connected session so a closed Band app can be reopened), and before "Bắt đầu điều hướng" (proceeding immediately if 20/6 already completed earlier in the session, since the Band ignores 20/4 when the app is already open and restarts it when closed). No existing byte sequence changes.

The source is Gadgetbridge (`GBProtobufGenerator/src/main/proto/xiaomi/wear_thirdparty_app.proto`, `XiaomiRpkService.buildLaunchCommand`, `CMD_RPK_LIST = 0`, `CMD_RPK_LAUNCH = 4`). It is consistent with the fields this repository already verified: 20/6 carries `Rpk` field 5, 20/7 field 8, 20/8 and 20/9 field 9, and the identity is `{1: package, 2: fingerprint}`.

## Vectors

The vectors below are literal and were checked with a separate protobuf encoder. Package `demo`, sha `01020304`:

- List request: `08141000`
- Launch: `08141004b20116 3214 0a0c0a0464656d6f120401020304 120464656d6f`
- List answer with one valid entry and one entry without sha: `08141000b20121 0a1f 0a14 0a0464656d6f 120401020304 1801 2a0444656d6f 0a07 0a056f74686572`

## Hardware acceptance cases

1. Connect with BlueBandMap closed on the Band. The Band opens it within 5 s, and the phone shows "Đã xác thực".
2. Close the app on the Band, then tap "Mở app trên vòng". The app opens again.
3. Tap "Bắt đầu điều hướng" while the Band app is closed. The app opens and navigation starts.
4. Remove the RPK from the Band and connect. The phone reports that BlueBandMap is not installed and sends no launch command.
5. While connected, Mi Fitness and AstroBox stay closed. Confirm that the launch does not end the authenticated session.

Unknowns: whether the Band accepts a launch while another quick app is in the foreground, and whether the Band ever answers 20/0 with a non-zero status. A missing answer is reported as `noAnswer`. It does not end the session.
