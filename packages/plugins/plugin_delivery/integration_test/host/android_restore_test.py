"""Check notification taps, process restoration and rich images in a release APK."""

import json
import os
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

app = Path(sys.argv[1]).resolve()
device = sys.argv[2]
package = "com.hightouch.flutter.delivery_test_app"
adb = shutil.which("adb") or str(Path(os.environ["ANDROID_HOME"]) / "platform-tools/adb")


def shell(*args, check=True):
    return subprocess.run(
        [adb, "-s", device, "shell", shlex.join(args)],
        check=check, text=True, capture_output=True
    ).stdout.strip()


def launch(route=None):
    args = ["am", "start", "-W", "-a", "android.intent.action.MAIN",
            "-c", "android.intent.category.LAUNCHER", "-f", "0x30000000",
            "-n", package + "/.MainActivity"]
    if route is not None:
        args += ["--es", "com.hightouch.analytics.kotlin.push.customData",
                 json.dumps({"route": route})]
    shell(*args)


def wait_for(read, reason):
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        value = read()
        if value:
            return value
        time.sleep(0.2)
    raise AssertionError(reason)


shutil.copy(Path(__file__).with_name("restore_probe.dart"), app / "lib/restore_probe.dart")
subprocess.run(["flutter", "build", "apk", "--release", "-t", "lib/restore_probe.dart"], cwd=app, check=True)
subprocess.run([adb, "-s", device, "install", "-r", str(app / "build/app/outputs/flutter-apk/app-release.apk")], check=True)
shell("am", "force-stop", package)
launch("offer")
original = shell("pidof", package)


def events(pid):
    output = shell("logcat", "-d", "--pid=" + pid, "-v", "raw", "flutter:I", "*:S")
    return [line.removeprefix("DELIVERY_RESTORE ") for line in output.splitlines()
            if line.startswith("DELIVERY_RESTORE ")]


wait_for(lambda: {"ready", "offer"}.issubset(events(original)), "Cold launch did not deliver the tap")
assert events(original).count("offer") == 1, events(original)


def kill_background_process():
    shell("am", "start", "-W", "-a", "android.intent.action.MAIN", "-c", "android.intent.category.HOME")

    def kill():
        shell("am", "kill", package)
        return not shell("pidof", package, check=False)

    wait_for(kill, "Android did not kill the background process")


kill_background_process()
launch()
restored = shell("pidof", package)
assert restored != original, "Expected a new process"
wait_for(lambda: "ready" in events(restored), "Task restoration did not finish")
assert "offer" not in events(restored), events(restored)
launch("offer")
wait_for(lambda: "offer" in events(restored), "Missed the second tap with identical custom data")
assert events(restored).count("offer") == 1, events(restored)
kill_background_process()
launch("inbox")
reopened = shell("pidof", package)
wait_for(lambda: "inbox" in events(reopened), "Missed the tap that reopened the saved task")
assert events(reopened).count("inbox") == 1 and "offer" not in events(reopened), events(reopened)

shell("pm", "grant", package, "android.permission.POST_NOTIFICATIONS")
launch("test-rich-push")


def rich_notification():
    keys = shell("cmd", "notification", "list").splitlines()
    return next((key for key in keys if f"|{package}|" in key and f"|release-media-{reopened}|" in key), None)


key = wait_for(rich_notification, "WorkManager did not post the rich notification")
assert "BigPictureStyle" in shell("cmd", "notification", "get", key), "Notification has no image"
shell("am", "force-stop", package)
print("Cold launch, task restoration, fresh taps and rich notification rendering passed.")
