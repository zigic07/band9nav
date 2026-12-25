# Secrets and logging

Never commit or print AuthKeys, phone/watch nonces, derived keys, Apple passwords, app-specific passwords, signing keys, provisioning profiles, private RPK keys, full device identifiers, or raw captures.

The iOS UI converts errors to fixed boundary-safe messages. Production RPK logging is off. The protocol lab accepts secrets only through standard input and refuses command-line secret arguments. Repository and CI secret scanners are mandatory.

Allowed diagnostics are stage names, typed error categories, redacted identifiers, dependency versions, artifact hashes, and pass/fail outcomes. For quick-app packets (type 20) the iOS Debug log may also hold the direction, subtype, status, package name, version code, page path, fingerprint length, and message length and count. It never holds the fingerprint itself or message contents. The log stays in memory until the owner exports it. An export names the quick apps installed on the Band, so read it before sharing. If exposure occurs, stop sharing the artifact, assume the value is compromised, rotate where possible, and sanitize history only with coordinated repository-owner action.
