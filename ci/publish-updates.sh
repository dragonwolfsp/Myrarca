#!/bin/bash
# Step 3 of the update workflow. Takes the packages listed in updated.txt and:
#   - trusted packages (one name per line in trusted.txt): commits them to the default branch;
#   - everything else: one pull request per package, on branch update/<name>.
#     If that PR is already open, the branch is replaced and the PR retitled, so a package that
#     updates daily still only ever has one PR waiting for you.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${BASE:?}"

[ -s updated.txt ] || { echo "No updates."; exit 0; }

gh auth setup-git     # lets git push using GH_TOKEN
git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'

trusted() { grep -qxF "$1" trusted.txt 2>/dev/null; }

# Set the updated package folders aside, then return to a clean checkout.
parked=$(mktemp -d)
while read -r name _; do cp -r "pkgs/$name" "$parked/$name"; done < updated.txt
git checkout -q -- pkgs
git clean -fdq pkgs

put_back() { rm -rf "pkgs/$1"; cp -r "$parked/$1" "pkgs/$1"; git add -A "pkgs/$1"; }

# 1. Trusted: one commit each on the default branch.
git checkout -q "$BASE"
n=0
while read -r name new; do
    trusted "$name" || continue
    put_back "$name"
    git diff --cached --quiet && continue          # already exactly this; nothing to commit
    git commit -q -m "$name: update to $new (automatic)"
    n=$((n + 1))
done < updated.txt
if [ $n -gt 0 ]; then
    git pull -q --rebase origin "$BASE"     # in case you pushed while this was running
    git push -q origin "HEAD:$BASE"
    echo "Committed $n trusted update(s) to $BASE."
fi

# 2. Everything else: a pull request per package.
while read -r name new; do
    trusted "$name" && continue
    branch="update/$name"
    title="$name: update to $new"

    # The PR already holds this exact version: leave it alone (no hourly re-pushes).
    if git fetch -q origin "$branch" 2>/dev/null \
        && [ "$(git show "FETCH_HEAD:pkgs/$name/.nvver" 2>/dev/null)" = "$new" ]; then
        echo "PR for $name is already at $new."
        continue
    fi
    body="nvchecker found a new upstream version of **$name**: \`$new\`.

Check the PKGBUILD changes, then merge. proddeb builds it within 10 minutes of the merge.
If a newer version comes out first, this PR is updated instead of another one being opened."

    git checkout -q -B "$branch" "$BASE"
    put_back "$name"
    git diff --cached --quiet && continue
    git commit -q -m "$title"
    git push -q --force origin "$branch"

    num=$(gh pr list --head "$branch" --state open --json number --jq '.[0].number // empty')
    if [ -n "$num" ]; then
        gh pr edit "$num" --title "$title" --body "$body" >/dev/null
        echo "Updated PR #$num: $title"
    else
        gh pr create --base "$BASE" --head "$branch" --title "$title" --body "$body"
    fi
done < updated.txt

git checkout -q "$BASE"
rm -rf "$parked"
