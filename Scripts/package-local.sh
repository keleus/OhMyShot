#!/bin/sh
# Builds OhMyShot locally with a fixed signing identity so macOS keeps TCC permissions (Screen Recording,
# Accessibility) across rebuilds, with Sparkle updates pointed at this fork's GitHub Releases.
#
# Usage:
#   Scripts/package-local.sh                       build & sign into build/local/OhMyShot.app
#   Scripts/package-local.sh --install             build, sign, and install into /Applications
#   Scripts/package-local.sh --install --launch    build, sign, install into /Applications, and launch
#   Scripts/package-local.sh --dmg                 also package a local DMG in build/local/
#   Scripts/package-local.sh --zip                 also package a Sparkle-ready ZIP in build/local/
#   Scripts/package-local.sh --appcast             package ZIP + signed Sparkle appcast.xml in build/local/
#   Scripts/package-local.sh --publish-release     package DMG + ZIP + signed appcast.xml and publish via gh
#   Scripts/package-local.sh --tag "<tag>"         GitHub Release tag (default: v<version>)
#   Scripts/package-local.sh --title "<title>"     GitHub Release title (default: OhMyShot <tag>)
#   Scripts/package-local.sh --notes "<text>"      GitHub Release notes (default: generated install notes)
#   Scripts/package-local.sh --draft               publish GitHub Release as draft
#   Scripts/package-local.sh --identity "<name>"   override signing identity (or set SIGN_IDENTITY)
#   Scripts/package-local.sh --team "<id>"         set Apple Team ID (enables Hardened Runtime unless overridden)
#   Scripts/package-local.sh --config Debug        build Debug instead of Release
#   Scripts/package-local.sh --write-config        write Config/Signing.local.xcconfig for Xcode / Scripts/build.sh
#
# Environment overrides:
#   SIGN_IDENTITY            Signing certificate name (defaults to Config/Signing.local.xcconfig, then
#                            "InvokeCat Local Signing")
#   SIGN_TEAM                Optional Apple Team ID (empty for self-signed certificates)
#   ENABLE_HARDENED_RUNTIME  YES or NO (defaults to NO when SIGN_TEAM is empty, YES otherwise)
#   SIGNING_KEYCHAIN         Optional keychain path to search for the signing identity
#   SPARKLE_ACCOUNT          Keychain account for Sparkle EdDSA signing (default: ohmyshot-keleus)
#   SPARKLE_KEY_FILE         Optional path to exported Sparkle EdDSA private key file
#   INSTALL_DIR              Install destination directory for --install (default: /Applications)
#   GITHUB_REPO              Optional owner/repo for appcast & release (default: parsed from origin remote)
set -eu
cd "$(dirname "$0")/.."

fail() {
  echo "package-local: $*" >&2
  exit 1
}

usage() {
  sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'
}

read_local_xcconfig() {
  key=$1
  file=Config/Signing.local.xcconfig
  [ -f "$file" ] || return 0
  awk -F= -v k="$key" '
    /^[[:space:]]*\/\// { next }
    {
      lhs = $1
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", lhs)
      if (lhs == k) {
        rhs = substr($0, index($0, "=") + 1)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", rhs)
        val = rhs
      }
    }
    END { print val }
  ' "$file"
}

detect_github_repo() {
  if [ -n "${GITHUB_REPO:-}" ]; then
    printf '%s\n' "$GITHUB_REPO"
    return
  fi
  url=$(git remote get-url origin 2>/dev/null || true)
  repo=$(printf '%s\n' "$url" | sed -nE 's#^(https://github\.com/|git@github\.com:)([^/]+/[^/.]+)(\.git)?$#\2#p')
  if [ -n "$repo" ]; then
    printf '%s\n' "$repo"
  else
    printf '%s\n' "keleus/OhMyShot"
  fi
}

