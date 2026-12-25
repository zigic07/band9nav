# ThirdPartyApp bridge

The authenticated Xiaomi command envelope uses type `20` and body field `22`.

- Subtype `0`: installed app list. The request has no body. The answer's body field `1` holds one field `1` per app: identity fields `1` and `2`, version code `3` and name `5`.
- Subtype `4`: open an app. Body field `6` contains the identity in field `1` and the page path `/pages/index` in field `2`; see [ADR 0024](../adr/0024-phone-launches-band-app.md).
- Subtype `6`: RPK status request. Body field `5` contains basic identity.
- Subtype `7`: phone status reply. Body field `8` contains identity and status `1` connected or `2` disconnected.
- Subtype `8`: phone-to-wear message. Body field `9` contains identity field `1` and content field `2`.
- Subtype `9`: wear-to-phone message with the same identity/content shape.

Basic identity contains UTF-8 package field `1` and non-empty fingerprint bytes field `2`. The only accepted package is `dev.lordierclaw.bluebandmap.band`. Content is an application-envelope-v1 UTF-8 JSON document.

Package pinning routes the expected app. The full fingerprint is then enrolled or checked according to [TOFU policy](../security/threat-model.md).

## Debug log

The iPhone app writes one line per sign-in, per type 20 packet and per lost link to its Debug log. It keeps the latest 200 lines. "Export debug log" lists them under `bandLog`, newest first and near the top, because copies of the exported file have arrived with only the first 1,025 bytes. The last one had been downloaded from Zalo Web, so send a `.zip` of the file. In the order in which they were written:

```text
signIn identity=iOS result=ok confirm=true
tx 20/0 appList
rx 20/0 appList apps=2
rx 20/0 app package=dev.lordierclaw.bluebandmap.band version=40 shaBytes=32
rx 20/0 app package=com.example.other version=3 shaBytes=32
tx 20/4 launchApp package=dev.lordierclaw.bluebandmap.band uri=/pages/index shaBytes=32
rx 20/6 requestPhoneStatus package=com.example.other shaBytes=32
refused 20/6 reason=unexpectedPackage requestPhoneStatus package=com.example.other shaBytes=32
link result=lost
```

A `signIn` line ends with what the Band answered to 1/27, if anything: `confirm=true`, `confirm=false` or `errorCode=N`. The app goes on in all three cases, as it always has. `deviceProof result=failed` gives the reason when the Band accepted the sign-in but its details could not be read. `visit` belongs to [ADR 0025](../adr/0025-android-visit-before-launch.md), and its `answered` lists the packet types that the Band answered as Android. A `launch` line tells why no 20/4 was sent: `noAnswer` (the Band gave no list within 5 s or refused it with a `status`), `notInstalled`, or `failed reason=disconnected` (the connection ended first). `rx 1/26` or `rx 1/27` means that another app on the iPhone is signing in; its contents are never recorded. Just before a `signIn` line, `rx 1/26` also means that the answer in that line may belong to the other app. `link result=lost` means that a working connection ended without the owner disconnecting.

`apps` counts every entry of the list. An entry without a line of its own could not be read, so the app cannot open it.

`tx` is sent, `rx` is received, `failed` could not be sent and `refused` was received but rejected. `status` appears when the Band sets it. App messages (`20/8`, `20/9`) arrive many times a second, so only number 1, 10, 100 and every 1000th of a connection gets a line, with `count`. What may appear in a line is limited by [the logging policy](../security/secrets-and-logging.md).
