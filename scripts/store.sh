#!/usr/bin/env bash
# Builds, signs and packages a Mac App Store build of a SwiftPM app, and uploads it to App Store Connect.
#
#   store.sh                 build and sign the app, make the installer .pkg; prints what to do next
#   store.sh --upload        tag, then upload the .pkg to App Store Connect (TestFlight)
#   store.sh --tag           tag the commit v<version>-<build> without uploading
#
# Run from the app's repository root, which holds store.conf (see store.conf.example in this folder):
#   APP_NAME, BUNDLE_ID, EXECUTABLE (the SwiftPM product), INFO_PLIST, ENTITLEMENTS, PROFILE.
#   ICON (optional) is copied into Contents/Resources; PLIST_DELETE (optional) lists Info.plist keys to drop.
# The version is the VERSION file, the build number the git commit count, and the tag v<version>-<build>
# (the format Photo Syncer and Doorstop already use). The tree must be clean: a build is made from commits.
#
# The build runs with STORE_BUILD=1 set, so the app's Package.swift can leave out what the store doesn't allow.
#
# Environment (names only; never put the values in the repository):
#   APP_SIGN_IDENTITY        "Apple Distribution: ..." certificate, signs the app
#   INSTALLER_SIGN_IDENTITY  "3rd Party Mac Developer Installer: ..." certificate, signs the .pkg
#   ASC_KEY_ID, ASC_ISSUER_ID  App Store Connect API key; altool reads AuthKey_<ASC_KEY_ID>.p8 from
#                            ~/.appstoreconnect/private_keys (or API_PRIVATE_KEYS_DIR). Needed for --upload.
#   STORE_PLIST_BUDDY        PlistBuddy path (default /usr/libexec/PlistBuddy; tests replace it)
set -euo pipefail

upload=0
tag=0
for argument in "$@"; do
    case "$argument" in
        --upload) upload=1; tag=1 ;;
        --tag) tag=1 ;;
        -h | --help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $argument" >&2; exit 64 ;;
    esac
done

fail() { echo "store.sh: $*" >&2; exit 1; }

[ -f store.conf ] || fail "no store.conf in $(pwd)"
# shellcheck disable=SC1091
source store.conf
for name in APP_NAME BUNDLE_ID EXECUTABLE INFO_PLIST ENTITLEMENTS PROFILE; do
    [ -n "${!name:-}" ] || fail "store.conf must set $name"
done
[ -f VERSION ] || fail "no VERSION file"
[ -z "$(git status --porcelain)" ] || fail "commit or stash your changes first: a build is made from the committed code"
for file in "$INFO_PLIST" "$ENTITLEMENTS" "$PROFILE" ${ICON:+"$ICON"}; do
    [ -f "$file" ] || fail "missing $file"
done
[ -n "${APP_SIGN_IDENTITY:-}" ] || fail "APP_SIGN_IDENTITY is not set (the Apple Distribution certificate's name)"
[ -n "${INSTALLER_SIGN_IDENTITY:-}" ] || fail "INSTALLER_SIGN_IDENTITY is not set (the 3rd Party Mac Developer Installer certificate's name)"
if [ "$upload" = 1 ]; then
    [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ] || fail "--upload needs ASC_KEY_ID and ASC_ISSUER_ID"
fi

PLIST_BUDDY="${STORE_PLIST_BUDDY:-/usr/libexec/PlistBuddy}"
VERSION="$(cat VERSION)"
BUILD_NUMBER="$(git rev-list --count HEAD)"
TAG="v$VERSION-$BUILD_NUMBER"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
PKG="$BUILD_DIR/$APP_NAME-$VERSION-$BUILD_NUMBER.pkg"

if [ "$tag" = 1 ] && git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    fail "tag $TAG already exists: commit something new first"
fi

echo "==> Compiling $EXECUTABLE (release)"
export STORE_BUILD=1
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> Assembling $APP ($VERSION, build $BUILD_NUMBER)"
rm -rf "$APP" "$PKG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$INFO_PLIST" "$APP/Contents/Info.plist"
# PlistBuddy's Set fails on a key the template lacks, so Add it then.
plist_set() {
    "$PLIST_BUDDY" -c "Set :$1 $2" "$APP/Contents/Info.plist" 2>/dev/null \
        || "$PLIST_BUDDY" -c "Add :$1 string $2" "$APP/Contents/Info.plist"
}
plist_set CFBundleIdentifier "$BUNDLE_ID"
plist_set CFBundleShortVersionString "$VERSION"
plist_set CFBundleVersion "$BUILD_NUMBER"
# The template keeps the keys of the direct build's updater, which a store build leaves out.
# shellcheck disable=SC2086
for key in ${PLIST_DELETE:-}; do
    "$PLIST_BUDDY" -c "Delete :$key" "$APP/Contents/Info.plist"
done
if [ -n "${ICON:-}" ]; then
    cp "$ICON" "$APP/Contents/Resources/$(basename "$ICON")"
fi
# The Mac App Store needs this profile inside the bundle to accept the app.
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"

echo "==> Signing $APP for the Mac App Store"
codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict "$APP"
# The store rejects an app that isn't sandboxed, so check the signed entitlements, not the file we passed.
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "com.apple.security.app-sandbox" \
    || fail "the signed app has no com.apple.security.app-sandbox entitlement"

echo "==> Packaging $PKG"
productbuild --component "$APP" /Applications --sign "$INSTALLER_SIGN_IDENTITY" "$PKG"

# Everything that can fail runs before the upload: once App Store Connect has a build number, it can't be reused.
if [ "$tag" = 1 ]; then
    git tag "$TAG"
    echo "==> Tagged $TAG (not pushed)"
fi
if [ "$upload" = 1 ]; then
    echo "==> Uploading $PKG to App Store Connect"
    if ! xcrun altool --upload-package "$PKG" --type macos --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"; then
        echo "store.sh: the upload failed. If App Store Connect did not receive $TAG, remove the tag with: git tag -d $TAG" >&2
        exit 1
    fi
fi

if [ "$upload" = 0 ]; then
    echo "Built $PKG. Upload it with: store.sh --upload (needs ASC_KEY_ID and ASC_ISSUER_ID)."
fi
