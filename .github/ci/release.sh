#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Drafts a release on GitHub for each tag that docs/releases/ describes and that has none (.github/workflows/tag.yml): the tag's
# message, the archives the CI's jobs dist-* made of the tagged commit, and SHA256SUMS. It publishes nothing: a draft is seen
# by those alone who may write to the repository, until one of them publishes it.
#   bash .github/ci/release.sh --dry-run     # fetches and checks the archives, and says what it would do
# A release that is published is left alone. A draft gets the archives that it lacks: run once more when macOS's came later.
set -euo pipefail
shopt -s nullglob
repo=$GITHUB_REPOSITORY
needed="dist-linux dist-arm64 dist-windows"   # (without one of these there is no draft)
also="dist-macos"                             # (GitHub does not always give a Mac: a draft without it is said)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# the newest archive of the name [1] that a successful job made of the commit [2], unpacked into [3]
fetch() {
    local id
    id=$(gh api "repos/$repo/actions/artifacts?name=$1&per_page=100" \
        --jq "[.artifacts[] | select(.workflow_run.head_sha == \"$2\" and (.expired | not))] | sort_by(.created_at) | last | .id // empty")
    [[ -n $id ]] || return 1
    gh api "repos/$repo/actions/artifacts/$id/zip" > "$work/$1.zip"
    unzip -q -o "$work/$1.zip" -d "$3"
}

for file in docs/releases/*.md; do
    version=$(basename "$file" .md)
    git rev-parse -q --verify "refs/tags/$version" > /dev/null || continue
    commit=$(git rev-parse "$version^{commit}")
    # (the releases before 0.5 have no archives)
    git cat-file -e "$commit:tools/dist.py" 2> /dev/null || continue
    # (every release, drafts too: a draft is not found by its tag)
    found=$(gh api "repos/$repo/releases?per_page=100" --jq "[.[] | select(.tag_name == \"$version\")] | first | select(. != null) | [.id, .draft] | @tsv")
    if [[ $found == *false ]]; then
        echo "$version: published already"
        continue
    fi
    files=$work/$version
    mkdir -p "$files"
    for job in $needed; do
        fetch "$job" "$commit" "$files" || {
            echo "$version: no archive of $job for $commit: gh api -X POST repos/$repo/actions/workflows/ci.yml/dispatches -f ref=$version -f 'inputs[jobs]=$job', then run this again" >&2
            exit 1
        }
    done
    for job in $also; do
        fetch "$job" "$commit" "$files" || echo "::warning::$version: no archive of $job for $commit: the draft is without it. Start ci.yml on the tag $version with jobs=$job, then run this job again"
    done
    git show "$commit:tools/dist.py" > "$work/dist.py"
    python3 "$work/dist.py" sums "$files"
    for archive in "$files"/snakehead-*.tar.gz "$files"/snakehead-*.zip; do
        [[ $(basename "$archive") =~ ^snakehead-${version//./\\.}-(linux|macos|windows)-[a-z0-9_]+\.(tar\.gz|zip)$ ]] || { echo "$version: $(basename "$archive") is of another version" >&2; exit 1; }
    done
    if [[ ${1:-} == --dry-run ]]; then
        echo "$version: would draft a release with"; cat "$files/SHA256SUMS"
        continue
    fi
    if [[ -z $found ]]; then
        tail -n +3 "$file" > "$work/message"
        id=$(jq -n --arg tag "$version" --rawfile body "$work/message" '{tag_name: $tag, name: ("Snakehead " + $tag), body: $body, draft: true}' \
            | gh api -X POST "repos/$repo/releases" --input - --jq .id)
    else
        id=${found%%$'\t'*}
    fi
    # (SHA256SUMS last, and always anew: a draft with it has all that it names)
    there=$(gh api "repos/$repo/releases/$id/assets?per_page=100" --jq '.[] | [.id, .name] | @tsv')
    for archive in "$files"/snakehead-*.tar.gz "$files"/snakehead-*.zip "$files/SHA256SUMS"; do
        name=$(basename "$archive")
        old=$(awk -F '\t' -v name="$name" '$2 == name { print $1 }' <<< "$there")
        [[ -z $old ]] || gh api -X DELETE "repos/$repo/releases/assets/$old"
        gh api -X POST "https://uploads.github.com/repos/$repo/releases/$id/assets?name=$name" -H "Content-Type: application/octet-stream" --input "$archive" --silent
        echo "$version: $name"
    done
    echo "$version: a draft, to be looked at and published: https://github.com/$repo/releases"
done
