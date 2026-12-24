#!/usr/bin/env python3
"""Prepare pinned, unmodified client libraries; run before building a host."""
import argparse
import hashlib
import os
from pathlib import Path
import shutil
import tempfile
import urllib.request
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path(os.environ.get("VAYU_CACHE", ROOT / "build" / "downloads"))
RELEASE = "https://github.com/XTLS/libXray/releases/download/v26.12.22"
DIGESTS = {
    "apple-cgo": "ad08b4efd2f47db48256fb65e0efa2d5b70ebfe6072cfc0f5273320d760c5de2",
    "android": "7625550ef0fae72b5687caf4966bb85341fd0f040c70b51d1e3aadbaac300c00",
    "windows-x64": "67f8c14f3b6603e8fb592883f47fc1c4435f994fa5ffd13fa160d9967c693d11",
    "linux-x64": "6a949bde8bcfa882574c83b986a9a13bde23b1f48cad94045b62e6accfb0dea1",
    "wintun": "07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51",
}
APPLE = "libxray-apple-cgo/LibXray.xcframework"
FILES = {
    "android": [("android", "libxray-android/libXray.aar", "android/app/libs/libXray.aar")],
    "macos": [("apple-cgo", f"{APPLE}/macos-arm64_x86_64/libXray.a", "mac/libXray.a")],
    "ios": [
        ("apple-cgo", f"{APPLE}/ios-arm64/libXray.a", "ios/Native/iphoneos/libXray.a"),
        ("apple-cgo", f"{APPLE}/ios-arm64_x86_64-simulator/libXray.a", "ios/Native/iphonesimulator/libXray.a"),
    ],
    "linux": [("linux-x64", "libxray-linux-x64/libXray.so", "linux/native/libXray.so")],
    "windows": [
        ("windows-x64", "libxray-windows-x64/libXray.dll", "windows/native/libXray.dll"),
        ("wintun", "wintun/bin/amd64/wintun.dll", "windows/native/wintun.dll"),
        ("wintun", "wintun/LICENSE.txt", "windows/native/Wintun-LICENSE.txt"),
    ],
}


def checksum(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def archive(key):
    url = ("https://www.wintun.net/builds/wintun-0.14.1.zip" if key == "wintun"
           else f"{RELEASE}/libxray-{key}.zip")
    target = CACHE / url.split("/")[-1]
    if target.is_file() and checksum(target) == DIGESTS[key]:
        return target
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        download = Path(tmp) / "download.zip"
        with urllib.request.urlopen(url, timeout=100) as response, download.open("wb") as out:
            shutil.copyfileobj(response, out)
        if checksum(download) != DIGESTS[key]:
            raise SystemExit(f"SHA-256 mismatch for {target.name}")
        os.replace(download, target)
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hosts", nargs="+", choices=[*FILES, "all"])
    hosts = parser.parse_args().hosts
    CACHE.mkdir(parents=True, exist_ok=True)
    archives = {}
    for host in (FILES if "all" in hosts else hosts):
        for key, entry, relative in FILES[host]:
            if key not in archives:
                archives[key] = archive(key)
            destination = ROOT / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            with ZipFile(archives[key]) as z, z.open(entry) as source:
                with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
                    staged = Path(tmp) / "library"
                    with staged.open("wb") as out:
                        shutil.copyfileobj(source, out)
                    os.replace(staged, destination)
            print(f"Verified {relative}")


if __name__ == "__main__":
    main()
