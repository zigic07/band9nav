# 0025 One Android sign-in to activate the Band app (Band 9 fork)

Status: implemented, hardware acceptance pending. One log shows the Band opening the app (see "First hardware log"); that the identity was the cause is not proven on our Band.

## Context

On a Band 9 with firmware 2.3.98 the launch from ADR 0024 does not open BlueBandMap. The Band lists the app in its 20/0 answer and reacts to 20/4, but it returns to the watch face or shows another installed app (G Navigation), and BlueBandMap never reports back with 20/6. Build 46 did not record type 20 packets, so a 20/6 from another app may have gone unseen. The original RPK and four builds with other toolkit settings behaved the same.

Each sign-in tells the Band what kind of phone it talks to: `CompanionDevice.device_type`, the first field of the encrypted device information in 1/27. This app always sends 1 (iOS). Two other projects report that the value matters:

- Navil is another navigation app for the Band 9 with an iPhone version. Its source says that firmware 2.3.98 does not open an app installed by an "iOS" phone until it has seen one Android session. It signs in as Android once, holds that session for 3 s, signs in as iOS again, waits 1 s and sends 20/4 ([`revealBandApp()`](https://github.com/muliaabdi/navil/blob/42e63a63510203b3515c914e456f243f397c4a04/ios/Services/MiBandBLEManager.swift)). It also notes that the Band does not answer 20/0 while the phone identifies as Android, and that it drops the link when the phone pairs as Android. These are its author's comments. Its own list of open items still has the test on a device ([`gap.md`](https://github.com/muliaabdi/navil/blob/42e63a63510203b3515c914e456f243f397c4a04/gap.md)).
- AstroBox on iOS has an "Android disguise mode" for devices that hide quick apps from an iPhone, with the Xiaomi Watch S4 as its example. It is meant to be switched on briefly to unlock them ([notes](https://github.com/AstralSightStudios/AstroBoxSkills/blob/618c07cbd7eea14659597980dca5606e0d7b5041/astrobox-support/references/06-others.md)). The app tells its users that the device cuts the link right after binding in this mode ([`iosFakeAndroidModeEnableAlertContent`](https://github.com/AstralSightStudios/AstroBox-Public/blob/fe4fde2afefaf1f55c9431a3ef3888802392a465/src/i18n/zh_HK.json)). Neither text mentions the Band 9.

One observation is unexplained: G Navigation opens its own app on the same Band from the same iPhone, and we do not know which identity it uses.

## Decision

Add the button "Kích hoạt app trên vòng". It runs only when the owner taps it:

1. Close the current session.
2. Connect and sign in with `device_type = 0`. Send 20/0, 2/1 and 2/2 like Navil, without waiting for answers. Stay 3 s, or until the link ends; a question that cannot be sent does not shorten the stay. A Band that hangs up or stays silent after 1/27 was sent and before it is answered also counts as visited. What the Band answers (`confirm_result` or `error_code`) goes to the log and does not end the visit, because Navil does not look at it either.
3. Connect as usual with `device_type = 1` and read the device proof. Try this twice, so that an Android sign-in is not the last one the Band saw.
4. Wait 1 s, open BlueBandMap as in ADR 0024 and wait up to 8 s for its 20/6.

Every connection attempt in this sequence is limited to 20 s, because CoreBluetooth waits for an absent Band without end. If the Android sign-in fails, the app still returns as an iPhone and opens BlueBandMap, then reports that the activation did not take place, unless BlueBandMap answers. "Ngắt kết nối" cancels the sequence and leaves the Band disconnected; the next connection signs in as iOS.

It is not automatic, because its effect on the pairing with Mi Fitness is unknown.

An ordinary connection sends the same bytes as before, with one addition: a 20/6 that arrives while the device proof is still being read is now answered with the usual 20/7 right after it. The Band sends that 20/6 at connect time when BlueBandMap is already open, and may not repeat it. The visit changes one plaintext byte of 1/27.

## Vectors

The vectors are literal and were computed with a separate Python implementation of the key derivation, AES-CCM and the protobuf fields. AuthKey `000102…0f`, phone nonce `202122…2f`, Band nonce `303132…3f`, API level 17, phone name `BlueBandMap iPhone`, region `US`:

- 1/27 as iOS: `0801101b1a5082024d0a203066f286877f7d2f104dfd1423a2d34cf79dd10a05d4c5074ab43507b1960f3312290bdae9f4675834b1a7d7ec3fbf815e32e0298ee9abdbc4e172a98eda7b752ce86b4cedbdbf7d911beb`
- 1/27 as Android: `0801101b1a5082024d0a203066f286877f7d2f104dfd1423a2d34cf79dd10a05d4c5074ab43507b1960f3312290bdbe9f4675834b1a7d7ec3fbf815e32e0298ee9abdbc4e172a98eda7b752ce86b4cedbdbf5cc4b3f0`

They differ in the encrypted first field (`0bda` and `0bdb`) and in the CCM tag.

## Hardware acceptance cases

Export the Debug log after each case. Its "bandLog" lines show the sign-ins and every step below.

1. Connect normally, without activating. The session works as with iOS 0.6.0 (46), and no line of the log says `identity=android`.
2. Tap "Mở app trên vòng" before the first activation. Note what the Band shows; this is the comparison for case 3.
3. Leave any open app on the Band, so that it shows the watch face. Tap "Kích hoạt app trên vòng". The log shows a `visit` line, then `signIn identity=iOS result=ok`, then `tx 20/4` with `uri=/pages/index`. BlueBandMap opens and stays open, `rx 20/6` names its package, and the phone shows "Đã xác thực".
4. Close the app on the Band, disconnect, connect again and tap "Mở app trên vòng" without activating. The app opens.
5. Restart the Band and repeat case 4.
6. Tap "Ngắt kết nối" while the activation runs. The phone stays disconnected, and the next connection signs in as iOS.
7. Disconnect and open Mi Fitness. It still syncs with the Band without pairing again.
8. Tap "Kích hoạt app trên vòng" and take the Band out of range at once. The phone gives up after about a minute and says "Chưa nối lại được với vòng sau khi kích hoạt". With the Band back in range, "Kết nối" works.
9. Leave BlueBandMap open on the Band, tap "Ngắt kết nối" and connect again. The phone shows "Đã xác thực".

If case 3 fails, read the log in this order:

1. No `tx 20/4` after the `visit` line: BlueBandMap was not opened again. The lines written after the `visit` line give the reason: `launch`, `link result=lost`, `refused 20/6 reason=fingerprintMismatch`, or a failed `signIn`, `deviceProof`, 20/0 or 20/4. With `launch result=noAnswer`, an `rx 20/0 appList status=N` next to it means that the Band refused to list its apps.
2. `rx 1/26` or `rx 1/27`: another app on the iPhone, such as Mi Fitness, signed in over this session. Close it completely and repeat the case.
3. `rx 20/6` with another package after the `tx 20/4` that follows the `visit` line: the Band opened that app instead. Only before that `tx 20/4`: that app was already open on the Band, so the log does not tell what the launch did. Close it on the Band and repeat the case.

Then the Android lines tell what the case proves:

- Unless the log says `confirm=false` or `errorCode`: `confirm=true`, or `answered=` with at least one packet type in the `visit` line, means that the Band accepted the Android sign-in, so the identity is probably not the cause.
- `result=ok` without `confirm` and with `answered=none`, or a `signIn` line with `reason=linkLost` while the Band was near, or with `reason=unanswered`: the Band received the identity but did not say whether it accepts it. This is weak evidence only. Compare it with the `identity=iOS` line of the same log.
- `confirm=false`, `errorCode`, or `result=failed` with another reason: the Band did not take the Android identity, so the case proves nothing about it. `unreachable` means that no Bluetooth link was ready within 20 s, because the Band was out of range or its services did not answer; `timeout` means that the Band did not answer before the identity was sent, for example because another app held its session.

## First hardware log

2026-12-25, firmware 2.3.98, iOS 0.6.0 (47) and the interconnect probe of `band-checks.yml` (versionCode 42) in place of the full RPK. After `signIn identity=iOS result=ok confirm=true` the Band listed the app, the phone sent `tx 20/4` with `uri=/pages/index`, and 0.8 s later `rx 20/6` named BlueBandMap. The app sends that packet when it starts, and no earlier build ever received one from it, so the launch opened the app.

The exported file was cut after 1,025 bytes, before the lines that would show a visit or an earlier launch. It therefore does not tell whether the visit, the changed field 2 or the RPK made the difference, and it cannot tell whether the app stayed open. No acceptance case is closed by it.

The next log, of the same day with iOS 0.6.0 (48) and the full RPK (41), is in [ADR 0026](0026-band-page-recognises-the-phone.md): the app opened 1.1 s after `tx 20/4` and stayed open. Its cut file does not show whether a visit came before.

## Unknowns

- Whether one visit lasts until the next RPK install, the next restart or longer (cases 4 and 5).
- Whether Mi Fitness is affected (case 7).
- Whether this Band drops the link during the visit.
