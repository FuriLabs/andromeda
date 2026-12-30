#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Make microG's faked signature consistent in Andromeda's services.jar.

The image fakes PackageInfo.signatures for microG but leaves signingInfo with
microG's real certificate, so apps with a recent Play services library reject
it (FuriLabs/andromeda issue 13). This fills signingInfo too, only in the path
that has already checked that the package is signed by microG and claims
Google's certificate, and only when the caller asked for signingInfo.

usage: patch_services.py ORIGINAL.jar OUTPUT.jar   (needs apktool)
"""
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ENGINE = "com/android/server/pm/ComputerEngine.smali"
METHOD = (".method static synthetic lambda$generatePackageInfo$1("
          "Landroid/content/pm/PackageInfo;Landroid/content/pm/Signature;)V")
OLD = """    iput-object v0, p0, Landroid/content/pm/PackageInfo;->signatures:[Landroid/content/pm/Signature;

    .line 1726
    return-void
.end method"""
NEW = """    iput-object v0, p0, Landroid/content/pm/PackageInfo;->signatures:[Landroid/content/pm/Signature;

    iget-object v1, p0, Landroid/content/pm/PackageInfo;->signingInfo:Landroid/content/pm/SigningInfo;

    if-eqz v1, :furi_done

    :furi_try_start
    new-instance v1, Landroid/content/pm/SigningDetails;

    const/4 v2, 0x3

    invoke-direct {v1, v0, v2}, Landroid/content/pm/SigningDetails;-><init>([Landroid/content/pm/Signature;I)V

    new-instance v2, Landroid/content/pm/SigningInfo;

    invoke-direct {v2, v1}, Landroid/content/pm/SigningInfo;-><init>(Landroid/content/pm/SigningDetails;)V

    iput-object v2, p0, Landroid/content/pm/PackageInfo;->signingInfo:Landroid/content/pm/SigningInfo;
    :furi_try_end
    .catch Ljava/security/cert/CertificateException; {:furi_try_start .. :furi_try_end} :furi_catch

    :furi_done
    return-void

    :furi_catch
    move-exception v1

    const-string v2, "PackageManager"

    const-string v0, "Could not fake signingInfo"

    invoke-static {v2, v0, v1}, Landroid/util/Slog;->w(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I

    return-void
.end method"""


def patch(text):
    if text.count(METHOD) != 1:
        sys.exit("Unknown services.jar: spoofing method not found once")
    start = text.index(METHOD)
    end = text.index(".end method", start) + len(".end method")
    body = text[start:end]
    if body.count(OLD) != 1 or body.count(".locals 2") != 1:
        sys.exit("Unknown services.jar: spoofing method looks different")
    body = body.replace(".locals 2", ".locals 3").replace(OLD, NEW)
    return text[:start] + body + text[end:]


def rebuild(original, output, dex_name, dex):
    """Copy the jar, swapping one dex. Stored entries stay 4-byte aligned."""
    with zipfile.ZipFile(original) as src, zipfile.ZipFile(output, "w") as dst:
        for old in src.infolist():
            data = dex if old.filename == dex_name else src.read(old)
            info = zipfile.ZipInfo(old.filename, old.date_time)
            info.compress_type = old.compress_type
            info.external_attr = old.external_attr
            if info.compress_type == zipfile.ZIP_STORED:
                offset = dst.fp.tell() + 30 + len(info.filename.encode())
                pad = -offset % 4
                if pad:
                    # An extra field is at least 4 bytes: id and length.
                    info.extra = b"\x35\xd9" + pad.to_bytes(2, "little") + bytes(pad)
            dst.writestr(info, data)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    original, output = Path(sys.argv[1]), Path(sys.argv[2])
    with tempfile.TemporaryDirectory() as tmp:
        tree = Path(tmp) / "src"
        subprocess.run(["apktool", "d", "-q", "-f", "-r", original, "-o", tree], check=True)
        found = list(tree.glob("smali*/" + ENGINE))
        if len(found) != 1:
            sys.exit("Unknown services.jar: ComputerEngine not found once")
        found[0].write_text(patch(found[0].read_text()))
        folder = found[0].relative_to(tree).parts[0]
        dex_name = "classes.dex" if folder == "smali" else folder[len("smali_"):] + ".dex"
        built = Path(tmp) / "built.jar"
        subprocess.run(["apktool", "b", "-q", tree, "-o", built], check=True)
        with zipfile.ZipFile(built) as jar:
            rebuild(original, output, dex_name, jar.read(dex_name))
    print(f"{output}: patched {dex_name}")


if __name__ == "__main__":
    main()