DEFAULT_IDENTITY=$(read_local_xcconfig CODE_SIGN_IDENTITY)
if [ -z "$DEFAULT_IDENTITY" ] || [ "$DEFAULT_IDENTITY" = "-" ]; then
  DEFAULT_IDENTITY="InvokeCat Local Signing"
fi
DEFAULT_TEAM=$(read_local_xcconfig DEVELOPMENT_TEAM)
DEFAULT_HARDENED=$(read_local_xcconfig ENABLE_HARDENED_RUNTIME)

SIGN_IDENTITY=${SIGN_IDENTITY:-$DEFAULT_IDENTITY}
SIGN_TEAM=${SIGN_TEAM:-$DEFAULT_TEAM}
HARDENED_RUNTIME=${ENABLE_HARDENED_RUNTIME:-$DEFAULT_HARDENED}
SIGNING_KEYCHAIN=${SIGNING_KEYCHAIN:-}
SPARKLE_ACCOUNT=${SPARKLE_ACCOUNT:-ohmyshot-keleus}
SPARKLE_KEY_FILE=${SPARKLE_KEY_FILE:-}
SPARKLE_BIN=build/SourcePackages/artifacts/sparkle/Sparkle/bin
INSTALL_DIR=${INSTALL_DIR:-/Applications}
CONFIGURATION=Release
DO_INSTALL=0
DO_LAUNCH=0
DO_DMG=0
DO_ZIP=0
DO_APPCAST=0
DO_PUBLISH=0
RELEASE_TAG=""
RELEASE_TITLE=""
RELEASE_NOTES=""
RELEASE_DRAFT=0
GITHUB_REPO=${GITHUB_REPO:-}
WRITE_CONFIG=0

while [ $# -gt 0 ]; do
  case $1 in
    --identity)
      [ $# -ge 2 ] || fail "--identity requires a value"
      SIGN_IDENTITY=$2
      shift 2
      ;;
    --team)
      [ $# -ge 2 ] || fail "--team requires a value"
      SIGN_TEAM=$2
      shift 2
      ;;
    --config)
      [ $# -ge 2 ] || fail "--config requires Release or Debug"
      CONFIGURATION=$2
      shift 2
      ;;
    --install)
      DO_INSTALL=1
      shift
      ;;
    --launch)
      DO_LAUNCH=1
      shift
      ;;
    --dmg)
      DO_DMG=1
      shift
      ;;
    --zip)
      DO_ZIP=1
      shift
      ;;
    --appcast)
      DO_APPCAST=1
      DO_ZIP=1
      shift
      ;;
    --publish-release)
      DO_PUBLISH=1
      DO_DMG=1
      DO_ZIP=1
      DO_APPCAST=1
      shift
      ;;
    --tag)
      [ $# -ge 2 ] || fail "--tag requires a value"
      RELEASE_TAG=$2
      shift 2
      ;;
    --title)
      [ $# -ge 2 ] || fail "--title requires a value"
      RELEASE_TITLE=$2
      shift 2
      ;;
    --notes)
      [ $# -ge 2 ] || fail "--notes requires a value"
      RELEASE_NOTES=$2
      shift 2
      ;;
    --draft)
      RELEASE_DRAFT=1
      shift
      ;;
    --write-config)
      WRITE_CONFIG=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      fail "unknown option: $1 (try --help)"
      ;;
  esac
done

case "$CONFIGURATION" in
  Release|Debug) ;;
  *) fail "configuration must be Release or Debug, got: $CONFIGURATION" ;;
esac

[ -n "$SIGN_IDENTITY" ] && [ "$SIGN_IDENTITY" != "-" ] \
  || fail "SIGN_IDENTITY must be a fixed certificate name, not empty or ad-hoc (-)"

if [ -z "$HARDENED_RUNTIME" ]; then
  if [ -n "$SIGN_TEAM" ]; then
    HARDENED_RUNTIME=YES
  else
    HARDENED_RUNTIME=NO
  fi
fi

