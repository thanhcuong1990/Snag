# Snag

A network debugger. An SDK inside an iOS, Android or React Native app sends its requests and logs over the local network to a Mac app that shows them. This repository is public: keep real traffic, tokens, customer names and private app names out of code, tests, screenshots and commit messages.

## Where things are

| Path | What it is |
|---|---|
| `mac/` | The Mac app (Swift 6, AppKit and SwiftUI). `SnagTests` holds unit tests, `SnagUITests` UI tests |
| `ios/` | The iOS SDK, built by the root `Package.swift`; tests in `ios/Tests` |
| `android/snag/` | The Android SDK (Kotlin, an OkHttp interceptor) |
| `react-native-snag/` | Wraps both SDKs for React Native |
| `example/` | Example apps built with the SDKs in this repository |
| `scripts/snag-query` | Reads what a running Snag captured; also an MCP server |
| `docs/`, `README.md` | User documentation. Update it with any change a user can see |

The Mac app and both SDKs share one message format. A change to it needs all three, and an old SDK must keep working with a new Mac app and the other way round. The Android and iOS simulators of conditions (`SnagSimulator`) run the same test cases: change both.

## Build and test

```bash
scripts/verify_build.sh mac|ios|android        # fails on any warning
swift test                                     # iOS SDK
python3 -m unittest discover -s scripts/tests  # snag-query run
cd android && ./gradlew :snag:testDebugUnitTest
xcodebuild test -project mac/Snag.xcodeproj -scheme Snag -destination platform=macOS \
  -only-testing:SnagTests CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
```

- UI tests launch their own copy of the app: leave out `-only-testing` and sign with `CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual`.
- `mac/SnagTests` lists its files in `project.pbxproj`. A new test file must be added there or it never runs. The app's own folders are synchronized and need nothing.
- To fix a bug, write the test first and see it fail for the reason you expect. Several tests here first failed because of the test itself.
- A debug build of the iOS SDK starts Snag and captures output by itself, also in `swift test`. A test of that state has to set it first: it differs between a machine with a running Snag and GitHub.
- `android.util` classes such as `Base64` do not work in Android unit tests.
- A test server must send the next piece of a response only after the one before it. Timers alone reorder the pieces on a busy CI machine.
- A change to a system hook, a connection, a queue or a list needs more than unit tests: use the `lab-test` skill (`.claude/skills/lab-test/SKILL.md`).

## Rules that prevent bugs seen here

**Any SDK**
- The SDK must never crash, block or slow the app it is in. Bound every queue and buffer, and take times on the calling thread, not in a queued block.
- The app may start Snag again with its own settings, and its HTTP client outlives that. Do not hold on to an old instance.
- Every request must end in Snag: finished, failed, cancelled, broken off in the middle of the body, or sent by a background session.

**iOS SDK**
- Never read `currentRequest` or `originalRequest` of a task that may be running. Swift copies the request while CFNetwork changes it, and the app crashes. Use `SnagTaskRequest`.
- Redirect stdout and stderr once and never back. Replacing a descriptor cuts off a print in progress, and waiting for the print's lock can take forever in an app that prints a lot.
- Check on a real task which private class and method URLSession uses before hooking it, on macOS and on an iOS simulator. Background sessions use other classes.

**Android SDK**
- `SnagInitializer` starts Snag before the app's own code runs.
- Since Android 17 the app needs the local network permission. Without it nothing connects.
- The SDK trusts the first Mac it meets and refuses one whose identity changed.

**Mac app**
- Hundreds of packets a second can arrive. Update a list through its throttle, and do no work per packet for an app that is not on screen.
- `didSelectDevice` and `didSelectPacket` are also posted for apps that are not on screen. Check what is open before acting on them.
- A key monitor hears every window. Check the event's window first.
- Android sends log times in whole seconds, and an HTTP method can be any word. Do not assume more than the format promises.

## Commits and releases

- Commit only the files of the change, with a [Conventional Commits](https://www.conventionalcommits.org/) message that says why. Commit, push, tag and release only when asked.
- `CONTRIBUTING.md` has the release steps. A `v*` tag publishes to Maven Central for good, so run every test on this machine first and confirm the version. Never move or reuse a tag: after a failed release, fix the cause and use a new version.
- Do not change `DEVELOPMENT_TEAM` or commit signing files.
