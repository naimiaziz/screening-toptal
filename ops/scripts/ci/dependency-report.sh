#!/usr/bin/env bash
# Read-only dependency report (Markdown on stdout): what is outdated and what is vulnerable.
# Changes nothing and never fails on findings - it is a report, updates are done by hand.
#
#   ops/scripts/ci/dependency-report.sh > report.md
#
# Sections: backend npm (outdated + audit), frontend bun (outdated + audit), GitHub Actions
# (major versions behind the latest release), Terraform providers (locked vs newest allowed
# by the constraints), container base image (Node major vs current LTS).
# Needs: node/npm, bun, tofu, jq, curl; gh (with GH_TOKEN) for the Actions section.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"

major() { local v="${1#v}"; echo "${v%%.*}"; }
code() { echo '```'; cat; echo '```'; }

echo "# Dependency report - $(date -u +%Y-%m-%d)"
echo
echo "Legend: **MAJOR** = breaking upgrade (app work), other rows = minor/patch (usually safe)."

# ------------------------------------------------------------------ backend (npm)
echo
echo "## Backend npm (apps/backend)"
(
  cd "$ROOT/apps/backend" || exit 0
  npm ci --ignore-scripts --no-audit --no-fund >/dev/null 2>&1 || echo "_npm ci failed - versions may show as MISSING_"
  out="$(npm outdated --json 2>/dev/null || true)"
  if [ -z "$out" ] || [ "$out" = "{}" ]; then
    echo "Everything is up to date."
  else
    echo
    echo "| package | current | wanted | latest | |"
    echo "|---|---|---|---|---|"
    jq -r 'to_entries[] | [.key, (.value.current // "-"), .value.wanted, .value.latest] | @tsv' <<<"$out" |
      while IFS=$'\t' read -r name cur want latest; do
        flag=""; [ "$(major "$cur")" != "$(major "$latest")" ] && flag="**MAJOR**"
        echo "| $name | $cur | $want | $latest | $flag |"
      done
  fi
  echo
  echo "### Vulnerabilities (production dependencies)"
  audit="$(npm audit --omit=dev --json 2>/dev/null || true)" # exits non-zero when it finds something
  jq -r '.metadata.vulnerabilities | "critical: \(.critical)  high: \(.high)  moderate: \(.moderate)  low: \(.low)"' \
    <<<"$audit" 2>/dev/null || echo "audit unavailable"
)

# ------------------------------------------------------------------ frontend (bun)
echo
echo "## Frontend bun (apps/frontend)"
(
  cd "$ROOT/apps/frontend" || exit 0
  bun install --frozen-lockfile >/dev/null 2>&1 || echo "_bun install failed_"
  echo
  echo "### Outdated"
  bun outdated 2>&1 | code
  echo
  echo "### Vulnerabilities"
  bun audit 2>&1 | tail -20 | code
)

# ------------------------------------------------------------------ GitHub Actions
echo
echo "## GitHub Actions (.github/workflows)"
if command -v gh >/dev/null 2>&1 && [ -n "${GH_TOKEN:-}" ]; then
  echo
  echo "| action | used | latest release | |"
  echo "|---|---|---|---|"
  grep -rhoE 'uses: [A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[A-Za-z0-9_.-]+' "$ROOT/.github/workflows" |
    sed 's/uses: //' | sort -u | while IFS=@ read -r action used; do
      repo="$(cut -d/ -f1-2 <<<"$action")"
      latest="$(gh api "repos/$repo/releases/latest" --jq .tag_name 2>/dev/null || echo "?")"
      flag=""; [ "$latest" != "?" ] && [ "$(major "$used")" != "$(major "$latest")" ] && flag="behind"
      echo "| $action | $used | $latest | $flag |"
    done
else
  echo "_skipped (needs gh and GH_TOKEN)_"
fi

# ------------------------------------------------------------------ Terraform providers
echo
echo "## Terraform providers (locked vs newest allowed by the version constraints)"
# "<provider> <version>" per provider block of a lock file
lock_versions() { awk '/^provider "/{gsub(/"/,"",$2); p=$2} /^  version *=/{gsub(/"/,"",$3); print p, $3}' "$1"; }
tmp="$(mktemp -d)"
cp -R "$ROOT/infra/terraform/cluster" "$ROOT/infra/terraform/modules" "$tmp/" 2>/dev/null
locked="$(lock_versions "$ROOT/infra/terraform/cluster/.terraform.lock.hcl")"
if (cd "$tmp/cluster" && rm -rf .terraform && tofu init -backend=false -upgrade -input=false >/dev/null 2>&1); then
  newest="$(lock_versions "$tmp/cluster/.terraform.lock.hcl")"
  echo
  echo "| provider | locked | newest allowed |"
  echo "|---|---|---|"
  while read -r p v; do
    echo "| $p | $v | $(awk -v p="$p" '$1==p{print $2}' <<<"$newest") |"
  done <<<"$locked"
else
  echo "_tofu init -upgrade failed_"
fi
rm -rf "$tmp"

# ------------------------------------------------------------------ container base image
echo
echo "## Container base image (ops/docker/Dockerfile)"
used="$(sed -nE 's/^ARG NODE_IMAGE=(.*)/\1/p' "$ROOT/ops/docker/Dockerfile")"
lts="$(curl -fsS https://nodejs.org/dist/index.json 2>/dev/null | jq -r '[.[] | select(.lts != false)][0].version' || echo "?")"
echo
echo "- used: \`$used\`"
echo "- newest Node LTS: \`$lts\`"
[ "$lts" != "?" ] && [ "$(major "${used#node:}")" != "$(major "$lts")" ] && echo "- **a newer LTS major exists**"
exit 0
