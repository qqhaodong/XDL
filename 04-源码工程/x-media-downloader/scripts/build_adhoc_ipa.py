#!/usr/bin/env python3
"""
Reusable iOS Ad Hoc / manual provisioning IPA builder & signer (no passwords hardcoded).

Usage:
  P12_PASS=... python3 scripts/build_adhoc_ipa.py \
      --p12 /path/to/cert.p12 \
      --profile /path/to/profile.mobileprovision \
      [--bundle-id com.example.app]   # default: taken from profile's Entitlements.application-identifier \
      [--configuration Release]

Outputs a signed .ipa and prints the verified signed .app path (ready for `xcrun devicectl device install app`).
Handles OpenSSL3 PBES2 .p12 -> legacy 3DES conversion in an isolated temp keychain,
fetches the matching WWDR G3 intermediate from Xcode's bundled resources if needed,
and never touches or permanently modifies your login keychain (search list restored on exit).
"""
from __future__ import annotations

import argparse
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IOS_DIR = ROOT / "apps/ios"
SHA1_RE = re.compile(r"SHA-1 hash:\s*([0-9A-Fa-f]+)")


def run(cmd, env=None, check=True, cwd=None):
    p = subprocess.run(cmd, capture_output=True, text=True, env=env, cwd=cwd)
    if check and p.returncode != 0:
        raise RuntimeError(f"Command failed ({p.returncode}): {' '.join(cmd)}\n{p.stdout}\n{p.stderr}")
    return p


