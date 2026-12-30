---
name: lab-test
description: Run the Snag Mac app and an SDK together against real traffic, next to the Snag the user has open and without touching it. Use for stress, crash, CPU and memory checks, for network loss or restarts, for a change to hooks, connections, queues or lists, and whenever the user asks whether something was really tested on a simulator, an emulator or in the app.
---

# Test in a lab

Unit tests missed every crash and most of the connection bugs in this project. Real traffic from a real app found them. The lab is a copy of the repository with its own port and Bonjour service, so it can run while the user works in their own Snag.

## Do not touch

- The user's running Snag, its data (`~/Library/Application Support/Snag`) and its preferences. Never quit it without asking.
- Simulators and emulators the user has open. Create your own and delete it at the end.
- The Mac's network, sleep and power settings. Cut the network inside the emulator (airplane mode), or stop the lab's Mac app.

## 1. Make the copy and build it

```bash
scripts/make-lab <scratch>/lab        # again after every change
cd <scratch>/lab/Snag
xcodebuild -project mac/Snag.xcodeproj -scheme Snag -configuration Release -derivedDataPath <scratch>/dd-mac \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build
codesign --force --deep --sign - <scratch>/dd-mac/Build/Products/Release/Snag.app
```

Measure a Release build. A Debug build is several times slower.

## 2. Start the lab's Mac app with its own home

```bash
mkdir -p <scratch>/home/Library/Preferences "<scratch>/home/Library/Application Support"
HOME=<scratch>/home CFFIXED_USER_HOME=<scratch>/home <scratch>/dd-mac/Build/Products/Release/Snag.app/Contents/MacOS/Snag &
export SNAG_QUERY_SOCKET="<scratch>/home/Library/Application Support/Snag/query.sock"
scripts/snag-query status
```

- Start the binary itself. `open` would bring the user's Snag to the front.
- Keep this home between runs. A new one is a new identity, and the Android SDK then refuses the Mac.
- Only one lab Mac app at a time: a leftover one keeps port 53445. Have your script kill it on exit, also when the script fails.

## 3. Start an app

Build the example app from the lab copy, or add a small screen there that sends the traffic you need. Files you add to the copy never reach the repository.

- iOS: `example/ios/example.xcodeproj`, scheme `example`, on a simulator you created.
- Android: `example/android`, on an emulator you created. Install with `adb install -g`, which grants the local network permission; `pm clear` takes it away again. Reach a server on this Mac at `10.0.2.2`. Start a screen by name with `am start -n`.

**Before you trust any result, see the app connected**: `scripts/snag-query devices` lists it, and one request shows up in `requests`. A test without a connection passes and proves nothing.

## 4. What to send

- Every way a request can end: JSON, POST body, picture, 500, empty 204, redirect, stream in pieces, a body of several MB, cancelled by the app, connection lost in the middle of the body. On iOS also a background session.
- Many at once for about a minute, then nothing for a few seconds: CPU has to return to almost zero.
- Faults, one at a time: app to the background and back, Mac app killed and reopened, airplane mode on and off, rotation, `Snag.start` called again during traffic.

## 5. What to check

- The app got every response unchanged: compare sizes and status codes in the app itself.
- Snag shows each request once, with the right status, a sensible duration, and none left waiting. It lists at most 3,000 (`--limit 3000`): the last 2,000 requests of an app and 1,000 more for images, video and audio.
- Same process id from start to end. No new report in `~/Library/Logs/DiagnosticReports`, and nothing about the app in `adb logcat -b crash` or `ANR in`. The emulator's own services crash by themselves; look at the process name.
- CPU and memory of both sides, sampled every few seconds. `scripts/sdk-benchmark` compares the app with and without the SDK.
- For a crash fix, run the version without the fix too and see it crash.

Requests are lost by design while nothing is connected: the SDK keeps the newest 500 packets, and a restart of the SDK drops what the old instance still held.

## 6. Clean up

Stop the lab's Mac app, delete the simulator or emulator you created, and check with `pgrep -fl Snag` that only the user's app is left. Report what was tested, on which system versions, and what was not.
