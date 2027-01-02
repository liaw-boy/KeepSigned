#!/bin/bash
# Runs the unit tests without starting the app. `xcodebuild test` hosts them inside the real KeepSigned.app, which opens
# the setup wizard, reads the Xcode account list and looks for devices. Here the same sources are built as a temporary
# Swift package, and the tests run in a sandbox without network, keychain, preferences or writes to the home folder.
set -u
cd "$(dirname "$0")/../../.." || exit 1
ROOT=$PWD
LOW=(/usr/sbin/taskpolicy -c background nice -n 15 timeout 900)
# Ask the account database: a caller may have pointed HOME somewhere else.
REAL=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | sed 's/^NFSHomeDirectory: //')
T=$(mktemp -d) || exit 1
# build/ is ignored by git; keeping the package there makes later runs fast.
PKG="$ROOT/build/verify-package"
mkdir -p "$PKG" "$T/home" "$T/config"
ln -sfn "$ROOT/KeepSigned" "$PKG/App"
ln -sfn "$ROOT/KeepSignedTests" "$PKG/Tests"
SPARKLE=$(sed -n 's/^ *exactVersion: *//p' project.yml)
[ -n "$SPARKLE" ] || { echo "FAIL: no Sparkle version in project.yml"; exit 1; }
cat > "$PKG/Package.swift" <<SWIFT
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "KeepSigned", platforms: [.macOS("15.0")],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", exact: "$SPARKLE")],
    targets: [
        .executableTarget(name: "KeepSigned", dependencies: ["Sparkle"], path: "App", exclude: ["Info.plist", "Assets.xcassets"]),
        .testTarget(name: "KeepSignedTests", dependencies: ["KeepSigned"], path: "Tests"),
    ])
SWIFT
# Always build, so an old test bundle can never pass for the current code.
"${LOW[@]}" swift build --disable-keychain --disable-netrc --build-tests --package-path "$PKG" || { echo "FAIL: build"; exit 1; }

PROFILE='(version 1) (allow default)
(deny network-outbound (remote ip))
(deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon")
  (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc") (global-name "com.apple.securityd.general"))
(deny appleevent-send)
(deny process-exec (literal "/usr/bin/security") (literal "/usr/bin/xcrun") (literal "/bin/launchctl"))
(deny file-write* (subpath (param "REAL")))
(deny file-read* (subpath (string-append (param "REAL") "/Library/Keychains"))
  (subpath (string-append (param "REAL") "/Library/Preferences"))
  (subpath (string-append (param "REAL") "/Library/MobileDevice"))
  (subpath (string-append (param "REAL") "/Library/Developer/Xcode/UserData"))
  (subpath (string-append (param "REAL") "/Library/Application Support")))'

# The real settings must be readable here and blocked in the sandbox, or nothing below may run.
/bin/ls "$REAL/Library/Preferences" >/dev/null 2>&1 && /bin/test -w "$REAL" ||
  { echo "FAIL: cannot test the isolation, stopping"; exit 1; }
if sandbox-exec -D REAL="$REAL" -p "$PROFILE" /bin/ls "$REAL/Library/Preferences" >/dev/null 2>&1 ||
   sandbox-exec -D REAL="$REAL" -p "$PROFILE" /bin/test -w "$REAL"; then
  echo "FAIL: the sandbox does not isolate, stopping"; exit 1
fi

# Skipped, because they need the app itself: UpdateConfigTests reads its Info.plist (checked on the built app instead),
# and the tests that create ResignService ask for notification permission.
ALL=$(awk '/class [A-Za-z0-9_]+ *:.*XCTestCase/ { sub(/.*class /, ""); sub(/[ :].*/, ""); class = $0; next }
  /^ *(@MainActor )?func test/ { sub(/.*func /, ""); sub(/\(.*/, ""); print class "/" $0 }' KeepSignedTests/*.swift)
[ "$(echo "$ALL" | grep -c /test)" = "$(cat KeepSignedTests/*.swift | grep -cE "func +test")" ] ||
  { echo "FAIL: some tests are written in a form this script does not list"; exit 1; }
RUN=$(echo "$ALL" | grep -vE '^UpdateConfigTests/|/testServiceReportsLostFilesUntilTheyAreReplaced$|/testNothingIsBuiltWhileThePrefixIsLost$')
WANT=$(echo "$RUN" | grep -c /test)
BUNDLE=$(find "$PKG/.build/debug/" -maxdepth 1 -name '*.xctest')  # the name depends on the Swift version
# A clean environment: a crash report prints all of it, and it may hold the caller's secrets.
OUT=$(cd "$T" && env -i PATH=/usr/bin:/bin TMPDIR="$T" HOME="$T/home" CFFIXED_USER_HOME="$T/home" KEEPSIGNED_HOME="$T/config" \
  "$(command -v timeout)" 300 sandbox-exec -D REAL="$REAL" -p "$PROFILE" \
  "$(xcrun --find xctest)" -XCTest "$(echo "$RUN" | paste -sd, -)" "$BUNDLE" 2>&1)
rc=$?
echo "$OUT" | grep -E 'error:|Fatal|Executed' | tail -30
RAN=$(echo "$OUT" | sed -n 's/.*Executed \([0-9]*\) tests.*/\1/p' | tail -1)
echo "ran ${RAN:-0} of $(echo "$ALL" | grep -c /test) tests; $WANT expected, the rest need the app"
if [ "$rc" = 0 ] && [ "$WANT" -gt 0 ] && [ "${RAN:-0}" = "$WANT" ]; then echo PASS; else echo "$OUT" | tail -15; echo "FAILED rc=$rc"; exit 1; fi