# Optionally write Config/Signing.local.xcconfig so Xcode and Scripts/build.sh use the same fixed identity.
if [ "$WRITE_CONFIG" = 1 ]; then
  cat > Config/Signing.local.xcconfig <<EOF
// Local fixed signing configuration (ignored by git).
// Generated by Scripts/package-local.sh.
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = $SIGN_IDENTITY
DEVELOPMENT_TEAM = $SIGN_TEAM
PROVISIONING_PROFILE_SPECIFIER =
ENABLE_HARDENED_RUNTIME = $HARDENED_RUNTIME
EOF
  echo "Wrote Config/Signing.local.xcconfig (identity: $SIGN_IDENTITY)"
fi

# Verify the signing identity exists in the keychain before compiling.
if security find-identity -v -p codesigning ${SIGNING_KEYCHAIN:+"$SIGNING_KEYCHAIN"} \
  | grep -Fq "\"$SIGN_IDENTITY\""; then
  :
elif security find-identity -p codesigning ${SIGNING_KEYCHAIN:+"$SIGNING_KEYCHAIN"} \
  | grep -Fq "\"$SIGN_IDENTITY\""; then
  echo "Warning: '$SIGN_IDENTITY' was found in keychain but is not marked valid/trusted for Code Signing." >&2
else
  fail "signing identity '$SIGN_IDENTITY' not found in ${SIGNING_KEYCHAIN:-login keychain}. Check with: security find-identity -v -p codesigning"
fi

if [ "$DO_PUBLISH" = 1 ]; then
  command -v gh >/dev/null 2>&1 || fail "gh CLI not found; install with: brew install gh"
fi

# Regenerate the Xcode project when missing or out of date.
if [ ! -d OhMyShot.xcodeproj ] || [ project.yml -nt OhMyShot.xcodeproj/project.pbxproj ]; then
  Scripts/bootstrap.sh
fi

# Metal Toolchain is required by OhMyShotVLM / mlx-swift.
if ! xcodebuild -showComponent MetalToolchain 2>/dev/null | grep -q "Status: installed"; then
  fail "Xcode's Metal Toolchain isn't installed. Run: xcodebuild -downloadComponent MetalToolchain"
fi