def get_profile_dict(profile_path: str) -> dict:
    p = run(["security", "cms", "-D", "-i", profile_path])
    return plistlib.loads(p.stdout.encode("utf-8"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--p12", required=True)
    ap.add_argument("--profile", required=True)
    ap.add_argument("--bundle-id", default=None)
    ap.add_argument("--configuration", default="Release")
    ap.add_argument("--out", default=None)
    ap.add_argument("--display-name", default=None, help="Optional CFBundleDisplayName override so new build is easy to spot on home screen")
    ap.add_argument("--install-udid", default=None, help="If set, install onto connected iPhone via devicectl")
    args = ap.parse_args()

    p12_pass = os.environ.get("P12_PASS")
    if p12_pass is None:
        import getpass
        p12_pass = getpass.getpass("Enter .p12 password: ")

    prof = get_profile_dict(args.profile)
    prof_app_id_full = prof.get("Entitlements", {}).get("application-identifier", "")
    bundle_id = args.bundle_id or (prof_app_id_full.split(".", 1)[1] if "." in prof_app_id_full else prof_app_id_full)
    team_id = (prof.get("TeamIdentifier") or [""])[0]
    get_task_allow = bool(prof.get("Entitlements", {}).get("get-task-allow", False))
    prof_uuid = prof.get("UUID", "xdl_profile")
    prof_name = prof.get("Name", "XDL Profile")

    print(f"Profile: {prof_name} (team={team_id}, expiry={prof.get('ExpirationDate')})")
    print(f"Signing Bundle ID: {bundle_id}, get-task-allow={get_task_allow}")
    if get_task_allow:
        devices = prof.get("ProvisionedDevices", [])
        if args.install_udid and devices and args.install_udid not in devices:
            print(f"WARNING: device UDID {args.install_udid} is NOT in profile ProvisionedDevices!", file=sys.stderr)

    work = Path(tempfile.mkdtemp(prefix="xdl_adhoc_sign_"))
    # Create a dedicated keychain (stored in work dir) so we never pollute login.keychain
    kc_pass = run(["openssl", "rand", "-hex", "16"]).stdout.strip()
    kc = str(work / "sign.keychain-db")

    # Build legacy 3DES p12 for macOS security import compatibility
    run(["openssl", "pkcs12", "-in", args.p12, "-out", str(work / "tmp.pem"), "-nodes", "-passin", f"pass:{p12_pass}"])
    run([
        "openssl", "pkcs12", "-export", "-in", str(work / "tmp.pem"), "-out", str(work / "legacy.p12"),
        "-passout", f"pass:{kc_pass}", "-certpbe", "PBE-SHA1-3DES", "-keypbe", "PBE-SHA1-3DES", "-macalg", "sha1"
    ])
    os.chmod(work / "tmp.pem", 0o600)
    (work / "tmp.pem").unlink(missing_ok=True)

    run(["security", "create-keychain", "-p", kc_pass, kc])
    run(["security", "unlock-keychain", "-p", kc_pass, kc])
    run(["security", "set-keychain-settings", "-lut", "86400", kc])

    # Collect Apple root and WWDR intermediates from system keychains + Xcode bundled certs
    pem_all = ""
    for kp in ["/Library/Keychains/System.keychain", "/System/Library/Keychains/SystemRootCertificates.keychain"]:
        pem_all += run(["security", "find-certificate", "-a", "-p", kp]).stdout + "\n"
    ca_blocks = []
    for b in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", pem_all, re.S):
        subj = subprocess.run(["openssl", "x509", "-noout", "-subject"], input=b, capture_output=True, text=True).stdout
        if "Apple Root CA" in subj or "Apple Worldwide Developer Relations" in subj:
            ca_blocks.append(b)

    # Find all local Xcode bundled WWDR intermediates (including AppleWWDRCA-2030.cer G3) so G3/G6 chains resolve
    for cert_file in Path("/Applications/Xcode.app/Contents").rglob("*.cer"):
        if "WWDRCA" in cert_file.name:
            p = subprocess.run(["openssl", "x509", "-inform", "DER", "-in", str(cert_file), "-outform", "PEM"], capture_output=True, text=True)
            if p.returncode == 0:
                subj = subprocess.run(["openssl", "x509", "-noout", "-subject"], input=p.stdout, capture_output=True, text=True).stdout
                if "Apple Worldwide Developer Relations" in subj:
                    ca_blocks.append(p.stdout.strip())

    ca_file = work / "ca.pem"
    ca_file.write_text("\n".join(dict.fromkeys(ca_blocks)))
    run(["security", "import", str(ca_file), "-k", kc])
    run(["security", "import", str(work / "legacy.p12"), "-k", kc, "-P", kc_pass, "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"])
    run(["security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", kc_pass, kc])

    # Leaf cert SHA-1 fingerprint from p12 directly (most reliable)
    certs_pem = run(["openssl", "pkcs12", "-in", args.p12, "-nokeys", "-passin", f"pass:{p12_pass}"]).stdout
    first_cert = certs_pem[certs_pem.index("-----BEGIN CERTIFICATE-----"):]
    first_cert = first_cert[: first_cert.index("-----END CERTIFICATE-----") + len("-----END CERTIFICATE-----")]
    (work / "leaf.pem").write_text(first_cert)
    leaf_der = subprocess.run(["openssl", "x509", "-in", str(work / "leaf.pem"), "-outform", "DER"], capture_output=True, check=True).stdout
    import hashlib
    sha1 = hashlib.sha1(leaf_der).hexdigest().upper()

    orig_search = run(["security", "list-keychains", "-d", "user"]).stdout
    orig_paths = [x.strip().strip('"') for x in orig_search.splitlines() if x.strip().strip('"').endswith((".keychain", ".keychain-db"))]
    new_paths = [p for p in orig_paths if p != kc] + [kc]
    run(["security", "list-keychains", "-d", "user", "-s"] + new_paths)

    # Install profile to standard directory so Xcode can also use it if desired
    std_prof_dir = Path.home() / "Library/MobileDevice/Provisioning Profiles"
    std_prof_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy(args.profile, std_prof_dir / f"{prof_uuid}.mobileprovision")

    try:
        # Build unsigned Release/selected configuration for iphoneos
        build_env = dict(os.environ)
        build_env["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
        subprocess.run([
            "xcodebuild", "-project", str(IOS_DIR / "XMediaDownloader.xcodeproj"),
            "-scheme", "XMediaDownloader", "-configuration", args.configuration,
            "-sdk", "iphoneos", "-destination", "generic/platform=iOS",
            f"PRODUCT_BUNDLE_IDENTIFIER={bundle_id}",
            "CODE_SIGNING_ALLOWED=NO", "build"
        ], cwd=str(IOS_DIR), env=build_env, capture_output=True, text=True, check=True)
        settings = run([
            "xcodebuild", "-project", str(IOS_DIR / "XMediaDownloader.xcodeproj"),
            "-scheme", "XMediaDownloader", "-configuration", args.configuration,
            "-sdk", "iphoneos", "-destination", "generic/platform=iOS", "-showBuildSettings"
        ], cwd=str(IOS_DIR), env=build_env).stdout
        bdir = [l.split("=", 1)[1].strip() for l in settings.splitlines() if " BUILT_PRODUCTS_DIR = " in l][-1]
        src_app = Path(bdir) / "XMediaDownloader.app"

        pkg = work / "pkg"
        payload_app = pkg / "Payload" / "XMediaDownloader.app"
        payload_app.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(src_app, payload_app)
        shutil.copy(args.profile, payload_app / "embedded.mobileprovision")
        if args.display_name:
            info_plist = payload_app / "Info.plist"
            info_d = plistlib.loads(info_plist.read_bytes())
            info_d["CFBundleDisplayName"] = args.display_name
            info_plist.write_bytes(plistlib.dumps(info_d, fmt=plistlib.FMT_XML))

        # Write minimal matching entitlements
        ent = {
            "application-identifier": f"{team_id}.{bundle_id}",
            "com.apple.developer.team-identifier": team_id,
            "get-task-allow": get_task_allow,
        }
        ent_file = work / "ent.plist"
        ent_file.write_bytes(plistlib.dumps(ent, fmt=plistlib.FMT_XML))

        run(["security", "unlock-keychain", "-p", kc_pass, kc])
        for nested in sorted(payload_app.rglob("*"), key=lambda p: len(str(p)), reverse=True):
            if nested.suffix in (".framework", ".dylib", ".appex"):
                run(["codesign", "--force", "--sign", sha1, "--keychain", kc, "--timestamp=none", str(nested)])
        run(["codesign", "--force", "--sign", sha1, "--keychain", kc, "--entitlements", str(ent_file), "--timestamp=none", str(payload_app)])
        run(["codesign", "--verify", "--deep", "--strict", str(payload_app)])

        out_ipa = Path(args.out) if args.out else (ROOT.parent.parent / "05-安装包与发布产物" / "XMediaDownloader-iOS16-AdHoc-signed.ipa") if (ROOT.parent.parent / "05-安装包与发布产物").is_dir() else (ROOT / "dist" / "XMediaDownloader-iOS16-AdHoc-signed.ipa")
        out_ipa.parent.mkdir(parents=True, exist_ok=True)
        if out_ipa.exists():
            out_ipa.unlink()
        with zipfile.ZipFile(out_ipa, "w", compression=zipfile.ZIP_DEFLATED) as z:
            for f in (pkg / "Payload").rglob("*"):
                if f.is_file():
                    z.write(f, f.relative_to(pkg).as_posix())

        # Persist signed .app into stable /tmp path (temp keychain needed for future signing only; app signature is self-contained)
        stable_app_dir = Path("/tmp/xdl_adhoc_last_signed")
        if stable_app_dir.exists():
            shutil.rmtree(stable_app_dir)
        shutil.copytree(payload_app, stable_app_dir / "XMediaDownloader.app")

        print(f"SIGNED_IPA={out_ipa}")
        print(f"SIGNED_APP={stable_app_dir / 'XMediaDownloader.app'}")
        print("SIGN_AND_VERIFY_OK")

        if args.install_udid:
            p = run(["xcrun", "devicectl", "device", "install", "app", "--device", args.install_udid, str(stable_app_dir / "XMediaDownloader.app")], check=False)
            print(p.stdout)
            if p.returncode != 0:
                print(p.stderr, file=sys.stderr)
                sys.exit(p.returncode)
            print("DEVICE_INSTALL_OK")
    finally:
        # Restore original user keychain search list and delete temporary keychain
        if orig_paths:
            run(["security", "list-keychains", "-d", "user", "-s"] + orig_paths, check=False)
        run(["security", "delete-keychain", kc], check=False)


if __name__ == "__main__":
    main()
