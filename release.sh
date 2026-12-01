#!/bin/zsh
# ./release.sh 1.2.0 "What is new"
# Tests, builds, signs and publishes. Installed copies update themselves.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${1:?version, e.g. ./release.sh 1.2.0 \"notes\"}
NOTES=${2:-}
[[ $VERSION =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "bad version"; exit 1; }
[[ -z $(git status --porcelain) ]] || { echo "commit your changes first"; exit 1; }
[[ -f ~/Library/Keychains/fakeid-signing.keychain-db ]] || { echo "run scripts/setup-signing.sh first"; exit 1; }
git rev-parse -q --verify "v$VERSION" >/dev/null && { echo "tag exists"; exit 1; }

swift test
print -r -- "$VERSION" > VERSION
./build.sh
codesign -dr- build/FakeID.app 2>&1 | grep -q "certificate" || { echo "not signed with the release certificate"; exit 1; }
ZIP=build/FakeID-$VERSION.zip
ditto -c -k --keepParent build/FakeID.app "$ZIP"
VERSION=$VERSION NOTES=$NOTES ZIP=$ZIP python3 - <<'PY'
import hashlib, json, os
z = os.environ["ZIP"]
d = open(z, "rb").read()
json.dump({"version": os.environ["VERSION"], "file": os.path.basename(z), "sha256": hashlib.sha256(d).hexdigest(),
           "size": len(d), "minimumSystemVersion": "14.0.0", "notes": os.environ["NOTES"]},
          open("build/update.json", "w"), ensure_ascii=False, indent=1)
PY
swift scripts/sign.swift sign build/update.json > build/update.json.sig

git diff --quiet VERSION || git commit -m "Release $VERSION" VERSION
git tag "v$VERSION"
git push origin main "v$VERSION"
gh release create "v$VERSION" "$ZIP" build/update.json build/update.json.sig \
  --title "FakeID for Mac $VERSION" --notes "$NOTES" --latest
