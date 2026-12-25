"""Check the Firestore root certificates embedded in a built iOS app.

The main executable must contain exactly the certificates generated in
LocalPackages, and no file in the app may contain a denied certificate.
"""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
LOCK = ROOT / "Tools/firebase-source-lock.json"
PEM = re.compile(rb"-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----")


def digests(data):
    return {hashlib.sha256(base64.b64decode(b"".join(body.split()))).hexdigest() for body in PEM.findall(data)}


def check(app, roots):
    source = (ROOT / "LocalPackages/firebase-ios-sdk" / roots["path"]).read_text(encoding="ascii")
    expected = digests(bytes.fromhex("".join(re.findall(r"0x([0-9a-f]{2}),", source))))
    main = app / app.stem
    if not main.is_file():
        return [f"{app.stem}: executable missing"]
    errors = []
    denied = set(roots["denied_sha256"])
    if len(expected) != roots["count"] or expected & denied:
        errors.append("LocalPackages: root certificates differ from the lock; run prepare_firebase.py --verify-only")
    for path in sorted(app.rglob("*")):
        if path.is_symlink() or not path.is_file():
            continue
        found = digests(path.read_bytes())
        if found & denied:
            errors.append(f"{path.relative_to(app)}: denied certificates {sorted(found & denied)}")
        if path == main and found != expected:
            errors.append(f"{path.name}: {len(expected - found)} certificates missing, {len(found - expected)} unexpected")
    return errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="path to a built TimeManager.app")
    issues = check(parser.parse_args().app, json.loads(LOCK.read_text())["root_certificates"])
    if issues:
        raise SystemExit("\n".join(issues))
    print("PASS Firestore root certificates: exact match with LocalPackages, none denied")
