#!/usr/bin/env bash
# Tag a release: scripts/release.sh <X.Y.Z[-rc.N]> [--push]
# Run from a checkout of origin/main after the release PR (version bump + CHANGELOG) has merged.
# Creates the annotated tag vX.Y.Z locally; pushes it only with --push.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

usage() { echo "usage: scripts/release.sh <X.Y.Z[-rc.N]> [--push]" >&2; exit 2; }

[ $# -ge 1 ] && [ $# -le 2 ] || usage
version="$1"
push=0
if [ $# -eq 2 ]; then [ "$2" = "--push" ] || usage; push=1; fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?$ ]] || { echo "FAIL version must be X.Y.Z or X.Y.Z-rc.N: $version" >&2; exit 2; }
tag="v$version"

die() { echo "FAIL $*" >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || die "working tree is not clean"
git fetch --quiet origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || die "HEAD is not origin/main; check out the merged release commit"
git rev-parse -q --verify "refs/tags/$tag" >/dev/null && die "tag $tag already exists"

manifest="$(jq -r .version .claude-plugin/plugin.json)"
[ "$manifest" = "$version" ] || die ".claude-plugin/plugin.json version is $manifest, expected $version"
grep -qF "## [$version]" CHANGELOG.md || die "CHANGELOG.md has no '## [$version]' section"

bash scripts/check-output-contract.sh
bash scripts/test-require-worktree.sh

git tag -a "$tag" -m "allstar-team $version"
echo "tagged $tag at $(git rev-parse --short HEAD)"

if [ "$push" -eq 1 ]; then
  git push origin "$tag"
  echo "pushed $tag; create the GitHub Release: gh release create $tag --notes-from-tag"
else
  echo "next: git push origin $tag"
fi
