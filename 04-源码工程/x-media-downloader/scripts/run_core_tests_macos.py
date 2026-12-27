#!/usr/bin/env python3
"""Compile unmodified production Swift domain files into a native macOS test runner and run them.

Used to execute domain & live ParseEngine tests on machines where an iOS Simulator OS runtime
is not installed. On machines with an iOS Simulator runtime, `xcodebuild test` also runs XMediaDownloaderTests.
"""
from __future__ import annotations

import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "apps" / "ios" / "XMediaDownloader"
OUT_DIR = Path("/tmp/xdl_core_tests_build")
OUT_BIN = OUT_DIR / "xdl_core_runner"

SOURCES = [
    "Core/AppConstants.swift",
    "Core/Models.swift",
    "Core/FileNamer.swift",
    "Core/OrientationPolicy.swift",
    "Core/TweetURLNormalizer.swift",
    "Core/RangeSupport.swift",
    "Core/BridgeValidator.swift",
    "Parse/ParseHTMLParser.swift",
    "Parse/ParseEngine.swift",
    "Parse/MediaAssembler.swift",
    "Persistence/SQLiteDatabase.swift",
    "Persistence/DownloadStore.swift",
    "Snapshot/SnapshotStore.swift",
    "Player/PlayerSession.swift",
    "Diagnostics/DiagnosticsKit.swift",
]


def main():
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    cmd = [
        "swiftc",
        "-parse-as-library",
        "-O",
        "-module-name", "CoreRunner",
        *[str(IOS / s) for s in SOURCES],
        str(ROOT / "tests" / "macos-core-runner" / "main.swift"),
        "-lsqlite3",
        "-o", str(OUT_BIN),
    ]
    print("Compiling production Swift sources for macOS test runner...")
    subprocess.run(cmd, check=True)
    print("Compilation succeeded. Running core tests...\n")
    subprocess.run([str(OUT_BIN), str(ROOT)], check=True)


if __name__ == "__main__":
    main()
