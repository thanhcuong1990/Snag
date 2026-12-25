---
name: verify_build
description: Verify that the Mac app, the iOS SDK and the Android SDK still build without warnings.
---

# Verify Build

Run the script for each platform that has changed or new files. It exits non-zero on every error or warning that has to be fixed, and prints it.

```bash
scripts/verify_build.sh mac
scripts/verify_build.sh ios
scripts/verify_build.sh android
```

`AGENTS.md` has the test commands.
