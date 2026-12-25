# Contributing

Contributions are welcome! Here's how you can help:

1. **Fork** the repository
2. **Create** a feature branch (`git checkout -b feature/amazing-feature`)
3. **Commit** your changes (`git commit -m 'Add some amazing feature'`)
4. **Push** to the branch (`git push origin feature/amazing-feature`)
5. **Open** a Pull Request

## Guidelines

- Please ensure your code follows the existing code style
- Write clear, descriptive commit messages
- Update documentation as needed
- Add tests if applicable
- Make sure all existing tests pass

## Build the Mac app

1. Clone the repository.
2. Open `mac/Snag.xcodeproj` in Xcode.
3. Build and Run.

## Measure what the SDK costs an app

After a change to the iOS or Android SDK, check its CPU and memory with the example apps on a booted simulator or a running emulator:

```bash
scripts/sdk-benchmark ios
scripts/sdk-benchmark android --modes off,closed --size 900000 --requests 250 --rate 10
```

It runs the same requests without the SDK (`off`), with the SDK while the Snag app is closed (`closed`) and while it is running (`open`), then prints the numbers side by side. The example app is built with the SDK in this repository. Large bodies with Snag closed are the hardest case for memory. On iOS, quit Snag before measuring `closed`.

## Test the Mac app and an SDK together

`scripts/make-lab <folder>` copies the repository to `<folder>/Snag` and gives the copy its own port and Bonjour service. Its Mac app and example apps then find each other and never the Snag you use. [The lab-test skill](.claude/skills/lab-test/SKILL.md) lists how to start it, what traffic to send and what to check.

## Release a version

1. Write the notes in `release-notes/v<version>.md`.
2. Set the version in `android/snag/build.gradle.kts`, `android/publishing.md`, `docs/android.md` and `README.md`, then commit.
3. Push the commit and a `v<version>` tag.

GitHub Actions checks that the notes exist and runs every test. Only then does it publish the Mac app, the update feed and the Android library. Maven Central versions are permanent: a mistake needs a new version.

`Snag.dSYM.zip` on the release holds the symbols for reading crash reports.

## Build a DMG and upload it (local)

Prerequisites:

- `gh` installed and authenticated (`gh auth login`)
- Xcode command line tools installed

Commands:

```bash
chmod +x scripts/release_macos_dmg.sh
./scripts/release_macos_dmg.sh
```

This builds `Snag.app` (Release, signing disabled), creates `dist/Snag_<version>.dmg`, then uploads it to the GitHub Release tag `v<version>` (derived from `mac/Snag/App/Info.plist`).

## Reporting Issues

Found a bug or have a feature request? Please open an [issue](https://github.com/thanhcuong1990/Snag/issues) with a clear description.
