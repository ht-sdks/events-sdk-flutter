"""Prepare a disposable Flutter app with the real native delivery plugins."""

import json
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

fixture = Path(__file__).resolve().parent
plugin = fixture.parent.parent
core = plugin.parents[1] / "core"
app = Path(sys.argv[1]).resolve()
if app.exists() and any(app.iterdir()):
    raise SystemExit("Choose a new or empty directory for the test host")
subprocess.run(
    [
        "flutter",
        "create",
        "--no-pub",
        "--platforms=ios,android",
        "--org",
        "com.hightouch.flutter",
        "--project-name",
        "delivery_test_app",
        str(app),
    ],
    check=True,
)
subprocess.run(
    [
        "flutter", "pub", "add",
        "hightouch_events:" + json.dumps({"path": str(core)}),
        "hightouch_delivery:" + json.dumps({"path": str(plugin)}),
        "dev:integration_test:" + json.dumps({"sdk": "flutter"}),
    ],
    cwd=app,
    check=True,
)
shutil.copy(fixture / "AppDelegate.swift", app / "ios/Runner/AppDelegate.swift")
plist = app / "ios/Runner/Info.plist"
info = plistlib.loads(plist.read_bytes())
info["UIBackgroundModes"] = ["remote-notification"]
plist.write_bytes(plistlib.dumps(info))
(app / "ios/Runner/Runner.entitlements").write_bytes(
    plistlib.dumps({"aps-environment": "development"})
)
project = app / "ios/Runner.xcodeproj/project.pbxproj"
project.write_text(
    project.read_text().replace(
        "INFOPLIST_FILE = Runner/Info.plist;",
        "CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;\n\t\t\t\tINFOPLIST_FILE = Runner/Info.plist;",
    )
)
kotlin = next((app / "android/app/src/main/kotlin").rglob("MainActivity.kt")).parent
shutil.copy(fixture / "DeliveryApplication.kt", kotlin)
shutil.copy(fixture / "MainActivity.kt", kotlin)
manifest = app / "android/app/src/main/AndroidManifest.xml"
manifest.write_text(
    manifest.read_text().replace(
        'android:name="${applicationName}"',
        'android:name=".DeliveryApplication" android:usesCleartextTraffic="true"',
    )
)
gradle = app / "android/build.gradle.kts"
gradle.write_text(
    gradle.read_text().replace(
        "mavenCentral()",
        """mavenCentral()
        maven("https://jitpack.io") { content { includeGroup("com.github.ht-sdks.events-sdk-kotlin") } }""",
    )
)
(app / "integration_test").mkdir()
shutil.copy(plugin / "integration_test/delivery_test.dart", app / "integration_test")
