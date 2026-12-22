#!/bin/bash
# SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Check the proposed commits on a pull request, and the actual squash on main.
set -euo pipefail

# A PR's commits cannot tell us what GitHub will append to the squash. Only trust
# the merged PR for this exact commit, never an author string or a PR number in a title.
dependabot_squash() {
  [[ $GITHUB_EVENT_NAME == push && $GITHUB_REF == refs/heads/main ]] || return 1
  local query
  query=$(cat <<'GRAPHQL'
    query($owner: String!, $name: String!, $sha: GitObjectID!) {
      repository(owner: $owner, name: $name) {
        object(oid: $sha) {
          ... on Commit {
            associatedPullRequests(first: 10) {
              nodes { author { __typename login } baseRefName merged mergeCommit { oid } }
            }
          }
        }
      }
    }
GRAPHQL
  )
  gh api graphql -f owner="${GITHUB_REPOSITORY%/*}" -f name="${GITHUB_REPOSITORY#*/}" \
    -f sha="$1" -f query="$query" | jq -e --arg sha "$1" '
      any(.data.repository.object.associatedPullRequests.nodes[];
        .author.__typename == "Bot" and .author.login == "dependabot" and
        .baseRefName == "main" and .merged == true and .mergeCommit.oid == $sha)
    ' >/dev/null
}

bot='Co-authored-by: dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>'
owner='Co-authored-by: Wisbendji Fimerlus <archledger236@gmail.com>'
dco='^Signed-off-by: .+ <.+@.+>$'
base=${PR_BASE:-$PUSH_BEFORE}
head=${PR_HEAD:-$PUSH_SHA}
range=$(git rev-list --no-merges "$base..$head" 2>/dev/null || true)
if [ -z "$range" ]; then
  range=$(git rev-list --no-merges -n 1 "$head")
fi
status=0
for c in $range; do
  what=$(git log -1 --format='%h %s' "$c")
  message=$(git log -1 --format='%B' "$c")
  trailers=$(git log -1 --format='%(trailers:only=true,unfold=true)' "$c")
  n=$(grep -cE "$dco" <<<"$trailers" || true)
  if [ "$n" -ne 1 ]; then
    printf 'DCO: %s has %s Signed-off-by trailers (need exactly 1)\n' "$what" "$n" >&2
    status=1
  fi
  other=$(grep -vE "$dco|^$" <<<"$trailers" || true)
  # Remove only the exact trailing lines from the attribution scan. Matching
  # text in the subject or body and the sign-off itself must still be checked.
  case "$other" in
    "$bot"|"$owner"|"$bot"$'\n'"$owner"|"$owner"$'\n'"$bot")
      if [[ "$message" == *$'\n'"$other" ]] && dependabot_squash "$c"; then
        message=${message%"$other"}
        other=
      fi
      ;;
  esac
  if [ -n "$other" ]; then
    printf 'Trailers: %s carries other trailers:\n%s\n' "$what" "$other" >&2
    status=1
  fi
  if grep -inE 'claude|anthropic|openai|chatgpt|copilot|codex|opencode|gemini|generated (with|by) (an? )?ai|ai[- ]generated|co-authored-by' <<<"$message" >&2; then
    printf 'Attribution: %s contains prohibited attribution\n' "$what" >&2
    status=1
  fi
done
exit "$status"
