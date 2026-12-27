#!/bin/bash
# Prints the upstream release tags that still need a check, as a JSON array.
# Environment: GH_REPO (this repository), GH_TOKEN, REQUESTED_TAG (optional).
# Needs upstream/Cargo.toml (the pinned release) in the working directory.
set -euo pipefail
pattern='^v[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$'
max=10

# --refs drops the peeled "^{}" lines, so both kinds of tag appear once.
tags="$(git ls-remote --tags --refs https://github.com/LucasDelcloo/brimsy |
  sed 's|^.*refs/tags/||' | { grep -E "$pattern" || true; } | sort -V)"
[ -n "$tags" ] || { echo "No upstream release tags found" >&2; exit 1; }

if [ -n "${REQUESTED_TAG:-}" ]; then
  [[ "$REQUESTED_TAG" =~ $pattern ]] && grep -qxF -- "$REQUESTED_TAG" <<<"$tags" ||
    { echo "The requested tag is not an upstream release tag" >&2; exit 1; }
  printf '["%s"]\n' "$REQUESTED_TAG"
  exit 0
fi

pinned="v$(sed -n 's/^version *= *"\([0-9.]*\)".*/\1/p' upstream/Cargo.toml | head -1)"
[[ "$pinned" =~ $pattern ]] || { echo "Cannot read the pinned version" >&2; exit 1; }

# Only issues opened by the workflow itself count as markers, and only those with
# a result or given up after too many incomplete runs (see report.sh).
checked="$(gh api --paginate "repos/$GH_REPO/issues?state=all&creator=github-actions%5Bbot%5D&per_page=100" --jq '.[].title' |
  { grep -E '^Upstream v[0-9.]+: (build and tests|check abandoned) ' || true; } |
  sed -n 's/^Upstream \(v[0-9.]*\): .*/\1/p')"

out=()
for tag in $tags; do
  [ "$tag" != "$pinned" ] && [ "$(printf '%s\n%s\n' "$pinned" "$tag" | sort -V | tail -1)" = "$tag" ] || continue
  grep -qxF -- "$tag" <<<"$checked" && continue
  [ "${#out[@]}" -lt "$max" ] && out+=("\"$tag\"")
done
(IFS=,; echo "[${out[*]-}]")
