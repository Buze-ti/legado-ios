#!/bin/sh
# Temporary: typecheck all Swift files, push diagnostics to build-log branch.
cd "$SRCROOT" || exit 0
SDK=$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
LOG=/tmp/swift-typecheck.log
xcrun swiftc -typecheck -sdk "$SDK" -target arm64-apple-ios16.0 -swift-version 5 Legado/*.swift > "$LOG" 2>&1
CODE=$?
echo "typecheck exit=$CODE" >> "$LOG"
head -c 200000 "$LOG" > /tmp/build-errors.txt
git config user.email "ci@legado.local"
git config user.name "CI"
git checkout --orphan build-log-tmp >/dev/null 2>&1
git rm -rf --cached . >/dev/null 2>&1
cp /tmp/build-errors.txt ./build-errors.txt
git add build-errors.txt
git commit -m "typecheck log $CODE" >/dev/null 2>&1
git push --force origin HEAD:build-log >/dev/null 2>&1
exit 0
