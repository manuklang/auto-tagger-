#!/bin/bash
# Builds build/Auto-Tagger.app (release, ad-hoc signed, Homebrew dylibs bundled).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
APP="build/Auto-Tagger.app"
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
ICON_TMP="$(mktemp -d)"
trap 'rm -rf "$ICON_TMP"' EXIT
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
if { otool -L "$BIN"; for l in "$CONTENTS/Frameworks/"*.dylib; do otool -L "$l"; done; } | grep -q '/opt/homebrew'; then
    echo "ERROR: /opt/homebrew reference left in bundle" >&2
    exit 1
fi
codesign --verify --deep --strict "$APP"
echo "OK: $APP"
