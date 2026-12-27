#!/usr/bin/env python3
"""Sync shared JS injection scripts, SQL DDL and licenses into iOS & HarmonyOS bundles."""
from __future__ import annotations

import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHARED_SCRIPTS = ROOT / "shared" / "scripts"
SHARED_SPECS = ROOT / "shared" / "specs"
SHARED_LICENSES = ROOT / "shared" / "licenses"

IOS_SCRIPTS_DIR = ROOT / "apps/ios/XMediaDownloader/Web/Resources/Scripts"
IOS_RESOURCE_DIR = ROOT / "apps/ios/XMediaDownloader/Resources"
HARMONY_RAW_SCRIPTS = ROOT / "apps/harmony/entry/src/main/resources/rawfile/scripts"
HARMONY_RAW_ROOT = ROOT / "apps/harmony/entry/src/main/resources/rawfile"


def main():
    for d in (IOS_SCRIPTS_DIR, IOS_RESOURCE_DIR, HARMONY_RAW_SCRIPTS):
        d.mkdir(parents=True, exist_ok=True)

    scripts = sorted(SHARED_SCRIPTS.glob("*.js"))
    for src in scripts:
        shutil.copy2(src, IOS_SCRIPTS_DIR / src.name)
        shutil.copy2(src, HARMONY_RAW_SCRIPTS / src.name)

    ddl = SHARED_SPECS / "db-schema-v1.sql"
    shutil.copy2(ddl, IOS_RESOURCE_DIR / "db-schema-v1.sql")
    shutil.copy2(ddl, HARMONY_RAW_ROOT / "db-schema-v1.sql")

    if SHARED_LICENSES.exists():
        h_lic = HARMONY_RAW_ROOT / "licenses"
        h_lic.mkdir(parents=True, exist_ok=True)
        for f in SHARED_LICENSES.glob("*"):
            if f.is_file():
                shutil.copy2(f, IOS_RESOURCE_DIR / f.name)
                shutil.copy2(f, h_lic / f.name)

    print(f"Synced {len(scripts)} JS scripts + DDL to iOS & HarmonyOS targets.")


if __name__ == "__main__":
    main()
