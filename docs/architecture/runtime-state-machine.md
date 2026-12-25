# Runtime state machine

The visible state sequence is:

```text
idle → scanning → connecting → discoveringGatt → configuringSpp
     → authenticating → readingDeviceProof → waitingForRpk
     → applicationReady → disconnecting → idle
```

Authentication success alone is not presented as a usable connection. Device information and battery responses must first prove the encrypted command path. `applicationReady` requires a valid expected-package ThirdPartyApp status request and successful TOFU continuity check.

On the Band 9 fork the owner can activate the Band app from `waitingForRpk` or `applicationReady` ([ADR 0025](../adr/0025-android-visit-before-launch.md)). The session closes and goes through `connecting` twice, first with the Android identity and then as a normal connection, which continues to `readingDeviceProof` and `waitingForRpk`. It ends in `idle` if the normal connection fails twice or the owner disconnects.

One reconnect is permitted only after the first watch-HMAC mismatch. Other failures close the active transport and return to `idle`. Explicit disconnect cancels receiver and delivery tasks, best-effort sends offline status, clears keys and session deduplication state, closes BLE, then returns to `idle`.
