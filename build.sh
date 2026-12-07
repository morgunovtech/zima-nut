#!/bin/sh
# Builds zima-nut.raw, the ZimaOS module that "zpkg install" takes: a systemd-sysext image (squashfs
# of /usr) with the scripts in /usr/share/zima-nut and zima-nut.service, which zpkg starts.
#   ./build.sh [out-dir]   (default: dist) — on Linux, needs squashfs-tools
#   ./build.sh --version   prints the version, the first "## x.y.z" of CHANGELOG.md
# zpkg takes the image only as <name>.raw with usr/lib/extension-release.d/extension-release.<name>
# inside and a usr/share/casaos/modules/<name>.json; <name> is also the Mod-Store entry. The scripts
# run on any CPU, so the image carries no ARCHITECTURE: one file for amd64 and arm64.
# The same commit gives the same bytes: fixed modes, root owner, timestamps from SOURCE_DATE_EPOCH.
set -eu
cd "$(dirname "$0")"
NAME=zima-nut
VERSION="$(sed -n 's/^## \([0-9][0-9.]*\) .*/\1/p' CHANGELOG.md | head -n 1)"
[ -n "$VERSION" ] || { echo "no version in CHANGELOG.md" >&2; exit 1; }
[ "${1:-}" != --version ] || { echo "$VERSION"; exit 0; }
OUT="${1:-dist}"
command -v mksquashfs >/dev/null || { echo "mksquashfs not found: install squashfs-tools" >&2; exit 1; }

SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct 2>/dev/null || echo 0)}"
export SOURCE_DATE_EPOCH
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/usr/share/$NAME" "$STAGE/usr/lib/systemd/system" \
  "$STAGE/usr/lib/extension-release.d" "$STAGE/usr/share/casaos/modules"
cp install.sh poweroff.sh upssched-cmd.sh settings.example.env "$STAGE/usr/share/$NAME/"
# VERSION tells install.sh --heal whether the module is newer than the scripts it runs.
echo "$VERSION" >"$STAGE/usr/share/$NAME/VERSION"
cp module/$NAME.service "$STAGE/usr/lib/systemd/system/"
cp module/$NAME.json "$STAGE/usr/share/casaos/modules/"
# ID=_any: the image stays mergeable across ZimaOS updates.
printf 'ID=_any\nSYSEXT_VERSION_ID=%s\n' "$VERSION" >"$STAGE/usr/lib/extension-release.d/extension-release.$NAME"

# Modes do not depend on the checkout's umask: folders and scripts 0755, the rest 0644.
find "$STAGE" -type d -exec chmod 0755 {} +
find "$STAGE" -type f -exec chmod 0644 {} +
chmod 0755 "$STAGE/usr/share/$NAME/"*.sh
find "$STAGE" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

mkdir -p "$OUT"
rm -f "$OUT/$NAME.raw" "$OUT/$NAME.raw.sha256"
# gzip: the ZimaOS kernel has no xz or zstd for squashfs.
mksquashfs "$STAGE" "$OUT/$NAME.raw" -all-root -comp gzip -noappend -no-progress -no-xattrs >/dev/null
(cd "$OUT" && sha256sum "$NAME.raw" >"$NAME.raw.sha256")
echo "built $OUT/$NAME.raw: zima-nut $VERSION, $(wc -c <"$OUT/$NAME.raw" | tr -d ' ') bytes"
cat "$OUT/$NAME.raw.sha256"
