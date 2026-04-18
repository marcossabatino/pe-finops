#!/usr/bin/env bash
# Groups AWS costs by a tag key, showing spend distribution across tag values.
# Uses the AWS Cost Explorer API (global endpoint, us-east-1).
#
# Usage:
#   ./cost_by_tag.sh [--tag <key>] [--days <n>] [--granularity DAILY|MONTHLY] [--top <n>] [--csv]
#
# Examples:
#   ./cost_by_tag.sh
#   ./cost_by_tag.sh --tag env --days 30
#   ./cost_by_tag.sh --tag service --days 7 --granularity DAILY --csv
#   ./cost_by_tag.sh --tag team --top 10
#
# Dependencies: aws, jq
# Env vars: AWS_PROFILE or AWS_ACCESS_KEY_ID + AWS_SECRET_ACCESS_KEY

set -euo pipefail

# ── defaults ──────────────────────────────────────────────────────────────────
TAG_KEY="service"
DAYS=30
GRANULARITY="MONTHLY"
CSV=false
TOP=0   # 0 = show all

# ── helpers ───────────────────────────────────────────────────────────────────
usage() {
  grep '^#' "$0" | grep -v '#!/' | sed 's/^# \{0,1\}//'
  exit 0
}

die()     { echo "ERROR: $*" >&2; exit 1; }
require() { command -v "$1" &>/dev/null || die "'$1' is required but not installed."; }

date_sub() {
  date -u -d "-${1} days" +%Y-%m-%d 2>/dev/null \
    || date -u -v "-${1}d" +%Y-%m-%d
}

# ── parse args ────────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)         TAG_KEY="$2";     shift 2 ;;
    --days)        DAYS="$2";        shift 2 ;;
    --granularity) GRANULARITY="$2"; shift 2 ;;
    --top)         TOP="$2";         shift 2 ;;
    --csv)         CSV=true;         shift   ;;
    --help|-h)     usage ;;
    *) die "Unknown argument: $1" ;;
  esac
done

# ── validate ──────────────────────────────────────────────────────────────────
require aws
require jq

[[ "$DAYS"        =~ ^[0-9]+$ ]]          || die "--days must be a positive integer."
[[ "$TOP"         =~ ^[0-9]+$ ]]          || die "--top must be a non-negative integer."
[[ "$GRANULARITY" =~ ^(DAILY|MONTHLY)$ ]] || die "--granularity must be DAILY or MONTHLY."

END=$(date -u +%Y-%m-%d)
START=$(date_sub "$DAYS")

# ── fetch ─────────────────────────────────────────────────────────────────────
[[ "$CSV" == false ]] && {
  echo "Tag key:     ${TAG_KEY}"
  echo "Period:      ${START} → ${END}"
  echo "Granularity: ${GRANULARITY}"
  [[ "$TOP" -gt 0 ]] && echo "Top:         ${TOP}"
  echo ""
}

RESPONSE=$(aws ce get-cost-and-usage \
  --time-period "Start=${START},End=${END}" \
  --granularity "$GRANULARITY" \
  --metrics "UnblendedCost" \
  --group-by "Type=TAG,Key=${TAG_KEY}" \
  --output json) || die "AWS CLI request failed. Ensure Cost Explorer is enabled and credentials are valid."

# ── aggregate ─────────────────────────────────────────────────────────────────
# Cost Explorer returns one record per period; sum across all periods (needed for DAILY).
AGGREGATED=$(echo "$RESPONSE" | jq --argjson top "$TOP" '
  [ .ResultsByTime[].Groups[] |
    {
      key:  (.Keys[0] | split("$")[1] | if . == "" then "(untagged)" else . end),
      cost: (.Metrics.UnblendedCost.Amount | tonumber)
    }
  ]
  | group_by(.key)
  | map({ key: .[0].key, total: (map(.cost) | add) })
  | sort_by(-.total)
  | if $top > 0 then .[:$top] else . end
')

COUNT=$(echo "$AGGREGATED" | jq 'length')

if [[ "$COUNT" -eq 0 ]]; then
  echo "No cost data found for tag '${TAG_KEY}' in this period."
  echo "Tip: activate Cost Allocation Tags in AWS Billing → Cost allocation tags."
  exit 0
fi

GRAND_TOTAL=$(echo "$AGGREGATED" | jq '[.[].total] | add')

# ── output ────────────────────────────────────────────────────────────────────
if [[ "$CSV" == true ]]; then
  echo "tag_value,cost_usd,pct_of_total"
  echo "$AGGREGATED" | jq -r --argjson total "$GRAND_TOTAL" '
    .[] | [
      .key,
      (.total * 100 | round / 100),
      (.total / $total * 1000 | round / 10)
    ] | @csv
  '
else
  printf "%-40s %12s %9s\n" "Tag [${TAG_KEY}]" "Cost (USD)" "% Total"
  echo   "────────────────────────────────────────  ──────────  ───────"

  echo "$AGGREGATED" | jq -r --argjson total "$GRAND_TOTAL" '
    .[] | "\(.key)\t\(.total)\t\(.total / $total * 100)"
  ' | while IFS=$'\t' read -r key cost pct; do
    printf "%-40s %12.2f %8.1f%%\n" "$key" "$cost" "$pct"
  done

  echo   "────────────────────────────────────────  ──────────  ───────"
  printf "%-40s %12.2f\n" "TOTAL" "$(echo "$GRAND_TOTAL" | jq '.')"
fi
