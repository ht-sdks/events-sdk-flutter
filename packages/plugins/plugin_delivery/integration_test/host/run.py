"""Run the Flutter integration test and deliver OS fixtures at its ready signal."""

import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("app")
parser.add_argument("device")
parser.add_argument(
    "--tap-ios",
    action="store_true",
    help="Also wait for a tap on the fixture notification in Notification Center",
)
args = parser.parse_args()
app, device = args.app, args.device
process = subprocess.Popen(
    [
        "flutter",
        "test",
        "-d",
        device,
        "--dart-define=INJECT_PUSH=true",
        f"--dart-define=TAP_IOS={'true' if args.tap_ios else 'false'}",
        "integration_test/delivery_test.dart",
        "--reporter",
        "expanded",
    ],
    cwd=app,
    stdout=subprocess.PIPE,
    stderr=subprocess.STDOUT,
    text=True,
)
try:
    for line in process.stdout:
        print(line, end="", flush=True)
        if "LOCAL_IOS_PUSH visible" in line:
            payload = {
                "aps": {"alert": {"title": "Local offer", "body": "Tap to open"}},
                "hightouch": {
                    "messageId": "tap-1",
                    "defaultAction": {"type": "viewOffer", "data": "offer-7"},
                    "customData": {"route": "shop"},
                },
            }
            subprocess.run(
                [
                    "xcrun",
                    "simctl",
                    "push",
                    device,
                    "com.hightouch.flutter.deliveryTestApp",
                    "-",
                ],
                input=json.dumps(payload),
                text=True,
                check=True,
            )
        if "LOCAL_ANDROID_GRANT" in line:
            adb = shutil.which("adb") or str(
                Path(os.environ["ANDROID_HOME"]) / "platform-tools/adb"
            )
            subprocess.run(
                [
                    adb,
                    "-s",
                    device,
                    "shell",
                    "pm",
                    "grant",
                    "com.hightouch.flutter.delivery_test_app",
                    "android.permission.POST_NOTIFICATIONS",
                ],
                check=True,
            )
finally:
    if process.poll() is None and sys.exc_info()[0] is not None:
        process.terminate()
    status = process.wait()
sys.exit(status)
