#!/usr/bin/env bash
# Sign, notarize, staple, and DMG MediaPorter.app — both variants in one go.
#
# Outputs:
#   build/MediaPorter-<version>.dmg               — system-ffmpeg variant
#   build/MediaPorter-<version>-with-ffmpeg.dmg   — bundled-ffmpeg variant
#
# Both DMGs ship the same Swift binary — the difference is whether
# Contents/Helpers/{ffmpeg,ffprobe} is present. FFmpegLocator picks bundled
# first, then PATH/Homebrew. ContentView shows a persistent install banner
# when both fail (system variant on a Mac without ffmpeg).
#
# Prereqs:
#   1. Developer ID Application cert in login keychain:
#        security find-identity -p codesigning -v
#   2. notarytool keychain profile named "notary", made from an App Store
#      Connect Team API key (Developer role), not an Apple ID password:
#        xcrun notarytool store-credentials notary --key AuthKey_XXXX.p8 \
#            --key-id <id> --issuer <issuer uuid>
#      Check it with: xcrun notarytool history --keychain-profile notary
#   3. Bundled ffmpeg + ffprobe at build/ffmpeg-bin/ — run scripts/build-ffmpeg.sh.
#      The script will auto-invoke build-ffmpeg.sh if the binaries are missing.
#
# Usage:
#   ./scripts/release.sh [short-version] [build-number]
#     e.g. ./scripts/release.sh 0.4.0 1
#   Defaults: 0.0.0-dev / 1. Always pass real values for shipping releases.
#
# Settings, each read in this order: the script's own name, then the
# machine-wide name from the environment, then ~/.config/mac-release/env
# (KEY=value lines, read here, never sourced), then the built-in default.
#   IDENTITY  / CODESIGN_IDENTITY  signing identity: the FULL certificate name
#                                  or a SHA-1 (codesign's substring matching
#                                  is not used, so "Developer ID Application"
#                                  alone is refused). A name is resolved to
#                                  the SHA-1 of the one valid certificate that
#                                  has it; two matches (a renewal keeps the
#                                  name) is an error.
#   APPLE_TEAM_ID                  team the signed app must carry (BKY9R5336T)
#   PROFILE   / NOTARY_PROFILE     notarytool keychain profile (notary)
#   NOTARY_TIMEOUT_MIN             give up polling one submission after this
#                                  many minutes (60)
#   NOTARY_MAX_FAILURES            give up after this many failed status
#                                  queries in a row (5)
#   NOTARY_QUERY_TIMEOUT_SEC       kill one status query that hangs this long
#                                  and count it as a failure (120)

set -euo pipefail

SHORT_VERSION="${1:-0.0.0-dev}"
BUILD_NUMBER="${2:-1}"

die() { echo "ERROR: $*" >&2; exit 1; }

