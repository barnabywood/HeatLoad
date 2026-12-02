# Diagnostic reports

Settings → Share diagnostic report prepares a local text file with a review screen,
a pre-addressed Mail composer when available, and the system share sheet as a fallback.
Nothing is transmitted until the user chooses to send/share it.

Reports contain app/build and iOS versions, generic device type, bounded launch and
Garmin connection breadcrumbs, and the last five Apple MetricKit diagnostic payloads
when delivered. Event logging deliberately excludes session contents, heart-rate
values, receipts, watch UUIDs, and device names. Logs persist across launches and
rotate at 128 KiB per file (two files). Apple diagnostic payloads are capped at 2 MiB
each. Sharing does not imply a crash report is already available.

A failure before app code executes (for example a dyld library-loading failure)
cannot be recorded by our own logger. Use the Apple/TestFlight crash report or a
connected-device console to investigate it. Apple diagnostics may be delivered on
subsequent launches; build 42 cannot retroactively create missing breadcrumbs for 41.

## Checks

Run the focused persistence/concurrency/rotation/export tests:

```sh
swiftc SaunaLog/SaunaLogiOS/Services/DiagnosticLog.swift scripts/test_diagnostic_log.swift -o /tmp/saunalog-log-tests
/tmp/saunalog-log-tests
```

Run `bash scripts/verify_garmin_archive.sh /path/to/SaunaLog.xcarchive` before uploading.
This verifies embedding, linkage, the iPhone runtime framework search path, and the
Garmin callback/discovery/Bluetooth restoration plist entries.

Build 41's confirmed launch failure was `Library not loaded: @rpath/ConnectIQ.framework/ConnectIQ`.
The iPhone target used `@executable_path/../Frameworks` rather than
`@executable_path/Frameworks`. Verify launch on a physical iPhone as well as the
archive: SDK stubs in simulator builds cannot catch all device-only regressions.
