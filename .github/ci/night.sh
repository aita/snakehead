#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Starts the night's jobs (.github/workflows/night.yml) on the newest branch 0.N, if it moved since the last night: the
# third of the slow jobs after the last night's (night-1, night-2, night-3), and on a Sunday the full set.
#   bash .github/ci/night.sh --dry-run     # says what it would start
set -euo pipefail
repo=${GITHUB_REPOSITORY:-aita/snakehead}

branch=$(gh api "repos/$repo/git/matching-refs/heads/0." --jq '.[].ref | sub("refs/heads/"; "") | select(test("^0[.][0-9]+$"))' | sort -t. -k2 -n | tail -1)
tip=$(gh api "repos/$repo/commits/$branch" --jq .sha)
# (a run's title is "JOBS of BRANCH": ci.yml's run-name; the newest first)
runs=$(gh api "repos/$repo/actions/workflows/ci.yml/runs?event=workflow_dispatch&branch=$branch&per_page=100" \
    --jq '.workflow_runs[] | select(.conclusion != "cancelled") | [(.display_title | split(" ")[0]), .head_sha] | @tsv')
last=$(grep -E '^night-[123]' <<< "$runs" | head -1 || true)
whole=$(grep -E '^full' <<< "$runs" | head -1 || true)

if [[ ${DAY:-$(date -u +%u)} == 7 ]]; then
    jobs=full before=${whole#*$'\t'}
else
    turn=${last:6:1}
    jobs=night-$(( ${turn:-0} % 3 + 1 )) before=${last#*$'\t'}
fi
if [[ $before == "$tip" ]]; then
    echo "$branch has not moved since its last ${jobs%-*} run ($tip)"
    exit 0
fi
echo "$jobs of $branch ($tip)"
[[ ${1:-} == --dry-run ]] && exit
gh api -X POST "repos/$repo/actions/workflows/ci.yml/dispatches" -f "ref=$branch" -f "inputs[jobs]=$jobs"
# (macOS, a run of its own: GitHub does not always give a Mac, and the full set's result does not wait for one)
if [[ $jobs == full ]]; then
    gh api -X POST "repos/$repo/actions/workflows/ci.yml/dispatches" -f "ref=$branch" -f "inputs[jobs]=macos"
fi
