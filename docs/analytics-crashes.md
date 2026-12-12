# Crash reports and release symbols

[Dashboard and consent setup](analytics.md) · [Reading reliability metrics](analytics-metrics.md#reliability-and-activity)

The app pins [posthog-ios 4.5.5](https://github.com/PostHog/posthog-ios/tree/4.5.5). After opt-in on an approved build, the [transport](../apps/ios/WorldNiche/Services/PostHogTransport.swift) enables the SDK's [native crash reporter](https://posthog.com/docs/error-tracking/installation/ios). Mach exceptions, fatal signals and uncaught Objective-C exceptions can generate a report. The SDK also supports later MetricKit memory diagnostics on iOS 27. Reports can be lost before initialization, under a debugger, on forced termination or when the person never reopens the app. Memory diagnostics depend on OS delivery.

- Fatal reports arrive on a later launch. A report needs the original registered app build, session, pseudonym and device context. Missing context is grounds to drop it. The app rebuilds the outgoing `$exception` with a fixed type, raw stack addresses, binary UUIDs, image sizes and architecture. Paths, actual exception text, custom metadata, breadcrumbs, device names and arbitrary symbols are excluded. System binary names collapse to `System`.
- The dashboard groups crashes by build, category and the offset of the last in-app frame when available. A group may represent multiple causes. Use matching symbols and inspect the call stack in the private project. Handled failures use `wn_failure` with a reviewed operation and category. They never serialize a caught error.
- The original report in the local Caches directory can contain runtime text before redaction. Keep user data out of fatal errors and assertions. The native handler cannot be removed until process exit. Revocation closes network access for new SDK requests, marks later reports for discard, clears the SDK queue and repeats cleanup before reactivation. It cannot recall requests already in flight. The SDK's disk queue is limited to 500 events. A retry keeps the original event UUID.
- Remote configuration, screen and interaction autocapture, session replay and person profiles are off. The SDK session permits only the configured capture endpoint. Recheck this endpoint, the SDK's storage paths, available package traits and the crash payload before changing the pin.

## Reproduce the local check

On an Apple silicon Mac with Xcode 27.2, run `bash apps/ios/Scripts/test_posthog.sh`. The default runtime is iOS 27.2. Set `SMOKE_RUNTIME` to a compatible installed iPhone runtime identifier if necessary. Package resolution requires GitHub or a local cache.

The script links the app's SDK objects and transport into a disposable simulator app. A separate bundle ID, compile flag and synthetic token restrict this path to loopback. The script creates a fresh iPhone 17 Pro Max and deletes that device on exit. It intentionally triggers a Swift trap outside the debugger. There is no crash trigger in WorldNiche.

The local check verifies four approved events, a simulated HTTP 503, a native crash on the first run, the same four event UUIDs plus one scrubbed crash on relaunch, and zero requests on opt-out. It compares the crash image UUID with both the binary and its dSYM and resolves the test function with `atos`. This covers local symbolication. A physical device, PostHog ingestion and hosted symbolication remain release checks.

## Upload only after owner authorization

Release builds generate dSYMs. Builds and CI do not upload them. Keep the exact archive private and retained for each supported build. A dSYM can reveal function names, source paths and line numbers even without source snippets.

1. For an authorized upload, use [PostHog's hog CLI](https://posthog.com/docs/cli) in a private working directory such as `.local/symbols`. Prefer an expiring project-restricted credential with just `error_tracking:write`, supplied through a local secret manager. For device authorization, run `hog auth login` there since login can write local project settings. The owner verifies the code, chooses the private project and reviews the entire grant before approving. The default CLI login can request many more permissions than symbol upload needs. Verify the region and project with `hog auth status`. Keep dashboard read credentials separate.
2. Set `archive` to the absolute path of the approved `.xcarchive`. Read the values from the shipped bundle and check both UUID lists locally.

   ```sh
   app="$archive/Products/Applications/WorldNiche.app"
   symbols="$archive/dSYMs/WorldNiche.app.dSYM"
   version="$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")"
   build="$(plutil -extract CFBundleVersion raw "$app/Info.plist")"
   xcrun dwarfdump --uuid "$app/WorldNiche" "$symbols"
   ```

3. Stop if any architecture has a different UUID, the build or release is wrong, or the project does not match the archive. For the approved build only, use the [SDK upload command](https://github.com/PostHog/posthog-ios/blob/4.5.5/build-tools/upload-symbols.sh) without source, force or conflict overrides.

   ```sh
   hog error-tracking upload "$symbols" --kind dsym \
       --release-name io.worldniche.app --release-version "$version" --build "$build" -o text
   ```

4. Check the [symbol set](https://posthog.com/docs/error-tracking/upload-source-maps/ios) UUIDs and release in PostHog. Confirm hosted resolution with a separately authorized synthetic device build and isolated project. Verify a known in-app stack frame resolves, the original build is displayed and the report contains no free text. Never add a test crash control to a distribution build.
