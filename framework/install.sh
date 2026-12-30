#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Puts a patched services.jar over Andromeda's Android image, or takes it off.
# The image itself isn't changed. Run as root on the phone, with Android off.
#   install.sh services-patched.jar [folder with services.odex, .vdex and .art]
# The folder comes from compile.sh. Without it Android runs that code uncompiled.
#   install.sh --remove
set -eu

ORIGINAL=be620fe2917ec46df1aafdb9798a1e561e1375e308f2c71cbb361dba54e81ac5
WORK=/var/lib/andromeda
FRAMEWORK=$WORK/overlay/system/framework
MAIN_INSTALL=/dev/furios/furios-rootfs

die() { echo "$1" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "Run this as root."
[ $# = 1 ] || [ $# = 2 ] || die "usage: $0 services-patched.jar [compiled folder] | --remove"
if [ "$(findmnt -no SOURCE /)" = "$MAIN_INSTALL" ] && [ "${ALLOW_MAIN:-}" != 1 ]; then
    die "This is the main install. Use the test install, or set ALLOW_MAIN=1."
fi
if mountpoint -q "$WORK/rootfs"; then
    die "Android is running. Turn it off in Settings first."
fi

remove() {
    rm -f "$FRAMEWORK/services.jar"
    for name in services.odex services.vdex services.art; do
        rm -f "$FRAMEWORK/oat/arm64/$name"
    done
    rmdir -p --ignore-fail-on-non-empty "$FRAMEWORK/oat/arm64" 2>/dev/null || true
    # rmdir -p may take the empty overlay folder too; Andromeda needs it.
    mkdir -p "$WORK/overlay/vendor"
}

if [ "$1" = --remove ]; then
    remove
    echo "Removed. Android uses its original services.jar again."
    exit 0
fi

[ -f "$1" ] || die "No such file: $1"
if [ $# = 2 ]; then
    for name in services.odex services.vdex services.art; do
        [ -f "$2/$name" ] || die "No such file: $2/$name"
    done
fi
grep -q '^mount_overlays = True' "$WORK/andromeda.cfg" || die "Overlays are off in andromeda.cfg."

# The patch only fits the image it was made from.
image=$(mktemp -d)
trap 'umount "$image" 2>/dev/null || true; rmdir "$image"' EXIT
mount -o ro,loop /usr/share/andromeda-images/system.img "$image"
found=$(sha256sum "$image/system/framework/services.jar" | cut -d' ' -f1)
[ "$found" = "$ORIGINAL" ] || die "Different Android image: patch its own services.jar first."

remove
mkdir -p "$FRAMEWORK/oat/arm64"
install -m 644 "$1" "$FRAMEWORK/services.jar"
for name in services.odex services.vdex services.art; do
    if [ $# = 2 ]; then
        install -m 644 "$2/$name" "$FRAMEWORK/oat/arm64/$name"
    else
        # Hide the original's compiled code (an overlayfs whiteout).
        mknod "$FRAMEWORK/oat/arm64/$name" c 0 0
    fi
done
echo "Installed. Start Android; the first start may be slower."
