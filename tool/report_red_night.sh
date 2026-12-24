#!/usr/bin/env bash
set -euo pipefail

if [ $# -ne 3 ]; then
  echo "usage: tool/report_red_night.sh LABEL TITLE REPORT_FILE" >&2
  echo "Comments on the open issue with LABEL, or opens one when there is none." >&2
  exit 2
fi
label=$1 title=$2 report=$3

open=$(gh issue list --repo "$GITHUB_REPOSITORY" --state open --label "$label" \
  --limit 1 --json number --jq '.[0].number // empty')

if [ -n "$open" ]; then
  gh issue comment "$open" --repo "$GITHUB_REPOSITORY" --body-file "$report"
else
  {
    cat "$report"
    echo
    echo "Later red nights comment here while this issue is open. Close it once the failures are fixed, and the next red night opens a new one."
  } | gh issue create --repo "$GITHUB_REPOSITORY" --title "$title" --label "$label" --body-file -
fi
