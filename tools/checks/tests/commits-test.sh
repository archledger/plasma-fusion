#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Exercise the workflow's commit ranges and Git's trailer parser with a local GitHub response.
set -euo pipefail
checker=$(cd "$(dirname "$0")/.." && pwd)/commits.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q -b main
git config user.name "Test Author"
git config user.email "test@example.org"
tree=$(git mktree </dev/null)
base=$(git commit-tree "$tree" -m "Base")
export GITHUB_REPOSITORY=example/project GITHUB_REF=refs/heads/main
export GITHUB_EVENT_NAME=push PUSH_BEFORE="$base" PR_BASE='' PR_HEAD=''
export PATH="$tmp:$PATH"
cat >gh <<'EOF'
#!/bin/bash
set -eu
test "$1 $2" = 'api graphql'
cat response.json
EOF
chmod +x gh
test "$(command -v gh)" = "$tmp/gh"

sign='Signed-off-by: dependabot[bot] <support@github.com>'
bot='Co-authored-by: dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
owner='Co-authored-by: Wisbendji Fimerlus <archledger236@gmail.com>'
both="$bot
$owner"

commit() {
  PUSH_SHA=$(git commit-tree "$tree" -p "$base" -m 'Bump the workflow group (#382)' -m "$1")
  export PUSH_SHA
  cat >response.json <<EOF
{"data":{"repository":{"object":{"associatedPullRequests":{"nodes":[
  {"author":{"__typename":"Bot","login":"dependabot"},"baseRefName":"main",
   "merged":true,"mergeCommit":{"oid":"$PUSH_SHA"}}
]}}}}}
EOF
}

check() {
  local status=0
  bash "$checker" >result 2>&1 || status=$?
  if [[ $status != "$1" ]]; then
    echo "FAIL $2 (expected $1, got $status)"
    cat result
    exit 1
  fi
  echo "ok   $2"
}

commit "$sign"
check 0 'plain sign-off'
plain=$PUSH_SHA
commit "$sign
$both"
check 0 'Dependabot squash with both co-authors (#382)'
squash=$PUSH_SHA
GITHUB_EVENT_NAME=pull_request PR_BASE="$base" PR_HEAD="$squash" PUSH_SHA="$plain" \
  check 1 'PR checks the proposed head even when the push head is valid'
tip=$(git commit-tree "$tree" -p "$squash" -m 'Follow-up' -m "$sign")
GITHUB_EVENT_NAME=pull_request PR_BASE="$squash" PR_HEAD="$tip" PUSH_SHA="$tip" \
  check 0 'PR excludes the earlier squash already on main'
GITHUB_REF=refs/heads/other check 1 'other branches stay strict'
sed -i 's/"Bot"/"User"/' response.json
check 1 'user with a matching name'
sed -i 's/"User"/"Bot"/; s/"dependabot"/"other"/' response.json
check 1 'different bot'
sed -i "s/other/dependabot/; s/$PUSH_SHA/$base/" response.json
check 1 'different squash commit'
: >response.json
check 1 'missing GitHub evidence'

commit "$sign
$bot"
check 0 'bot co-author alone'
commit "$sign
$owner"
check 0 'maintainer co-author alone on a Dependabot squash'
sed -i 's/"merged":true/"merged":false/' response.json
check 1 'unmerged PR'
sed -i 's/"merged":false/"merged":true/; s/"main"/"other"/' response.json
check 1 'PR merged into another branch'
commit "$sign
$bot
$bot"
check 1 'repeated co-author'
commit "$both"
check 1 'missing sign-off'
commit "$sign
$sign
$both"
check 1 'duplicate sign-off'
commit "$sign
$both
Reviewed-by: Reviewer <reviewer@example.org>"
check 1 'additional trailer'
commit "$sign
$bot
Co-authored-by: Someone Else <other@example.org>"
check 1 'unknown co-author'
commit "AI-generated

$sign
$both"
check 1 'prohibited attribution in the body'
commit "$bot

$sign
$both"
check 1 'co-author line outside the trailer block'
PUSH_SHA=$(git commit-tree "$tree" -p "$PUSH_SHA" -m 'Another change' -m "$sign")
check 1 'valid tip does not hide an earlier violation'
