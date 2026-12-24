# Snag

<p align="center">
  <img src="assets/header.png" width="128" alt="Snag App Icon">
</p>

<p align="center">
    <a href="https://swift.org/package-manager/" alt="Swift Package Manager">
        <img src="https://img.shields.io/badge/SPM-compatible-4BC51D.svg?style=flat" />
    </a>
    <a href="https://central.sonatype.com/artifact/io.github.thanhcuong1990/snag" alt="Maven Central">
        <img src="https://img.shields.io/maven-central/v/io.github.thanhcuong1990/snag.svg" />
    </a>
    <a href="https://github.com/thanhcuong1990/Snag/releases" alt="Version">
        <img src="https://img.shields.io/github/release/thanhcuong1990/Snag.svg" />
    </a>
</p>

**Snag** is a network debugger for iOS and Android apps. Add the SDK to your debug build, and every request shows up live on your Mac. No proxy and no certificates.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hero-dark.webp">
    <img src="assets/hero-light.webp" width="900" alt="Snag showing the requests of an iPhone app and the JSON body of one of them">
  </picture>
</p>

## Quick start

1. **Get the Mac app** (macOS 14 or later). Download `Snag.zip` from the [latest release](https://github.com/thanhcuong1990/Snag/releases/latest), unzip it and move `Snag.app` to Applications. It is not notarized, so allow it once before you open it:

   ```bash
   sudo xattr -rd com.apple.quarantine "/Applications/Snag.app/"
   ```

2. **Add the SDK** to your app.

   | | Add | Good to know |
   |---|---|---|
   | [iOS 17+](docs/ios.md) | Swift package `https://github.com/thanhcuong1990/Snag.git` | A real iPhone needs two [`Info.plist` keys](docs/ios.md#local-network-permissions-required-on-real-devices) |
   | [Android 7+](docs/android.md) | `debugImplementation 'io.github.thanhcuong1990:snag:2.7.1'` | Works with OkHttp |
   | [React Native](docs/react-native.md) | Both of the above | No JavaScript changes |

3. **Run your app** on the same network as your Mac. It appears in the sidebar.

## See it in action

<p align="center">
  <img src="assets/demo.gif" width="900" alt="Requests arrive, one is opened, its response is mocked, the flow is checked, and Break My App finds two responses that crash the app">
</p>

## What you can do

- **Inspect** requests, responses and [logs](docs/features.md#logs), with [secrets hidden](docs/features.md#secrets-hidden-by-default).
- **[Edit and resend](docs/features.md#composer-snags-request-runner)** any request, or import one from cURL, HAR or Postman.
- **[Mock responses](docs/features.md#mock-responses)** to see empty and error states without the backend.
- **[Simulate a bad network](docs/features.md#bad-day)** for one app: slow, offline or failing.
- **[Check a flow](docs/features.md#flow-check)** for failed, repeated or changed requests and lost analytics events.
- **[Save a good run](docs/features.md#flow-baselines)** with your code, and catch what later versions stop sending.
- **[Break My App](docs/features.md#break-my-app)** changes one response field at a time to find what crashes it.
- **[Compare two runs](docs/features.md#compare-two-runs)** of the same steps in two apps or versions.
- **[Work with AI agents](docs/command-line.md#use-it-from-an-ai-agent-mcp)** and scripts through MCP and the command line.

[See all features with pictures →](docs/features.md)

## Is it safe?

- Snag starts by itself only in debug builds and, on Android, on emulators. `debugImplementation` keeps it out of your Android release build.
- Traffic goes straight from the device to your Mac over your local network, encrypted with TLS. [How devices connect](docs/how-devices-connect.md)

## More

- [Contributing](CONTRIBUTING.md): build from source, run the benchmark, release a version
- [Report a bug or ask for a feature](https://github.com/thanhcuong1990/Snag/issues)

## License

[MIT](LICENSE)
