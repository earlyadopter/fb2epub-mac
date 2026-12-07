#!/bin/zsh
# Build a release DMG: app signed with Developer ID, DMG notarized by Apple and
# stapled, so it opens on any Mac without Gatekeeper warnings (even offline).
#
#   make release                          # full release → build/release/*.dmg
#   SIGN_ID=- NOTARIZE=0 make release     # dry run: ad-hoc signed DMG, Apple not involved
#
# One-time setup, done by you (this script never changes the keychain):
#   1. Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates ▸ + ▸ Developer ID Application
#      (only the team's Account Holder can create it).
#   2. Create an app-specific password at account.apple.com, then:
#        xcrun notarytool store-credentials fb2epub-notary --apple-id <your Apple ID> --team-id <TEAM ID>
#
# Environment: SIGN_ID (default: the first "Developer ID Application" identity),
# NOTARY_PROFILE (default fb2epub-notary), NOTARIZE (1/0), OUT (output folder).
set -euo pipefail

ROOT=${0:a:h:h}
APP_NAME="FB2 to EPUB"
APP="$ROOT/build/$APP_NAME.app"
PROFILE=${NOTARY_PROFILE:-fb2epub-notary}
NOTARIZE=${NOTARIZE:-1}
OUT=${OUT:-$ROOT/build/release}

die() { print -u2 -- "release: $*"; exit 1; }

# --- Preflight: fail before building if a prerequisite is missing. ---
if [[ -z ${SIGN_ID:-} ]]; then
  SIGN_ID=$(security find-identity -v -p codesigning \
    | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
  [[ -n $SIGN_ID ]] || die "no \"Developer ID Application\" certificate in the keychain.
  Create one: Xcode ▸ Settings ▸ Accounts ▸ Manage Certificates ▸ + ▸ Developer ID Application.
  (\"Apple Distribution\" is for the App Store and cannot be used here.)
  For a test build without Apple: SIGN_ID=- NOTARIZE=0 make release"
fi
if (( NOTARIZE )); then
  [[ $SIGN_ID != - ]] || die "notarization needs a Developer ID signature (use NOTARIZE=0 for an ad-hoc build)"
  xcrun notarytool history --keychain-profile "$PROFILE" > /dev/null 2>&1 \
    || die "no working notary credentials named \"$PROFILE\". Run once:
  xcrun notarytool store-credentials $PROFILE --apple-id <your Apple ID> --team-id <TEAM ID>"
fi

# --- Build and sign the app. ---
make -C "$ROOT" app > /dev/null
plist="$APP/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")
commit=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo nocommit)
if [[ -n $(git -C "$ROOT" status --porcelain 2>/dev/null) ]]; then
  commit+="-dirty"
  print -u2 -- "release: warning: uncommitted changes; the DMG name is marked -dirty"
fi
name="FB2-to-EPUB-$version-$commit"

timestamp=(--timestamp)
[[ $SIGN_ID == - ]] && timestamp=()   # Apple's timestamp server only signs real identities
codesign --force --sign "$SIGN_ID" --options runtime $timestamp "$APP"
codesign --verify --strict --verbose=1 "$APP"

# --- Package: app + /Applications link, so it can be dragged across. ---
mkdir -p "$OUT"
stage=$(mktemp -d "$OUT/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "$APP" "$stage/$APP_NAME.app"
ln -s /Applications "$stage/Applications"
dmg="$OUT/$name.dmg"
rm -f "$dmg"
diskutil image create from --format UDZO --volumeName "$APP_NAME $version" "$stage" "$dmg" > /dev/null
[[ $SIGN_ID == - ]] || codesign --force --sign "$SIGN_ID" $timestamp "$dmg"

# --- Notarize and staple. Notarizing the DMG also covers the app inside it. ---
if (( NOTARIZE )); then
  print "Submitting to Apple's notary service (usually a few minutes)…"
  result=$(xcrun notarytool submit "$dmg" --keychain-profile "$PROFILE" --wait --output-format json)
  notary_status=$(print -r -- "$result" | plutil -extract status raw -o - - 2>/dev/null || echo unknown)
  if [[ $notary_status != Accepted ]]; then
    id=$(print -r -- "$result" | plutil -extract id raw -o - - 2>/dev/null || echo "?")
    die "notarization status: $notary_status. Details:
  xcrun notarytool log $id --keychain-profile $PROFILE"
  fi
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi

print "$dmg"
shasum -a 256 "$dmg"
