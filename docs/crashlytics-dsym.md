# Crashlytics dSYM uploads

## Lifemap iOS releases

The Runner target runs Crashlytics during Xcode archives. GitHub Actions also checks that the `Runner.app.dSYM` UUIDs match the archived executable, saves the full dSYM directory as the `dsym-<build-number>` artifact, and uploads every bundle to the Lifemap iOS app. A missing file or failed upload fails the Lifemap release job. If the upload fails, the artifact is available for recovery.

## Recover symbols for an existing release

1. Open the Lifemap iOS app (`com.KaranArjunTechnologies.fiinny`) in Crashlytics and copy the missing UUID from the dSYMs tab.
2. Download `dsym-<build-number>` from the original GitHub Actions run. For a Mac release, find the exact version and build in Xcode under **Window → Organizer → Archives**, select **Show in Finder**, then **Show Package Contents**. The symbols are in `dSYMs`.
3. On a Mac, run `xcrun dwarfdump --uuid /path/to/Runner.app.dSYM` (or pass the relevant framework's dSYM) and match the UUID from Crashlytics.
4. Zip the matching dSYM folder and upload the zip on the Crashlytics dSYMs tab. To upload from the repository on a Mac with CocoaPods installed, set `DSYM_DIR` to the folder containing the recovered bundles.

```sh
DSYM_DIR="/path/to/dSYMs" \
EXPECTED_FIREBASE_APP_ID="1:1085936196639:ios:3cbdc12cca308cbc16492a" \
REQUIRE_DSYM_UPLOAD=1 bash scripts/upload_dsyms.sh
```

The App Store Connect backfill workflow is for legacy bitcode builds. For Xcode 14 and later, Apple directs developers to retain the original archive. A new build has different UUIDs.
