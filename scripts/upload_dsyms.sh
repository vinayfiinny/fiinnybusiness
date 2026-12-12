#!/usr/bin/env bash
set -euo pipefail
GSP_PATH="${GSP_PATH:-ios/Runner/GoogleService-Info.plist}"
ARCHIVE_DIR="${ARCHIVE_DIR:-build/ios/archive/Runner.xcarchive}"
DSYM_DIR="${DSYM_DIR:-$ARCHIVE_DIR/dSYMs}"
UPLOADER="${UPLOADER:-ios/Pods/FirebaseCrashlytics/upload-symbols}"

report_failure() {
  printf 'Crashlytics: %s\n' "$1" >&2
  if [[ "${REQUIRE_DSYM_UPLOAD:-0}" == 1 ]]; then
    exit 1
  fi
}

if [[ ! -x "$UPLOADER" || ! -s "$GSP_PATH" ]]; then
  report_failure "Missing executable uploader ($UPLOADER) or Firebase plist ($GSP_PATH)."
  exit 0
fi

if [[ -n "${EXPECTED_FIREBASE_APP_ID:-}" ]]; then
  app_id=$(/usr/libexec/PlistBuddy -c 'Print :GOOGLE_APP_ID' "$GSP_PATH")
  if [[ "$app_id" != "$EXPECTED_FIREBASE_APP_ID" ]]; then
    printf 'Crashlytics: Firebase plist points to %s, expected %s.\n' "$app_id" "$EXPECTED_FIREBASE_APP_ID" >&2
    exit 1
  fi
fi

shopt -s nullglob
found=0
failed=0
for dsym in "$DSYM_DIR"/*.dSYM; do
  [[ -d "$dsym" ]] || continue
  found=$((found + 1))
  printf 'Uploading %s to Crashlytics\n' "${dsym##*/}"
  if ! "$UPLOADER" -gsp "$GSP_PATH" -p ios "$dsym"; then
    printf 'Crashlytics upload failed for %s\n' "$dsym" >&2
    failed=$((failed + 1))
  fi
done

if (( found == 0 )); then
  report_failure "No dSYM bundles found at $DSYM_DIR."
elif (( failed > 0 )); then
  report_failure "$failed of $found dSYM uploads failed."
fi
