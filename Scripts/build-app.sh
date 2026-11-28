#!/bin/bash
# Builds build/Auto-Tagger.app (release, ad-hoc signed, Homebrew dylibs bundled).
# The bundle is assembled, signed and verified in a temp dir outside the (iCloud-synced) repo folder, because
# iCloud/Finder add extended attributes and "… 2" copies that break signing; only the verified result is copied in.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEST="build/Auto-Tagger.app"
WORK="$(mktemp -d)"
ICON_TMP="$WORK/icon"
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Auto-Tagger.app"
CONTENTS="$APP/Contents"
EXE="TaggerApp"

echo "==> swift build -c release"
swift build -c release --product "$EXE"
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources" "$CONTENTS/Frameworks"
cp "$BIN_DIR/$EXE" "$CONTENTS/MacOS/$EXE"
cp Resources/Info.plist "$CONTENTS/Info.plist"

# SwiftPM resource bundles (if any) next to the binary.
for b in "$BIN_DIR"/*.bundle; do
    [ -e "$b" ] && cp -R "$b" "$CONTENTS/Resources/"
done

echo "==> icon"
mkdir -p "$ICON_TMP"
swift Scripts/make-icon.swift "$ICON_TMP/icon-1024.png"
ICONSET="$ICON_TMP/AppIcon.iconset"
mkdir "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z $s $s "$ICON_TMP/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$ICON_TMP/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/AppIcon.icns"

echo "==> bundling dylibs"
# Collect every non-system dependency (recursively); system = /usr/lib, /System.
BIN="$CONTENTS/MacOS/$EXE"
non_system_deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/|@)' || true; }

QUEUE=($(non_system_deps "$BIN"))
SEEN=()
while [ ${#QUEUE[@]} -gt 0 ]; do
    dep="${QUEUE[0]}"; QUEUE=("${QUEUE[@]:1}")
    real="$(realpath "$dep")"
    name="$(basename "$dep")"
    case " ${SEEN[*]:-} " in *" $name "*) continue ;; esac
    SEEN+=("$name")
    cp "$real" "$CONTENTS/Frameworks/$name"
    chmod u+w "$CONTENTS/Frameworks/$name"
    for sub in $(non_system_deps "$real"); do QUEUE+=("$sub"); done
done

# Rewrite install names: every reference to a bundled lib becomes @rpath/<name>.
install_name_tool -add_rpath "@executable_path/../Frameworks" "$BIN"
fix_refs() {
    local target="$1"
    for dep in $(non_system_deps "$target"); do
        install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$target"
    done
}
fix_refs "$BIN"
for lib in "$CONTENTS/Frameworks/"*.dylib; do
    install_name_tool -id "@rpath/$(basename "$lib")" "$lib"
    fix_refs "$lib"
done

echo "==> codesign (ad-hoc)"
xattr -cr "$APP"
codesign --force --deep -s - "$APP"

echo "==> verify"
# Capture first: piping into `grep -q` under pipefail can SIGPIPE otool and hide a leftover reference.
# Each otool runs as its own assignment, so a failure is fatal (set -e) instead of hidden in a group.
refs="$(otool -L "$BIN")"
for l in "$CONTENTS/Frameworks/"*.dylib; do refs+=$'\n'"$(otool -L "$l")"; done
if grep -q '/opt/homebrew' <<<"$refs"; then
    echo "ERROR: /opt/homebrew reference left in bundle" >&2
    exit 1
fi
codesign --verify --deep --strict "$APP"

echo "==> copying to $DEST"
mkdir -p build
rm -rf "$DEST"
ditto --noextattr --norsrc "$APP" "$DEST"
xattr -cr "$DEST"
# The authoritative verification ran on the temp copy. The iCloud file provider may re-add Finder metadata to the
# bundle folder at any moment, which makes a strict re-verify here flaky, so a failure is only a warning.
codesign --verify --deep --strict "$DEST" || echo "note: strict verify in iCloud folder failed (file-provider metadata); temp copy verified OK" >&2
echo "OK: $DEST"
