#!/usr/bin/env python3
"""Build the flashable KernelSU module zip from module/.

Usage: python3 tools/build.py
Output: dist/ltpo-unlock-<version>.zip

The zip is reproducible: fixed timestamps, fixed file order, LF line
endings checked, scripts marked 0755.
"""
import os
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "module")
DIST = os.path.join(ROOT, "dist")

# module.prop first: some managers read it before anything else.
FILES = [
    "module.prop",
    "customize.sh",
    "config.sh",
    "boot-completed.sh",
    "ltpod.sh",
    "action.sh",
]


def main():
    extra = sorted(set(os.listdir(SRC)) - set(FILES))
    if extra:
        sys.exit(f"module/ has files not listed in tools/build.py: {extra}")

    props = {}
    with open(os.path.join(SRC, "module.prop"), encoding="utf-8") as f:
        for line in f:
            if "=" in line:
                k, v = line.rstrip("\n").split("=", 1)
                props[k] = v
    version = props["version"]

    os.makedirs(DIST, exist_ok=True)
    out = os.path.join(DIST, f"ltpo-unlock-{version}.zip")
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name in FILES:
            with open(os.path.join(SRC, name), "rb") as f:
                data = f.read()
            if b"\r" in data:
                sys.exit(f"{name} has CRLF line endings; Android's shell needs LF")
            info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3  # Unix, so the mode bits below are kept
            mode = 0o100755 if name.endswith(".sh") else 0o100644
            info.external_attr = mode << 16
            z.writestr(info, data)
    print(out)


if __name__ == "__main__":
    main()
