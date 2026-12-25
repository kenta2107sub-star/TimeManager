"""Check TimeManager's own UserDefaults declarations in a built iOS app."""

import argparse
from pathlib import Path
import plistlib


# Record and ScreenTimeService use standard defaults in the app. The app and
# each extension exchange settings or schedules through the App Group.
REQUIRED = {
    "TimeManager": {"CA92.1", "1C8F.1"},
    "TimeManagerWidget": {"1C8F.1"},
    "TimeManagerScreenTimeMonitor": {"1C8F.1"},
    "TimeManagerActivityReport": {"1C8F.1"},
}


def check(app):
    errors = []
    for name, required in REQUIRED.items():
        bundle = app if name == "TimeManager" else app / "PlugIns" / (name + ".appex")
        # A manifest in an SDK resource bundle only covers that SDK.
        manifest = bundle / "PrivacyInfo.xcprivacy"
        if not (bundle / name).is_file():
            errors.append(f"{name}: executable missing")
            continue
        if not manifest.is_file():
            errors.append(f"{name}: bundle manifest missing")
            continue
        with manifest.open("rb") as fp:
            entries = plistlib.load(fp).get("NSPrivacyAccessedAPITypes", [])
        reasons = [entry.get("NSPrivacyAccessedAPITypeReasons") for entry in entries
                   if entry.get("NSPrivacyAccessedAPIType") == "NSPrivacyAccessedAPICategoryUserDefaults"]
        if len(reasons) != 1 or not isinstance(reasons[0], list) or set(reasons[0]) != required:
            errors.append(f"{name}: check UserDefaults usage and declared reasons")
    return errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="path to a built TimeManager.app")
    issues = check(parser.parse_args().app)
    if issues:
        raise SystemExit("\n".join(issues))
    print("PASS UserDefaults declarations in app and three extensions")
