"""Prepare a disposable Flutter app with the real native delivery plugins."""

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
pubspec = app / "pubspec.yaml"
dependencies = f"""dependencies:
  hightouch_events:
    path: "{core}"
  hightouch_delivery:
    path: "{plugin}"
  flutter:"""
pubspec.write_text(
    pubspec.read_text()
    .replace("dependencies:\n  flutter:", dependencies, 1)
    .replace(
        "dev_dependencies:\n",
        "dev_dependencies:\n  integration_test:\n    sdk: flutter\n",
    )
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
subprocess.run(["flutter", "pub", "get"], cwd=app, check=True)
