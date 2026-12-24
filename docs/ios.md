[← Snag](../README.md)

# iOS

## Installation

### Swift Package Manager (Recommended)

Add the package URL to your project:
`https://github.com/thanhcuong1990/Snag.git`

Minimum supported iOS version: **iOS 17.0+** (macOS 14.0+ when the package is built for macOS)

## Usage

Snag is **zero-config** on iOS. Just add the dependency and it will automatically initialize itself in **Debug** builds.

> [!IMPORTANT]
> Snag uses an Objective-C loader to start automatically. This ensures it **only runs in DEBUG builds**, keeping your production app clean.

## Enable via Info.plist (e.g. for Staging)

By default, Snag only runs in DEBUG builds. To force-enable it (e.g. for Staging), add `SnagEnabled` (Boolean) to your `Info.plist`:

```xml
<key>SnagEnabled</key>
<true/>
```

## Enable via Launch Argument (Xcode Scheme)

You can force-enable Snag using launch arguments:

1.  In Xcode, go to **Product** > **Scheme** > **Edit Scheme...**
2.  Select **Run** from the left sidebar.
3.  Go to the **Arguments** tab.
4.  Under **Arguments Passed On Launch**, click **+** and add:
    - `-SnagEnabled` (to force-enable Snag)

## Manual Initialization (Optional)

If you need to start Snag manually (e.g. for specific configurations):

```swift
import Snag

Snag.start()
```

## Local Network permissions (required on real devices)

Add the following to your app's `Info.plist` to allow Bonjour discovery on a real device:

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>This app uses the local network to discover nearby devices using Bonjour.</string>
<key>NSBonjourServices</key>
<array>
    <string>_Snag._tcp</string>
</array>
```

## Configuration (Optional)

```swift
let config = SnagConfiguration()
config.project?.name = "My App"
config.device?.name = "Developer iPhone"

// Security Configuration
config.isSecurityEnabled = true

Snag.start(configuration: config)
```

## Mock responses

Snag for Mac can answer this app's requests with mock responses, and slow, fail or replay them. To refuse all of it, set `SnagMocksEnabled` to `false` in `Info.plist`, or `config.allowsMocks = false` before a manual start.

## Screenshots

While you record a Flow Story, Snag for Mac asks the app for pictures of its own windows. To refuse, set `SnagScreenshotsEnabled` to `false` in `Info.plist`, or `config.allowsScreenshots = false` before a manual start.

## Logging

Snag automatically captures logs from your application and displays them in the desktop viewer.

- **Automatic Capture**: Intercepts `print`, `NSLog`, and `OSLog` messages.
- **Manual Logging**: Send custom logs using `Snag.log("message")`.

To disable automatic log capture:

```swift
let config = SnagConfiguration()
config.enableLogs = false
Snag.start(configuration: config)
```
