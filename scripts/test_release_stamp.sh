#!/usr/bin/env bash
# A squash can put changes the reviewer did not see in the same commit as the stamp.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
while IFS= read -r git_var; do
    unset "$git_var"
done < <(git rev-parse --local-env-vars)
repo=$(mktemp -d)
trap 'rm -rf "$repo"' EXIT
cd "$repo"
git init --quiet --initial-branch=main

commit() {
    git -c core.hooksPath=/dev/null -c commit.gpgsign=false \
        -c user.name='Release fixture' -c user.email=release@example.org \
        commit --quiet -m "$1"
}

mkdir -p .github/scripts
cp "$root/.github/scripts/"{review-stamp,tag-release}.sh .github/scripts/
printf '## [0.6.0] - 2026-01-01\n\n- Fixture change.\n' >CHANGELOG.md
git add -- CHANGELOG.md .github/scripts/review-stamp.sh .github/scripts/tag-release.sh
commit 'test: prepare release'
.github/scripts/review-stamp.sh >.github/release-review
printf 'Change merged before the stamp.\n' >README.md
git add -- .github/release-review README.md
commit 'test: squash the stamp onto changed main'
git -c tag.gpgSign=false tag v0.6.0
# A fixture repository is its own remote. It cannot reach a public remote, and
# no verify-tag.sh is installed, so an unexpected pass cannot push even here.
git remote add origin "$repo"
if .github/scripts/tag-release.sh 0.6.0 >output 2>&1; then
    echo 'tag-release accepted a stamp for a different tree' >&2
    exit 1
fi
if ! grep -Fq 'also holds changes the review did not see' output ||
    grep -Fq 'git diff' output; then
    cat output >&2
    exit 1
fi
