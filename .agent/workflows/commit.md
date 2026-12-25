---
description: Commit the current change with a message that says why
---

1. Look at everything that changed, new files included:
   ```bash
   git status --short
   git diff HEAD
   ```
2. Run `scripts/verify_build.sh` for each platform with changes, and its tests.
3. Stage only the files that belong to the change, by name. Leave out secrets, signing files and generated files.
4. Read `git diff --cached`, then commit with a [Conventional Commits](https://www.conventionalcommits.org/) message that says why the change was needed.

Push only when asked.
