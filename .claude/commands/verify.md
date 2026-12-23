Run build verification for the platforms affected by recent code changes, or for a specific platform if specified.

## Usage
- `/verify`           — auto-detect changed platforms and verify each
- `/verify ios`       — verify iOS only
- `/verify mac`       — verify macOS only
- `/verify android`   — verify Android only
- `/verify all`       — verify all three regardless of changes

## Steps

1. If no argument was given, run `git status --porcelain --untracked-files=all` to identify which platforms have changed or new files:
   - `mac/**` → mac
   - `ios/**`, `Package.swift` → ios
   - `android/**` → android

2. For each affected platform (or the one explicitly requested), run:
   ```
   bash scripts/verify_build.sh <platform>
   ```

3. Judge each platform by the script's exit status. It exits non-zero on every
   error or warning that has to be fixed, and prints it. The `SecKeychain`
   deprecation warnings on mac are allowlisted in the script, so leave them.

4. If the script fails, show the diagnostics it printed, fix them in the source
   files, and re-run it for that platform until it exits 0.

5. Report the final status for each platform: ✅ clean or ❌ with details.
