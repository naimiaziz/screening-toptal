#!/usr/bin/env bash
# Blocking functional check of the core user journey against a running API:
# register -> login -> create article (with tag) -> read it -> comment -> it appears
# in the public list and by tag filter. Proves writes and reads work end to end with the
# least-privilege DB role. (The full RealWorld spec suite runs separately, report-only.)
#
#   ops/scripts/ci/api-flow.sh <base-url>        e.g. http://localhost:3000 or https://dxxx.cloudfront.net
set -euo pipefail

base="${1:?usage: api-flow.sh <base-url>}"
api="${base%/}/api"
u="flow$(date +%s)$RANDOM"
json=(-H 'Content-Type: application/json')

step() { printf '  %-42s' "$1"; }
ok() { echo ok; }

step "register $u"
curl -fsS -o /dev/null "${json[@]}" -d "{\"user\":{\"username\":\"$u\",\"email\":\"$u@ci.test\",\"password\":\"password123\"}}" "$api/users"; ok

step "login"
token="$(curl -fsS "${json[@]}" -d "{\"user\":{\"email\":\"$u@ci.test\",\"password\":\"password123\"}}" "$api/users/login" | jq -er .user.token)"; ok
auth=(-H "Authorization: Token $token")

step "create article"
slug="$(curl -fsS "${json[@]}" "${auth[@]}" \
  -d "{\"article\":{\"title\":\"Flow $u\",\"description\":\"d\",\"body\":\"b\",\"tagList\":[\"tag$u\"]}}" \
  "$api/articles" | jq -er .article.slug)"; ok

step "read article"
curl -fsS "$api/articles/$slug" | jq -e --arg u "$u" '.article.author.username == $u' >/dev/null; ok

step "comment"
curl -fsS "${json[@]}" "${auth[@]}" -d '{"comment":{"body":"hello"}}' "$api/articles/$slug/comments" |
  jq -e '.comment.body == "hello"' >/dev/null; ok

step "public list shows it (anonymous)"
curl -fsS "$api/articles?author=$u" | jq -e '.articlesCount == 1' >/dev/null; ok

step "filter by tag finds it"
curl -fsS "$api/articles?tag=tag$u" | jq -e '.articlesCount == 1' >/dev/null; ok

step "tags endpoint answers"
curl -fsS "$api/tags" | jq -e '.tags | type == "array" and length > 0' >/dev/null; ok

echo "core API flow passed against $base"
