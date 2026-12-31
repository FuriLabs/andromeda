#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Compiles the patched services.jar with Android's own compiler, with the same
# settings as the original. Run as root on the phone, after install.sh, with
# Android on. Then run install.sh again with the folder this fills.
#   compile.sh OUTPUT-FOLDER
set -eu

[ "$(id -u)" = 0 ] || { echo "Run this as root." >&2; exit 1; }
[ $# = 1 ] || { echo "usage: $0 output-folder" >&2; exit 1; }
mkdir -p "$1"

android() {
    lxc-attach -P /var/lib/andromeda/lxc -n andromeda --clear-env -- /system/bin/sh -c "$1"
}

# shellcheck disable=SC2016
android '
set -e
out=/data/local/tmp/services-build
rm -rf $out; mkdir -p $out
# The compiler needs the same class paths as the running system.
tr "\0" "\n" < /proc/$(pidof system_server)/environ |
    grep -E "^(DEX2OATBOOTCLASSPATH|BOOTCLASSPATH|ANDROID_[A-Z0-9_]*)=" > $out/env
while IFS= read -r line; do export "$line"; done < $out/env
/apex/com.android.art/bin/dex2oat64 \
    --dex-file=/system/framework/services.jar \
    --dex-location=/system/framework/services.jar \
    --oat-file=$out/services.odex --output-vdex=$out/services.vdex \
    --app-image-file=$out/services.art \
    --instruction-set=arm64 --compiler-filter=speed \
    --profile-file=/system/framework/services.jar.prof \
    "--class-loader-context=PCL[/system/framework/com.android.location.provider.jar]" \
    --compilation-reason=prebuilt'
for name in services.odex services.vdex services.art; do
    android "cat /data/local/tmp/services-build/$name" > "$1/$name"
done
android 'rm -rf /data/local/tmp/services-build'
ls -l "$1"
