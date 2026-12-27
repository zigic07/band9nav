# Hardware acceptance: Xiaomi Smart Band 10

Automated tests do not constitute hardware acceptance. Record only versions, artifact hashes, pass/fail stages, and sanitized error categories—never AuthKeys or device identifiers.

Status: **not yet executed for this new foundation**.

| Stage | Expected result | Result |
|---|---|---|
| Verify IPA/RPK SHA-256 | Matches workflow `SHA256SUMS` | Not run |
| Install unsigned iOS app | Launches under free Apple ID provisioning | Not run |
| Clean-install RPK | Shows `RPK 0.3.0` and snapshot-map waiting state | Not run |
| Foreground scan | Band 10 is selectable | Not run |
| FE95/5E/5F discovery | SPP configuration succeeds | Not run |
| Auth and proof | Model, firmware, battery populated | Not run |
| RPK handshake | State becomes `applicationReady` | Not run |
| iOS → band echo | Band renders once and ACKs | Not run |
| Band → iOS echo | iOS renders once and ACKs | Not run |
| Duplicate delivery | ACK twice, render once | Not run |
| Disconnect | Offline status/cleanup; BLE closes | Not run |
| Changed fingerprint | Rejected until deliberate reset | Not run |
| Resume Mi Fitness | Normal ownership resumes after disconnect | Not run |

Test with the supported matrix only: one iPhone running iOS 17 or later, one Xiaomi Smart Band 10 on the documented firmware, the exact IPA/RPK hashes, and Mi Fitness closed during the direct session.

## Band 9 fork