# Machine-wide defaults. Read, not sourced; a variable already set wins.
MAC_RELEASE_ENV="${XDG_CONFIG_HOME:-$HOME/.config}/mac-release/env"
if [[ -f "$MAC_RELEASE_ENV" ]]; then
    while IFS='=' read -r key value || [[ -n "$key" ]]; do
        key="${key#"${key%%[![:space:]]*}"}"
        key="${key#export }"             # tolerate shell-rc style lines
        key="${key//[[:space:]]/}"
        [[ "$key" =~ ^(CODESIGN_IDENTITY|APPLE_TEAM_ID|NOTARY_PROFILE)$ ]] || continue
        # The format is bare KEY=value, but forgive a CR, edge spaces and
        # one layer of quotes rather than search for a quoted name.
        value="${value%$'\r'}"
        value="${value#"${value%%[![:space:]]*}"}"; value="${value%"${value##*[![:space:]]}"}"
        [[ "$value" =~ ^\"(.*)\"$ || "$value" =~ ^\'(.*)\'$ ]] && value="${BASH_REMATCH[1]}"
        [[ -n "${!key:-}" ]] || printf -v "$key" '%s' "$value"
    done < "$MAC_RELEASE_ENV"
fi

IDENTITY="${IDENTITY:-${CODESIGN_IDENTITY:-Developer ID Application: Ivan Danishevskyi (BKY9R5336T)}}"
APPLE_TEAM_ID="${APPLE_TEAM_ID:-BKY9R5336T}"
PROFILE="${PROFILE:-${NOTARY_PROFILE:-notary}}"
NOTARY_TIMEOUT_MIN="${NOTARY_TIMEOUT_MIN:-60}"
NOTARY_MAX_FAILURES="${NOTARY_MAX_FAILURES:-5}"
NOTARY_QUERY_TIMEOUT_SEC="${NOTARY_QUERY_TIMEOUT_SEC:-120}"

# Sign by SHA-1. A name is resolved to the one valid certificate carrying
# it; refuse rather than guess when two match.
if [[ "$IDENTITY" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    SIGN_SHA1="$IDENTITY"
else
    matches=$(security find-identity -v -p codesigning | grep -F -- "\"$IDENTITY\"" || true)
    # Count certificates, not lines: one certificate in two keychains is
    # listed twice with the same SHA-1.
    count=$(awk 'NF {print $2}' <<< "$matches" | sort -u | grep -c . || true)
    if [[ "$count" -eq 0 ]]; then
        die "no valid codesigning identity named \"$IDENTITY\""
    elif [[ "$count" -gt 1 ]]; then
        echo "$matches" >&2
        die "$count valid identities are named \"$IDENTITY\"; delete the old one or set IDENTITY to a SHA-1"
    fi
    SIGN_SHA1=$(awk 'NF {print $2; exit}' <<< "$matches")
fi
echo "==> Signing as $IDENTITY ($SIGN_SHA1), team $APPLE_TEAM_ID; notary profile $PROFILE"

# Fail now, not after two builds and four signatures, when the notary
# login is missing or broken.
notary_check=$(xcrun notarytool history --keychain-profile "$PROFILE" --output-format json 2>&1) \
    || die "notarytool can't use keychain profile '$PROFILE' (missing profile, or a revoked/wrong App Store Connect API key): $notary_check"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACAPP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SIGNING_DIR="$MACAPP_DIR/Signing"
BUILD_DIR="$MACAPP_DIR/build"
ENTITLEMENTS="$SIGNING_DIR/MediaPorter.entitlements"
FFMPEG_BIN_DIR="$BUILD_DIR/ffmpeg-bin"

SYSTEM_APP="$BUILD_DIR/MediaPorter-system.app"
WITHFF_APP="$BUILD_DIR/MediaPorter-with-ffmpeg.app"
SYSTEM_DMG="$BUILD_DIR/MediaPorter-${SHORT_VERSION}.dmg"
WITHFF_DMG="$BUILD_DIR/MediaPorter-${SHORT_VERSION}-with-ffmpeg.dmg"

echo "==> Release pipeline ($SHORT_VERSION build $BUILD_NUMBER)"

# Build ffmpeg first if it isn't on disk. Cheap when cached.
if [[ ! -x "$FFMPEG_BIN_DIR/ffmpeg" || ! -x "$FFMPEG_BIN_DIR/ffprobe" ]]; then
    echo "==> Bundled ffmpeg missing — invoking build-ffmpeg.sh"
    "$SCRIPT_DIR/build-ffmpeg.sh"
fi

mkdir -p "$BUILD_DIR"

# Wipe stale .app/.dmg outputs from prior runs but keep ffmpeg-bin and the
# SwiftPM cache (.build/) so we don't pay 60s of compile twice for two variants.
rm -rf "$SYSTEM_APP" "$WITHFF_APP" "$SYSTEM_DMG" "$WITHFF_DMG" "$BUILD_DIR"/dmg-staging-*

# ---- assemble both .app variants -----------------------------------------

echo
echo "==> [1/2] Assembling system-ffmpeg variant"
"$SCRIPT_DIR/build-app.sh" "$SHORT_VERSION" "$BUILD_NUMBER" --app-dir "$SYSTEM_APP"

echo
echo "==> [2/2] Assembling with-ffmpeg variant"
"$SCRIPT_DIR/build-app.sh" "$SHORT_VERSION" "$BUILD_NUMBER" \
    --app-dir "$WITHFF_APP" \
    --bundle-ffmpeg "$FFMPEG_BIN_DIR"

# ---- helpers -------------------------------------------------------------

# Sign every Mach-O nested in an .app, then the .app itself. Order matters:
# the outer signature hashes the nested binaries, so signing them after the
# outer would invalidate the seal.
sign_app() {
    local app="$1"
    local label="$2"
    echo
    echo "==> [$label] Signing nested binaries"

    local helpers="$app/Contents/Helpers"
    if [[ -d "$helpers" ]]; then
        for bin in ffmpeg ffprobe; do
            if [[ -f "$helpers/$bin" ]]; then
                echo "    sign Helpers/$bin"
                codesign --force --options runtime --timestamp \
                    --sign "$SIGN_SHA1" \
                    "$helpers/$bin"
            fi
        done
    fi

    # Flat bundle from older SwiftPM, Contents/Resources/ from Swift 6.4 on.
    local bundle="$app/Contents/Resources/MediaPorter_MediaPorterCore.bundle"
    local cig=""
    if [[ -d "$bundle/Contents" ]]; then
        cig="$bundle/Contents/Resources/libcig.dylib"
    else
        cig="$bundle/libcig.dylib"
    fi
    [[ -f "$cig" ]] || die "libcig.dylib not found at $cig"
    echo "    sign ${cig#"$app/"}"
    codesign --force --options runtime --timestamp \
        --sign "$SIGN_SHA1" \
        "$cig"
    # A structured bundle gets its own seal, after the code inside it.
    if [[ -d "$bundle/Contents" ]]; then
        echo "    sign ${bundle#"$app/"}"
        codesign --force --options runtime --timestamp \
            --sign "$SIGN_SHA1" \
            "$bundle"
    fi

    echo "==> [$label] Signing app bundle"
    codesign --force --options runtime --timestamp \
        --entitlements "$ENTITLEMENTS" \
        --sign "$SIGN_SHA1" \
        "$app"

    echo "==> [$label] Verifying signature"
    codesign --verify --deep --strict --verbose=2 "$app"
    # A wrong-team certificate signs happily and fails only at the notary.
    local team
    team=$(codesign -dvv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    [[ "$team" == "$APPLE_TEAM_ID" ]] || die "$app is signed by team '$team', want $APPLE_TEAM_ID"
    # libcig.dylib must carry the app's team: with no disable-library-
    # validation entitlement, any other team makes dlopen refuse it at
    # runtime, after notarization has happily accepted the app.
    local part part_team
    for part in "$cig" "$bundle"; do
        [[ "$part" == "$bundle" && ! -d "$bundle/Contents" ]] && continue
        part_team=$(codesign -dvv "$part" 2>&1 | sed -n 's/^TeamIdentifier=//p')
        [[ "$part_team" == "$APPLE_TEAM_ID" ]] \
            || die "${part#"$app/"} is signed by team '$part_team', want $APPLE_TEAM_ID"
    done
    echo "    signed by team $team (app, libcig)"
    spctl --assess --type execute --verbose=4 "$app" 2>&1 || \
        echo "    (spctl rejected — expected pre-notarization)"
}

# Submit a zip to notarytool *without* --wait, return the submission id on
# stdout. We poll separately so the two variants notarize concurrently
# instead of serially. Apple's notary throughput per account is high enough
# that two parallel polls don't trigger throttling.
submit_async() {
    local zip="$1"
    local out
    out=$(xcrun notarytool submit "$zip" \
            --keychain-profile "$PROFILE" \
            --output-format json) || die "notarytool submit failed for $zip"
    python3 -c "import sys, json; print(json.load(sys.stdin)['id'])" <<< "$out"
}

# Block until Apple returns Accepted / Invalid / Rejected for a submission.
# Sleeps 30s between polls (Apple's notary backend is happiest with that
# cadence). Dumps the failure log on Invalid/Rejected so we don't have to
# manually re-run notarytool log to debug.
#
# Bounded: gives up after NOTARY_TIMEOUT_MIN minutes in all, or after
# NOTARY_MAX_FAILURES status queries in a row that fail (auth, network,
# unparseable output, unknown status). Giving up leaves the submission
# running at Apple; the message says how to pick it up by hand.
wait_notary() {
    local uuid="$1" label="$2"
    local deadline=$(( SECONDS + NOTARY_TIMEOUT_MIN * 60 ))
    local failures=0 last_error=""
    while true; do
        if (( SECONDS >= deadline )); then
            notary_give_up "$uuid" "$label" "still not done after $NOTARY_TIMEOUT_MIN min"
            return 1
        fi
        if (( failures >= NOTARY_MAX_FAILURES )); then
            notary_give_up "$uuid" "$label" "$failures status queries in a row failed; last: $last_error"
            return 1
        fi
        local info status
        local remaining=$(( deadline - SECONDS ))
        local cap=$(( remaining < NOTARY_QUERY_TIMEOUT_SEC ? remaining : NOTARY_QUERY_TIMEOUT_SEC ))
        if ! info=$(notary_info_bounded "$uuid" "$cap"); then
            failures=$(( failures + 1 ))
            last_error=$(tr '\n' ' ' <<< "$info")
            echo "  [$label] info query failed ($failures/$NOTARY_MAX_FAILURES; an auth error means the API key in profile '$PROFILE' was revoked or is wrong): $last_error"
            sleep 30; continue
        fi
        if ! status=$(python3 -c "import sys, json; print(json.load(sys.stdin)['status'])" <<< "$info" 2>/dev/null); then
            failures=$(( failures + 1 ))
            last_error="unparseable notarytool output: $(tr '\n' ' ' <<< "$info")"
            echo "  [$label] $last_error ($failures/$NOTARY_MAX_FAILURES)"
            sleep 30; continue
        fi
        case "$status" in
            "Accepted")
                echo "  [$label] Accepted ($uuid)"
                return 0
                ;;
            "Invalid"|"Rejected")
                echo "  [$label] $status ($uuid) — fetching log:"
                xcrun notarytool log "$uuid" --keychain-profile "$PROFILE" || true
                return 1
                ;;
            "In Progress")
                failures=0
                echo "  [$label] In Progress ($uuid)"
                sleep 30
                ;;
            *)
                failures=$(( failures + 1 ))
                last_error="unexpected status '$status'"
                echo "  [$label] $last_error ($uuid) ($failures/$NOTARY_MAX_FAILURES)"
                sleep 30
                ;;
        esac
    done
}

# `notarytool info` with a time cap (macOS has no `timeout`): a query stuck
# on a stalled socket would otherwise hold wait_notary past its deadline.
# Prints notarytool's output; exits nonzero on failure or when killed.
notary_info_bounded() {
    local uuid="$1" cap="$2" out pid waited=0 rc=0
    out=$(mktemp -t notary-info)
    xcrun notarytool info "$uuid" --keychain-profile "$PROFILE" --output-format json >"$out" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if (( waited >= cap )); then
            # xcrun runs notarytool as a child: take both down.
            pkill -P "$pid" 2>/dev/null || true
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            echo "notarytool info hung for ${cap}s and was killed"
            rm -f "$out"
            return 1
        fi
        sleep 1; waited=$(( waited + 1 ))
    done
    wait "$pid" || rc=$?
    cat "$out"; rm -f "$out"
    return "$rc"
}

notary_give_up() {
    local uuid="$1" label="$2" why="$3"
    {
        echo "  [$label] giving up on submission $uuid: $why"
        echo "  [$label] it may still finish at Apple. Check it by hand:"
        echo "      xcrun notarytool info $uuid --keychain-profile $PROFILE"
        echo "      xcrun notarytool log  $uuid --keychain-profile $PROFILE"
    } >&2
}

# ---- sign + zip both variants --------------------------------------------

sign_app "$SYSTEM_APP" "system"
sign_app "$WITHFF_APP" "with-ffmpeg"

echo
echo "==> Zipping for notarization"
SYSTEM_ZIP="$BUILD_DIR/MediaPorter-system.zip"
WITHFF_ZIP="$BUILD_DIR/MediaPorter-with-ffmpeg.zip"
rm -f "$SYSTEM_ZIP" "$WITHFF_ZIP"
ditto -c -k --keepParent "$SYSTEM_APP" "$SYSTEM_ZIP"
ditto -c -k --keepParent "$WITHFF_APP" "$WITHFF_ZIP"

# ---- submit both, poll in parallel ---------------------------------------

echo
echo "==> Submitting .app zips to notarytool (async)"
SYSTEM_UUID=$(submit_async "$SYSTEM_ZIP")
echo "    system      → $SYSTEM_UUID"
WITHFF_UUID=$(submit_async "$WITHFF_ZIP")
echo "    with-ffmpeg → $WITHFF_UUID"

echo
echo "==> Polling both submissions in parallel (30s cadence)"
wait_notary "$SYSTEM_UUID" "system" &
PID_SYS=$!
wait_notary "$WITHFF_UUID" "with-ffmpeg" &
PID_WFF=$!

# `wait <pid>` exits with that child's exit status. If either notary call
# returns non-zero (Invalid/Rejected) we abort — there's no point stapling
# a rejected ticket.
SYS_RC=0; WFF_RC=0
wait "$PID_SYS" || SYS_RC=$?
wait "$PID_WFF" || WFF_RC=$?
[[ $SYS_RC -eq 0 ]] || die "system-ffmpeg notarization failed (submission $SYSTEM_UUID; with-ffmpeg: $WITHFF_UUID)"
[[ $WFF_RC -eq 0 ]] || die "with-ffmpeg notarization failed (submission $WITHFF_UUID)"

# ---- staple, DMG, sign DMG, notarize DMG ---------------------------------

build_dmg() {
    local app="$1" dmg="$2" label="$3"
    echo
    echo "==> [$label] Stapling .app"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=4 "$app"

    echo "==> [$label] Building DMG: $dmg"
    "$SCRIPT_DIR/build-dmg.sh" \
        --app "$app" \
        --output "$dmg" \
        --volname "MediaPorter ${SHORT_VERSION}"

    echo "==> [$label] Signing DMG"
    codesign --force --timestamp --sign "$SIGN_SHA1" "$dmg"
}

build_dmg "$SYSTEM_APP" "$SYSTEM_DMG" "system"
build_dmg "$WITHFF_APP" "$WITHFF_DMG" "with-ffmpeg"

echo
echo "==> Submitting DMGs to notarytool (async)"
DMG_SYS_UUID=$(submit_async "$SYSTEM_DMG")
echo "    system      → $DMG_SYS_UUID"
DMG_WFF_UUID=$(submit_async "$WITHFF_DMG")
echo "    with-ffmpeg → $DMG_WFF_UUID"

echo
echo "==> Polling DMG submissions in parallel"
wait_notary "$DMG_SYS_UUID" "system-dmg" &
PID_DSY=$!
wait_notary "$DMG_WFF_UUID" "with-ffmpeg-dmg" &
PID_DWF=$!
DSY_RC=0; DWF_RC=0
wait "$PID_DSY" || DSY_RC=$?
wait "$PID_DWF" || DWF_RC=$?
[[ $DSY_RC -eq 0 ]] || die "system DMG notarization failed (submission $DMG_SYS_UUID; with-ffmpeg DMG: $DMG_WFF_UUID)"
[[ $DWF_RC -eq 0 ]] || die "with-ffmpeg DMG notarization failed (submission $DMG_WFF_UUID)"

echo
echo "==> Stapling DMGs"
xcrun stapler staple "$SYSTEM_DMG" && xcrun stapler validate "$SYSTEM_DMG"
xcrun stapler staple "$WITHFF_DMG" && xcrun stapler validate "$WITHFF_DMG"

# ---- summary -------------------------------------------------------------

echo
echo "==> Done. Ship these:"
echo "    $SYSTEM_DMG  ($(du -h "$SYSTEM_DMG" | awk '{print $1}'))"
echo "    $WITHFF_DMG  ($(du -h "$WITHFF_DMG" | awk '{print $1}'))"
echo
echo "Sanity check on a fresh Mac:"
echo "    xcrun stapler validate '$SYSTEM_DMG'"
echo "    xcrun stapler validate '$WITHFF_DMG'"
echo "    spctl --assess --type open --context context:primary-signature -v '$SYSTEM_DMG'"
echo "    spctl --assess --type open --context context:primary-signature -v '$WITHFF_DMG'"
