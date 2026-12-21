#!/bin/sh
# macOS release: flint.app signed with a Developer ID (hardened runtime), notarized and stapled, in
# build/flint-VERSION-macos-arm64.zip (for install.sh and updates) and build/flint-VERSION-macos-arm64.dmg.
# usage: tools/package-mac.sh
#   FLINT_SIGN_ID          signing identity (default: the first Developer ID Application certificate)
#   FLINT_NOTARY_PROFILE   notarytool keychain profile (default flint-notary), stored once with
#                         xcrun notarytool store-credentials flint-notary --apple-id ID --team-id TEAM
#   FLINT_NOTARY_KEY, FLINT_NOTARY_KEY_ID, FLINT_NOTARY_ISSUER
#                         an App Store Connect API key (the .p8 file, its key id, the issuer id) in
#                         place of the profile; the release workflow uses these
#   FLINT_NOTARIZE=0       sign only for local use, and no disk image; forbidden with FLINT_DIST=1
#                         unless FLINT_SIGN_ID=- (an ad-hoc signed release, for a build with no Developer ID)
set -eu
cd "$(dirname "$0")/.."
# stapler staple and validate ask Apple's ticket service, and a CI runner can lose that connection ("The
# network connection was lost", error 68) with a good ticket: it is asked again, up to five times, before
# failing. Stapling again replaces the ticket.
stapler() {
    tries=1
    until xcrun stapler "$@"; do
        [ "$tries" -lt 5 ] || return 1
        sleep $((tries * 15))
        tries=$((tries + 1))
    done
}
notarize=${FLINT_NOTARIZE:-1}
case "$notarize" in 0|1) ;; *) echo "package-mac: FLINT_NOTARIZE must be 0 or 1" >&2; exit 1 ;; esac
if [ "${FLINT_DIST:-0}" = 1 ] && [ "$notarize" != 1 ] && [ "${FLINT_SIGN_ID:-}" != - ]; then
    echo "package-mac: distribution builds must be notarized" >&2
    exit 1
fi
if [ "$notarize" = 1 ] && [ -n "${FLINT_NOTARY_KEY:-}" ]; then
    [ -s "$FLINT_NOTARY_KEY" ] || { echo "package-mac: notary API key is missing or empty" >&2; exit 1; }
    : "${FLINT_NOTARY_KEY_ID:?missing notary API key id}"
    : "${FLINT_NOTARY_ISSUER:?missing notary API issuer id}"
fi
id=${FLINT_SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -1)}
[ -n "$id" ] || { echo "package-mac: no Developer ID Application certificate in the keychain" >&2; exit 1; }
profile=${FLINT_NOTARY_PROFILE:-flint-notary}
if [ "$notarize" = 1 ] && [ -z "${FLINT_NOTARY_KEY:-}" ] &&
    ! xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
    echo "package-mac: no notarytool profile '$profile'; store one with" >&2
    echo "  xcrun notarytool store-credentials $profile --apple-id YOUR_APPLE_ID --team-id TEAM_ID" >&2
    echo "or run with FLINT_NOTARIZE=0 to sign only" >&2
    exit 1
fi
version=$(cat VERSION)
app=build/flint.app
zip=build/flint-$version-macos-arm64.zip
dmg=build/flint-$version-macos-arm64.dmg

tools/build-mac.sh release
cp assets/licenses/LICENSE-Unicode.txt "$app/Contents/Resources/LICENSE-Unicode.txt"
if [ "$id" = - ]; then
    [ "$notarize" = 0 ] || { echo "package-mac: an ad-hoc signature (FLINT_SIGN_ID=-) cannot be notarized" >&2; exit 1; }
    codesign --force --deep --options runtime --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$id" "$app"
fi
codesign --verify --strict --verbose=2 "$app"

submit() { # file: notarize and wait
    if [ -n "${FLINT_NOTARY_KEY:-}" ]; then
        xcrun notarytool submit "$1" --key "$FLINT_NOTARY_KEY" --key-id "$FLINT_NOTARY_KEY_ID" \
            --issuer "$FLINT_NOTARY_ISSUER" --wait --timeout 20m --output-format json > build/notary.json || {
                cat build/notary.json >&2; return 1;
            }
    else
        xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --timeout 20m --output-format json > build/notary.json || {
            cat build/notary.json >&2; return 1;
        }
    fi
    cat build/notary.json
    python3 -c 'import json, sys; sys.exit(0 if json.load(open(sys.argv[1]))["status"] == "Accepted" else 1)' build/notary.json
}
if [ "$notarize" = 1 ]; then
    ditto -c -k --keepParent "$app" build/flint.zip
    submit build/flint.zip
    rm build/flint.zip
    stapler staple "$app"
    stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
fi
# the app for install.sh and updates; ditto keeps the signature and the stapled ticket
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"

echo "$zip"
[ "$notarize" = 1 ] || exit 0

# the disk image: the app and a link to Applications
stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname flint -srcfolder "$stage" -format UDZO -o "$dmg"
rm -rf "$stage"
codesign --force --timestamp --sign "$id" "$dmg"
submit "$dmg"
stapler staple "$dmg"
stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
echo "$dmg"