Device: Xiaomi Smart Band 9, firmware 2.3.98, paired with an iPhone. Mi Fitness, AstroBox and G Navigation stay closed. The cases are described in [ADR 0024](../adr/0024-phone-launches-band-app.md#hardware-acceptance-cases), [ADR 0025](../adr/0025-android-visit-before-launch.md#hardware-acceptance-cases), [ADR 0026](../adr/0026-band-page-recognises-the-phone.md#hardware-acceptance-cases), [ADR 0027](../adr/0027-band-display-and-lit-screen.md#hardware-acceptance-cases), [ADR 0028](../adr/0028-band-display-without-a-route.md#hardware-acceptance-cases) and [ADR 0029](../adr/0029-interactive-map-and-route-choice.md#hardware-acceptance-cases).

| Case | Expected result with iOS 0.6.0 (47) or later | Result |
|---|---|---|
| 0025-1 Normal connection | Works as in build 46; no log line says `identity=android` | Not run |
| 0025-2 "Mở app trên vòng" before activation | Comparison for the next case | Not run |
| 0025-3 "Kích hoạt app trên vòng" | BlueBandMap opens and stays open; `rx 20/6` names it | Open. A cut log of 2026-12-25 has `rx 20/6` from the probe RPK (42) 0.8 s after `tx 20/4`, but not the visit ([details](../adr/0025-android-visit-before-launch.md#first-hardware-log)) |
| 0025-4 Reopen later without activation | Opens | Not run |
| 0025-5 Reopen after a Band restart | Opens | Not run |
| 0025-6 "Ngắt kết nối" during activation | Stays disconnected | Not run |
| 0025-7 Mi Fitness afterwards | Syncs without pairing again | Not run |
| 0025-8 Band out of range during activation | Gives up with a message; "Kết nối" works once the Band is back | Not run |
| 0024-1 to 0024-5 | As described there | Partly. On 2026-12-25 the full RPK (41) opened 1.1 s after `tx 20/4` and stayed open; its page stayed on the waiting screen |
| 0026-1 Connect with RPK 46 | "CHỜ LỆNH TỪ IPHONE…" within about 3 s | Partly. The owner reported on 2026-12-25 that the page recognised the phone; the time was not noted |
| 0026-2 Start navigation | The map appears; the log has `rx 20/9` | Partly. The owner reported on 2026-12-25 that the map appeared and that the Band later returned to its watch face; no log |
| 0026-3 Disconnect and connect with the app open | The page connects again by itself | Not run |
| 0026-4 Band out of range and back | The page connects again by itself | Not run |
| 0027-1 to 0027-12 with iOS 0.6.0 (50) and RPK 47 | As described there | Partly. On 2026-12-26 the page opened after one activation, showed the map and vibrated. Both rides were shorter than 3 minutes, and the Band's own display time was about 30 minutes, so the lit screen is not proven |
| 0028-1 to 0028-5 with iOS 0.6.0 (51) and RPK 47 | As described there | Not run |
| 0029-1 to 0029-7 with iOS 0.6.0 (51) and RPK 47 | As described there | Not run |

## Map/navigation POC acceptance protocol

The target acceptance device for the map/navigation POCs is:

- iPhone 13 Pro Max.
- iOS 26.
- Xiaomi Smart Band 10.
- The Band firmware installed at test time, recorded in the result rather than treated as a fixed design dependency.
- Motorcycle routing until the U2 vertical slice passes.

The detailed phase gates are defined in the [approved risk-first POC design](../superpowers/specs/2026-08-29-blueband-map-poc-roadmap-design.md). Do not append a later POC result to the foundation table above; each POC receives a separate result file so evidence remains attributable to one artifact pair and one script.

### Required test packet

The developer supplies:

1. Phase/build ID and git commit.
2. IPA and RPK version plus SHA-256 values.
3. Relevant change summary.
4. Clean-install or upgrade steps.
5. Required masked configuration-health state.
6. Numbered five-to-ten-minute test procedure.
7. Expected visible result at every step.
8. Maximum permitted Vietmap API calls for the procedure.
9. Stop conditions and previous known-good recovery path.

### Developer handoff bundle

Every POC ends with both:

- a committed record under `docs/testing/handoffs/`; and
- one ignored latest bundle at `artifacts/<poc>/` containing `HANDOFF.md`, `SHA256SUMS` and every IPA/RPK from the same build that actually exists.

The handoff summarizes completed work, lists numbered owner test steps and reports the exact path, size and SHA-256 of each available IPA/RPK. A missing artifact must be written as `Không có` with its build boundary; a nonexistent path or fabricated hash is forbidden. Run `scripts/prepare-poc-handoff.sh` to publish a staged replacement of the local latest bundle. The directory is never split by commit hash and must not retain stale artifacts from the previous build. The bundle identifies artifacts but never upgrades automated evidence to `PASS-HW`.

Rebuilding alone does not require a version bump. Bump and replace only an artifact whose source or packaged content changed; the handoff must explicitly list which installed files the tester needs to update. If both IPA and RPK changed, both are bumped and replaced together.

The tester returns one status:

- `PASS-HW`: every gate condition was observed on the target hardware.
- `FAIL-HW`: a repeatable device failure occurred.
- `BLOCKED-ENV`: provisioning, quota, installation or another environment condition prevented the behavior from being exercised.
- `NEEDS-MEASURE`: functional behavior passed but the required timing/readability/stability measurement is incomplete.

The result includes the first failing step, local timestamp, firmware version, safe screenshot/video when useful, subjective readability/smoothness notes requested by the gate, and a redacted diagnostic export.

### Result file template

Store completed records under `docs/testing/results/` with the name `YYYY-MM-DD-<phase>-<build-id>.md`.

```markdown
# Hardware result: <phase> <build-id>

- Result: PASS-HW | FAIL-HW | BLOCKED-ENV | NEEDS-MEASURE
- Git commit: <full commit used to build>
- IPA version and SHA-256: <version and digest>
- RPK version and SHA-256: <version and digest>
- iPhone: iPhone 13 Pro Max
- iOS: 26.x observed during test
- Band: Xiaomi Smart Band 10
- Band firmware: <observed version>
- Test start: <local ISO-8601 time with offset>
- Vietmap call budget: <maximum declared by test packet>
- Vietmap calls observed: <non-secret count>

## Steps

| Step | Expected | Observed | Result |
|---|---|---|---|
| 1 | <copied from test packet> | <tester observation> | PASS/FAIL |

## Measurements

| Metric | Value | Unit/context |
|---|---:|---|
| <gate metric> | <observed value> | <unit> |

## Failure or feedback

<First failure, readability/smoothness feedback, or "None".>

## Attachments

<Safe screenshot/video names and redacted diagnostic export, or "None".>
```

Angle-bracket fields belong only to this copyable result template. A committed result must replace all of them with observed values or the explicit word `None`.

### Diagnostic safety

Allowed fields include build, phase, device class, OS version, user-recorded firmware, stage, bounded asset identity, short content-hash prefix, byte/count/timing values, provider-call count and stable error code.

Never export AuthKey, Vietmap keys, full CoreBluetooth peripheral identifiers, nonces, HMACs, derived keys, raw encrypted payloads, private signing material or unredacted captures.

### Live route-card acceptance cases

The route-card cases below remain historical. Run the current snapshot-map matrix in [the snapshot handoff](handoffs/vietmap-sdk-snapshot-route-map.md) for iOS `0.2.0` and RPK `0.3.0`.

Run these with the real route response and redacted diagnostics. No mock or
synthetic map is accepted as a runtime result.

| Case | Procedure | Expected result | Result |
|---|---|---|---|
| Stale prior result, same asset | Complete attempt A terminally, explicitly start attempt B with identical PNG bytes, then deliver A's delayed `map.asset.result` before B's current result. | The asset IDs may match, but A's run ID is ignored. B remains transferring or waiting until its own run result arrives, then reaches only B's terminal state. | Not run |
| Current-run failure cleanup and retry | During a controlled current run, force one Band file-write failure, then wait for its semantic result and ACK before explicitly retrying with a fresh run. | Band removes the partial file and clears working state before publishing `ASSET_WRITE_FAILED` and ACK. The fresh run begins without `ASSET_BUSY` and makes exactly one new provider call. | Not run |
| Stale failure preserves current run | Keep run B active, then inject a controlled chunk from run A with the same asset ID. Continue B after the rejection. | Band returns `ASSET_RUN_MISMATCH` for A without deleting or clearing B; B continues and reaches only B's terminal result. | Not run |
| Useful first frame | Start five configured routes in succession while stationary. | Each first frame is a real route, PNG ≤1,024 bytes, at most seven data chunks, and p95 time is ≤5 seconds. | Not run |
| Live marker/update | Walk or drive a controlled route with a passenger observing the Band. | Cyan route remains continuous, marker follows `x/y`, and the next maneuver/distance is recognizable within two seconds in at least four of five samples. | Not run |
| GPS low | Block or attenuate GPS for several fixes. | Band shows `GPS LOW` and keeps the last good marker/progress; it does not jump to mock coordinates. | Not run |
| TileMap failure | Deny style/tile access after Route v4 succeeds. | Route-only PNG is published with `LIMITED MAP`; navigation remains usable. | Not run |
| Reroute and arrival | Leave the route for three good fixes, then return within 25 m of destination. | One reroute is requested after the 15-second cooldown; arrival shows `ARRIVED` within 25 m. | Not run |
| Disconnect cleanup | Disconnect during transfer and during live updates, then reconnect. | Partial ownership is cleared, stale scene/sequence updates are ignored, and no freeze, black screen or reboot occurs in 30 minutes. | Not run |

### Road-test safety

The tester must not operate the phone or Band while controlling a motorcycle. Use a passenger for live observations or stop safely before reading, capturing or exporting diagnostics. A stationary route replay must pass before the live road test begins.
