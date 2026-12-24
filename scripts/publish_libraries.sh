#!/usr/bin/env bash
set -euo pipefail

# Script to publish Snag libraries for Android (Maven Central) and iOS (SPM)
# Usage: ./scripts/publish_libraries.sh <version>

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 <version>"
    echo "Example: $0 1.0.6"
    exit 1
fi

NEW_VERSION=$1
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

NOTES_FILE="$ROOT_DIR/release-notes/v$NEW_VERSION.md"
if ! grep -q '[^[:space:]]' "$NOTES_FILE"; then
    echo "❌ $NOTES_FILE is missing or empty. Write the release notes first."
    exit 1
fi

echo "🚀 Starting publishing process for version: $NEW_VERSION"

# 1. Update Android version in build.gradle.kts
echo "📝 Updating version in android/snag/build.gradle.kts..."
sed -i '' "s/coordinates(\"io.github.thanhcuong1990\", \"snag\", \".*\")/coordinates(\"io.github.thanhcuong1990\", \"snag\", \"$NEW_VERSION\")/g" "$ROOT_DIR/android/snag/build.gradle.kts"

# 2. Update version in README.md and docs/android.md
echo "📝 Updating version in README.md and docs/android.md..."
# Android dependency — matches implementation / debugImplementation / api / etc.
sed -i '' -E "s/io\.github\.thanhcuong1990:snag:[0-9][0-9.]*/io.github.thanhcuong1990:snag:$NEW_VERSION/g" "$ROOT_DIR/README.md" "$ROOT_DIR/docs/android.md"

# 3. Update version in android/publishing.md
echo "📝 Updating version in android/publishing.md..."
sed -i '' "s/io.github.thanhcuong1990:snag:.*\"/io.github.thanhcuong1990:snag:$NEW_VERSION\"/g" "$ROOT_DIR/android/publishing.md"
sed -i '' "s/snag\/.*\/\"/snag\/$NEW_VERSION\/\"/g" "$ROOT_DIR/android/publishing.md"
# Handle the path without quotes if any
sed -i '' "s/snag\/[0-9]*\.[0-9]*\.[0-9]*\//snag\/$NEW_VERSION\//g" "$ROOT_DIR/android/publishing.md"

# 4. Verify Builds
echo "🔍 Verifying Android build..."
if ! (cd "$ROOT_DIR/android" && ./gradlew :snag:publishToMavenLocal); then
    echo "❌ Android build failed. Aborting release."
    exit 1
fi

echo "🔍 Verifying Swift Package Manager build..."
if ! (cd "$ROOT_DIR" && swift build -c release); then
    echo "❌ Swift Package Manager build failed. Aborting release."
    exit 1
fi

# 5. Git Commit and Tag
echo "💾 Committing version changes..."
git add "$ROOT_DIR/android/snag/build.gradle.kts" \
        "$ROOT_DIR/README.md" \
        "$ROOT_DIR/docs/android.md" \
        "$ROOT_DIR/android/publishing.md" \
        "$NOTES_FILE"

if git diff --cached --quiet; then
    echo "ℹ️  Version files already committed, skipping commit."
else
    git commit -m "chore: bump version to $NEW_VERSION"
fi

if git rev-parse -q --verify "refs/tags/v$NEW_VERSION" >/dev/null; then
    echo "ℹ️  Tag v$NEW_VERSION already exists, skipping tag creation."
else
    git tag -a "v$NEW_VERSION" -m "Release v$NEW_VERSION"
fi

# 6. Push to Remote
echo "🔄 Pushing changes and tags to origin..."
git push origin main
git push origin "v$NEW_VERSION"

echo "✅ Successfully prepared release v$NEW_VERSION!"
echo "🚀 The GitHub Actions CI/CD pipeline will now build the Mac App and publish the Android/iOS libraries."
echo "🔗 Monitor progress here: https://github.com/thanhcuong1990/Snag/actions"
