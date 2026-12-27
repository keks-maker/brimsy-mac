#!/bin/bash
# Keeps one issue per upstream tag with the result of its check: opens it, or
# adds a comment and updates the title when the tag is checked again.
# Environment: GH_REPO, GH_TOKEN, TAG, RESULT (passed|failed|incomplete), RUN_URL.
set -euo pipefail
[[ "$TAG" =~ ^v[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$ ]] || { echo "Invalid tag" >&2; exit 1; }
[[ "$RESULT" == passed || "$RESULT" == failed || "$RESULT" == incomplete ]] || { echo "Invalid result" >&2; exit 1; }
# After this many runs without a result the tag counts as checked.
attempts=3

existing="$(gh api --paginate "repos/$GH_REPO/issues?state=all&creator=github-actions%5Bbot%5D&per_page=100" \
  --jq '.[] | "\(.number)\t\(.title)"' |
  { grep -F -- "$(printf '\t')Upstream $TAG: " || true; } | head -1)"
number="${existing%%$'\t'*}"
old="${existing#*$'\t'}"

if [ "$RESULT" != incomplete ]; then
  title="Upstream $TAG: build and tests $RESULT"
  body="The bridge tests, the app tests and the release build were run against upstream release $TAG: **$RESULT**."
else
  attempt=1
  [[ ! "$old" =~ \(attempt\ ([0-9]+)\ of ]] || attempt=$((BASH_REMATCH[1] + 1))
  body="The check of upstream release $TAG did not finish: a step ran into its time limit."
  if [[ "$old" == *": build and tests "* || "$old" == *": check abandoned "* ]]; then
    title="$old"
    body="$body The earlier result stays."
  elif [ "$attempt" -ge "$attempts" ]; then
    title="Upstream $TAG: check abandoned after $attempts incomplete runs"
    body="$body That was attempt $attempts of $attempts, so it is not tried again. Run the workflow by hand with this tag to check it once more."
  else
    title="Upstream $TAG: check incomplete (attempt $attempt of $attempts)"
    body="$body The next scheduled run tries again."
  fi
fi
body="$body

Run: $RUN_URL"

run() {
  if [ -n "${DRY_RUN:-}" ]; then printf 'Would run: gh'; printf ' %q' "$@"; printf '\n'; else gh "$@"; fi
}

if [ -z "$existing" ]; then
  run issue create --repo "$GH_REPO" --title "$title" --body "$body"
else
  run issue comment "$number" --repo "$GH_REPO" --body "$body"
  [ "$title" = "$old" ] || run issue edit "$number" --repo "$GH_REPO" --title "$title"
  # A closed issue comes back when the release now fails.
  [ "$RESULT" != failed ] || run issue reopen "$number" --repo "$GH_REPO"
fi
