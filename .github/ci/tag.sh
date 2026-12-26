#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Tags the releases docs/releases/ describes that have no tag yet (.github/workflows/tag.yml).
# docs/releases/0.N.P.md: "Commit: <40 digits>", an empty line, then the tag's message.
# A commit is tagged only if it is on the branch 0.N, names that version, and has a green "Release result", the check
# that only a run with every job of the CI makes ("CI result" is green after a push's few jobs too). A tag that exists is left alone, whatever the file says now.
set -euo pipefail

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

for file in docs/releases/*.md; do
    version=$(basename "$file" .md)
    fail() { echo "$file: $1" >&2; exit 1; }
    [[ $version =~ ^0\.[0-9]+\.[0-9]+$ ]] || fail "not named as a release"
    if git rev-parse -q --verify "refs/tags/$version" > /dev/null; then
        echo "$version: tagged already"
        continue
    fi
    commit=$(sed -n '1s/^Commit: \([0-9a-f]\{40\}\)$/\1/p' "$file")
    [[ -n $commit ]] || fail "the first line is not \"Commit: <40 digits>\""
    git merge-base --is-ancestor "$commit" "refs/remotes/origin/${version%.*}" || fail "$commit is not on the branch ${version%.*}"
    git show "$commit:snakehead.opam" | grep -qxF "version: \"$version\"" || fail "$commit is not version $version"
    passed=$(gh api "repos/$GITHUB_REPOSITORY/commits/$commit/check-runs?check_name=Release%20result&filter=all&per_page=100" \
        --jq '[.check_runs[] | select(.app.slug == "github-actions" and .conclusion == "success")] | length')
    [[ $passed -gt 0 ]] || fail "no run of every CI job has passed on $commit (CI-Jobs: release)"
    tail -n +3 "$file" | git tag -a --cleanup=whitespace -F - "$version" "$commit"
    git push origin "refs/tags/$version"
    echo "$version: tagged $commit"
done