# Clear extended attributes from earlier builds so codesign doesn't reject Finder detritus.
for bundle in "build/Build/Products/$CONFIGURATION"/*.app "build/Build/Products/$CONFIGURATION"/*.appex; do
  if [ -d "$bundle" ]; then xattr -cr "$bundle"; fi
done

echo "Building OhMyShot ($CONFIGURATION)..."
xcodebuild \
  -project OhMyShot.xcodeproj \
  -scheme OhMyShot \
  -configuration "$CONFIGURATION" \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build \
  -quiet \
  ARCHS=arm64 \
  build

BUILT_APP=$(find "build/Build/Products/$CONFIGURATION" -maxdepth 1 -name '*.app' | head -n 1)
[ -n "$BUILT_APP" ] && [ -d "$BUILT_APP" ] || fail "built .app not found in build/Build/Products/$CONFIGURATION"
NAME=$(basename "$BUILT_APP" .app)
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$BUILT_APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$BUILT_APP/Contents/Info.plist")

# Never allow an accidental upstream feed URL in a fork build.
FEED_URL=$(/usr/libexec/PlistBuddy -c "Print :SUFeedURL" "$BUILT_APP/Contents/Info.plist" 2>/dev/null || true)
case "$FEED_URL" in
  *ohmyshot.org*|*MMFoundation/OhMyShot*)
    fail "refusing upstream SUFeedURL in local/fork build: $FEED_URL"
    ;;
esac

# Stage the app and sign every embedded component from the inside out with the fixed identity,
# matching Scripts/release.sh so Sparkle, helpers, and ShareExtension all share one consistent signature.
OUT_DIR="build/local"
APP="$OUT_DIR/$NAME.app"
ENTITLEMENTS_DIR=$(mktemp -d)
trap 'rm -rf "$ENTITLEMENTS_DIR"' EXIT

mkdir -p "$OUT_DIR"
rm -rf "$APP"
ditto "$BUILT_APP" "$APP"
xattr -cr "$APP"

echo "Signing $APP with identity: $SIGN_IDENTITY (Hardened Runtime: $HARDENED_RUNTIME)..."
sign() {
  piece=$1
  plist="$ENTITLEMENTS_DIR/$(printf '%s' "$piece" | shasum | cut -c1-12).plist"
  codesign -d --entitlements - --xml "$piece" > "$plist" 2>/dev/null || true
  if [ "$CONFIGURATION" = Release ]; then
    for key in com.apple.security.get-task-allow com.apple.application-identifier com.apple.developer.team-identifier; do
      /usr/libexec/PlistBuddy -c "Delete :$key" "$plist" >/dev/null 2>&1 || true
    done
  fi
  set -- --force --sign "$SIGN_IDENTITY" --timestamp=none
  if [ -n "$SIGNING_KEYCHAIN" ]; then
    set -- "$@" --keychain "$SIGNING_KEYCHAIN"
  fi
  if [ "$HARDENED_RUNTIME" = YES ]; then
    set -- "$@" --options runtime
  fi
  if [ -s "$plist" ] && /usr/libexec/PlistBuddy -c "Print" "$plist" 2>/dev/null | grep -q " = "; then
    codesign "$@" --entitlements "$plist" "$piece"
  else
    codesign "$@" "$piece"
  fi
}

SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for piece in "$SPARKLE/Versions/B/XPCServices/Installer.xpc" \
  "$SPARKLE/Versions/B/XPCServices/Downloader.xpc" \
  "$SPARKLE/Versions/B/Autoupdate" \
  "$SPARKLE/Versions/B/Updater.app" \
  "$SPARKLE"; do
  if [ -e "$piece" ]; then sign "$piece"; fi
done
for piece in "$APP"/Contents/Frameworks/*; do
  if [ -e "$piece" ] && [ "$piece" != "$SPARKLE" ]; then sign "$piece"; fi
done
if [ -e "$APP/Contents/MacOS/OhMyShot Text Reader" ]; then
  sign "$APP/Contents/MacOS/OhMyShot Text Reader"
fi
for piece in "$APP"/Contents/PlugIns/*.appex; do
  if [ -e "$piece" ]; then sign "$piece"; fi
done
sign "$APP"

codesign --verify --deep --strict "$APP" || fail "code signature verification failed for $APP"
echo "Built and verified: $APP (version $VERSION, build $BUILD)"
echo "Update feed: ${FEED_URL:-disabled}"
codesign -dvv "$APP" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|CodeDirectory)=' || true

REPO=$(detect_github_repo)
TAG=${RELEASE_TAG:-v$VERSION}
TITLE=${RELEASE_TITLE:-$NAME $TAG}
ZIP_PATH="$OUT_DIR/$NAME-$VERSION.zip"
DMG_PATH="$OUT_DIR/$NAME-$VERSION.dmg"
APPCAST_PATH="$OUT_DIR/appcast.xml"

if [ "$DO_ZIP" = 1 ]; then
  rm -f "$ZIP_PATH"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP_PATH"
  echo "Packaged ZIP: $ZIP_PATH"
fi

if [ "$DO_DMG" = 1 ]; then
  rm -f "$DMG_PATH"
  Scripts/make-dmg.sh "$APP" "$DMG_PATH"
fi

if [ -z "$RELEASE_NOTES" ]; then
  RELEASE_NOTES="Signed with fixed local certificate \`$SIGN_IDENTITY\`. In-app Sparkle updates point to \`$REPO\`.

### First-time Install
1. Download \`$(basename "$DMG_PATH")\` and drag \`$NAME.app\` to \`/Applications\`.
2. If macOS Gatekeeper blocks a browser-downloaded build, clear quarantine once:
\`\`\`sh
xattr -cr \"/Applications/$NAME.app\"
\`\`\`
3. Subsequent updates can be installed directly via **Check for Updates…** inside the app."
fi

if [ "$DO_APPCAST" = 1 ]; then
  [ -x "$SPARKLE_BIN/generate_appcast" ] || fail "Sparkle generate_appcast not found at $SPARKLE_BIN/generate_appcast"
  ARCHIVES_DIR="$OUT_DIR/archives"
  rm -rf "$ARCHIVES_DIR"
  mkdir -p "$ARCHIVES_DIR"
  cp "$ZIP_PATH" "$ARCHIVES_DIR/$(basename "$ZIP_PATH")"
  printf '%s\n' "$RELEASE_NOTES" > "$ARCHIVES_DIR/$NAME-$VERSION.md"

  echo "Generating signed Sparkle appcast.xml for $REPO ($TAG)..."
  if [ -n "$SPARKLE_KEY_FILE" ]; then
    set -- --ed-key-file "$SPARKLE_KEY_FILE"
  else
    set -- --account "$SPARKLE_ACCOUNT"
  fi
  "$SPARKLE_BIN/generate_appcast" \
    "$@" \
    --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" \
    --link "https://github.com/$REPO" \
    --embed-release-notes \
    --maximum-deltas 0 \
    -o "$APPCAST_PATH" \
    "$ARCHIVES_DIR"

  grep -q "<sparkle:version>$BUILD</sparkle:version>" "$APPCAST_PATH" \
    || fail "appcast.xml does not list build $BUILD"
  grep -q "sparkle-signatures:" "$APPCAST_PATH" \
    || fail "appcast.xml is not signed (missing sparkle-signatures)"
  grep -q "$NAME-$VERSION\.zip\"[^>]*sparkle:edSignature=" "$APPCAST_PATH" \
    || fail "appcast.xml did not sign $(basename "$ZIP_PATH"): check that SUPublicEDKey matches Sparkle account '$SPARKLE_ACCOUNT'"
  echo "Generated and verified signed appcast: $APPCAST_PATH"
fi

if [ "$DO_PUBLISH" = 1 ]; then
  set -- release create "$TAG" "$DMG_PATH" "$ZIP_PATH" "$APPCAST_PATH"
  set -- "$@" --repo "$REPO"
  if [ "$RELEASE_DRAFT" = 1 ]; then
    set -- "$@" --draft
  fi
  set -- "$@" --title "$TITLE" --notes "$RELEASE_NOTES"
  echo "Publishing GitHub Release $TAG to $REPO..."
  gh "$@"
fi

TARGET_APP="$APP"
if [ "$DO_INSTALL" = 1 ]; then
  DEST="$INSTALL_DIR/$NAME.app"
  if pgrep -x "$NAME" >/dev/null 2>&1; then
    echo "Quitting running $NAME..."
    pkill -x "$NAME" || true
    WAIT_COUNT=0
    while pgrep -x "$NAME" >/dev/null 2>&1; do
      WAIT_COUNT=$((WAIT_COUNT + 1))
      [ "$WAIT_COUNT" -lt 50 ] || fail "timed out waiting for $NAME to quit"
      sleep 0.1
    done
  fi
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  xattr -d com.apple.quarantine "$DEST" 2>/dev/null || true
  codesign --verify --deep --strict "$DEST" || fail "installed app failed signature verification: $DEST"
  TARGET_APP="$DEST"
  echo "Installed: $DEST"
fi

if [ "$DO_LAUNCH" = 1 ]; then
  for attempt in 1 2 3 4 5; do
    if open "$TARGET_APP" 2>/dev/null; then
      echo "Launched: $TARGET_APP"
      exit 0
    fi
    sleep 0.5
  done
  fail "could not launch $TARGET_APP"
fi
