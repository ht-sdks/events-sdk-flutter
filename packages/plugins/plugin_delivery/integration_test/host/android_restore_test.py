"""Check notification taps across process death in the disposable Android host."""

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
subprocess.run(["flutter", "build", "apk", "--debug", "-t", "lib/restore_probe.dart"], cwd=app, check=True)
subprocess.run([adb, "-s", device, "install", "-r", str(app / "build/app/outputs/flutter-apk/app-debug.apk")], check=True)
shell("am", "force-stop", package)
launch("offer")
original = shell("pidof", package)
log = wait_for(lambda: shell("run-as", package, "find", ".", "-name", "delivery-restore.log"),
               "Missing Dart probe log")


def events(pid):
    return [line.split(" ", 1)[1] for line in shell("run-as", package, "cat", log).splitlines()
            if line.startswith(pid + " ")]


wait_for(lambda: "ready" in events(original), "Cold launch did not finish")
assert events(original).count("offer") == 1, events(original)
shell("input", "keyevent", "KEYCODE_HOME")


def kill_background_process():
    shell("am", "kill", package)
    return not shell("pidof", package, check=False)


wait_for(kill_background_process, "Android did not kill the background process")
launch()
restored = shell("pidof", package)
assert restored != original, "Expected a new process"
wait_for(lambda: "ready" in events(restored), "Task restoration did not finish")
assert "offer" not in events(restored), events(restored)
launch("offer")
wait_for(lambda: "offer" in events(restored), "Missed the second tap with identical custom data")
assert events(restored).count("offer") == 1, events(restored)
shell("input", "keyevent", "KEYCODE_HOME")
wait_for(kill_background_process, "Android did not kill the restored process")
launch("inbox")
reopened = shell("pidof", package)
wait_for(lambda: "inbox" in events(reopened), "Missed the tap that reopened the saved task")
assert events(reopened).count("inbox") == 1 and "offer" not in events(reopened), events(reopened)
print("Cold launch, task restoration and fresh notification taps passed.")
