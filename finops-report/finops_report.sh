#!/usr/bin/env bash
# Generates a FinOps executive report in Markdown, covering spend summary,
# service breakdown, cost trends, purchase type mix, and governance posture.
#
# Usage:
#   ./finops_report.sh [--days <n>] [--tags <tag,...>] [--region <r>] [--output <file>]
#
# Examples:
#   ./finops_report.sh
#   ./finops_report.sh --days 30 --output report.md
#   ./finops_report.sh --days 7 --tags env,owner,service --region us-west-2
#
# Dependencies: aws, jq
# Env vars: AWS_PROFILE or AWS_ACCESS_KEY_ID + AWS_SECRET_ACCESS_KEY

set -euo pipefail

# ── defaults ──────────────────────────────────────────────────────────────────
DAYS=30
REGION="${AWS_DEFAULT_REGION:-us-east-1}"
REQUIRED_TAGS="env,owner,service"
OUTPUT="finops-report-$(date -u +%Y-%m-%d).md"

# ── helpers ───────────────────────────────────────────────────────────────────
usage() {
  grep '^#' "$0" | grep -v '#!/' | sed 's/^# \{0,1\}//'
  exit 0
}

die()     { echo "ERROR: $*" >&2; exit 1; }
require() { command -v "$1" &>/dev/null || die "'$1' is required but not installed."; }
log()     { echo "  → $*"; }

date_sub() {
  date -u -d "-${1} days" +%Y-%m-%d 2>/dev/null \
    || date -u -v "-${1}d" +%Y-%m-%d
}

# ── parse args ────────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --days)   DAYS="$2";          shift 2 ;;
    --tags)   REQUIRED_TAGS="$2"; shift 2 ;;
    --region) REGION="$2";        shift 2 ;;
    --output) OUTPUT="$2";        shift 2 ;;
    --help|-h) usage ;;
    *) die "Unknown argument: $1" ;;
  esac
done

# ── validate ──────────────────────────────────────────────────────────────────
require aws
require jq

[[ "$DAYS" =~ ^[0-9]+$ ]] || die "--days must be a positive integer."

END=$(date -u +%Y-%m-%d)
START=$(date_sub "$DAYS")
PREV_START=$(date_sub "$((DAYS * 2))")
GENERATED=$(date -u +"%Y-%m-%d %H:%M:%S UTC")

echo "Generating FinOps report..."
echo "Period: ${START} → ${END} (${DAYS} days)"
echo ""

# ── fetch account info ────────────────────────────────────────────────────────
log "Fetching account info..."
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null || echo "unknown")
ACCOUNT_ALIAS=$(aws iam list-account-aliases --query 'AccountAliases[0]' --output text 2>/dev/null || echo "")
ACCOUNT_LABEL="${ACCOUNT_ID}"
[[ -n "$ACCOUNT_ALIAS" && "$ACCOUNT_ALIAS" != "None" ]] && ACCOUNT_LABEL="${ACCOUNT_ID} (${ACCOUNT_ALIAS})"

# ── fetch current period costs ────────────────────────────────────────────────
log "Fetching current period costs by service..."
CURRENT_RAW=$(aws ce get-cost-and-usage \
  --time-period "Start=${START},End=${END}" \
  --granularity MONTHLY \
  --metrics "UnblendedCost" \
  --group-by "Type=DIMENSION,Key=SERVICE" \
  --output json) || die "AWS CLI failed fetching current costs."

# ── fetch previous period costs (for trend) ───────────────────────────────────
log "Fetching previous period costs for trend analysis..."
PREVIOUS_RAW=$(aws ce get-cost-and-usage \
  --time-period "Start=${PREV_START},End=${START}" \
  --granularity MONTHLY \
  --metrics "UnblendedCost" \
  --group-by "Type=DIMENSION,Key=SERVICE" \
  --output json) || die "AWS CLI failed fetching previous costs."

# ── fetch purchase type breakdown ─────────────────────────────────────────────
log "Fetching purchase type breakdown..."
PURCHASE_RAW=$(aws ce get-cost-and-usage \
  --time-period "Start=${START},End=${END}" \
  --granularity MONTHLY \
  --metrics "UnblendedCost" \
  --group-by "Type=DIMENSION,Key=PURCHASE_TYPE" \
  --output json) || die "AWS CLI failed fetching purchase type data."

# ── fetch untagged resource counts ───────────────────────────────────────────
log "Scanning for untagged resources..."
IFS=',' read -ra TAGS_ARRAY <<< "$REQUIRED_TAGS"
REQUIRED_JSON=$(printf '%s\n' "${TAGS_ARRAY[@]}" | jq -R . | jq -s .)

TAGGING_RAW=$(aws resourcegroupstaggingapi get-resources \
  --region "$REGION" \
  --resource-type-filters "ec2:instance" "rds:db" "lambda:function" \
  --output json 2>/dev/null || echo '{"ResourceTagMappingList":[]}')

# ── compute aggregates ────────────────────────────────────────────────────────
CURRENT_TOTAL=$(echo "$CURRENT_RAW" | jq '
  [.ResultsByTime[].Groups[].Metrics.UnblendedCost.Amount | tonumber] | add // 0
')

PREVIOUS_TOTAL=$(echo "$PREVIOUS_RAW" | jq '
  [.ResultsByTime[].Groups[].Metrics.UnblendedCost.Amount | tonumber] | add // 0
')

DAILY_AVG=$(echo "$CURRENT_TOTAL $DAYS" | awk '{printf "%.2f", $1/$2}')

TREND=$(echo "$CURRENT_TOTAL $PREVIOUS_TOTAL" | jq -n '
  input as $cur | input as $prev |
  if $prev == 0 then "N/A"
  else (($cur - $prev) / $prev * 100 | . * 10 | round / 10 | tostring) + "%"
  end
' 2>/dev/null || echo "N/A") 2>/dev/null || TREND="N/A"

TREND_LABEL=$(echo "$CURRENT_TOTAL $PREVIOUS_TOTAL" | awk '
  {cur=$1; prev=$2}
  prev==0 {print "N/A"; exit}
  cur>prev {printf "+%.1f%%", (cur-prev)/prev*100}
  cur<=prev {printf "%.1f%%", (cur-prev)/prev*100}
')

# Top 5 services by cost (current period)
TOP_SERVICES=$(echo "$CURRENT_RAW" | jq -r '
  [ .ResultsByTime[].Groups[] |
    { svc: .Keys[0], cost: (.Metrics.UnblendedCost.Amount | tonumber) }
  ]
  | group_by(.svc)
  | map({ svc: .[0].svc, total: (map(.cost) | add) })
  | sort_by(-.total)
  | .[:5][]
  | "\(.svc)\t\(.total)"
')

# Purchase type breakdown
PURCHASE_BREAKDOWN=$(echo "$PURCHASE_RAW" | jq -r '
  [ .ResultsByTime[].Groups[] |
    { type: .Keys[0], cost: (.Metrics.UnblendedCost.Amount | tonumber) }
  ]
  | group_by(.type)
  | map({ type: .[0].type, total: (map(.cost) | add) })
  | sort_by(-.total)[]
  | "\(.type)\t\(.total)"
')

# Governance: untagged count
TOTAL_SCANNED=$(echo "$TAGGING_RAW" | jq '.ResourceTagMappingList | length')
UNTAGGED_COUNT=$(echo "$TAGGING_RAW" | jq --argjson required "$REQUIRED_JSON" '
  [.ResourceTagMappingList[] |
    . as $r |
    ($r.Tags | map(.Key) | sort) as $present |
    ($required | map(select(. as $k | $present | index($k) | not))) |
    select(length > 0)
  ] | length
')

# ── build markdown ────────────────────────────────────────────────────────────
log "Writing report to ${OUTPUT}..."

{
cat <<HEADER
# FinOps Report — $(date -u +%Y-%m-%d)

**Account:** ${ACCOUNT_LABEL}
**Region:**  ${REGION}
**Period:**  ${START} → ${END} (${DAYS} days)
**Generated:** ${GENERATED}

---

## Cost Summary

| Metric | Value |
|--------|-------|
| Total spend | \$$(printf '%.2f' "$CURRENT_TOTAL") |
| Daily average | \$${DAILY_AVG} |
| Previous period | \$$(printf '%.2f' "$PREVIOUS_TOTAL") |
| Trend | ${TREND_LABEL} |

---

## Top 5 Services by Cost

| # | Service | Cost (USD) | % of Total |
|---|---------|-----------|-----------|
HEADER

i=1
echo "$TOP_SERVICES" | while IFS=$'\t' read -r svc cost; do
  pct=$(echo "$cost $CURRENT_TOTAL" | awk '{printf "%.1f", $1/$2*100}')
  cost_fmt=$(printf '%.2f' "$cost")
  echo "| ${i} | ${svc} | \$${cost_fmt} | ${pct}% |"
  ((i++))
done

cat <<PURCHASE

---

## Purchase Type Breakdown

| Purchase Type | Cost (USD) | % of Total |
|---------------|-----------|-----------|
PURCHASE

echo "$PURCHASE_BREAKDOWN" | while IFS=$'\t' read -r ptype cost; do
  pct=$(echo "$cost $CURRENT_TOTAL" | awk '{printf "%.1f", $1/$2*100}')
  cost_fmt=$(printf '%.2f' "$cost")
  echo "| ${ptype} | \$${cost_fmt} | ${pct}% |"
done

cat <<GOVERNANCE

---

## Governance: Tagging Posture

**Required tags:** \`${REQUIRED_TAGS}\`
**Resources scanned (${REGION}):** ${TOTAL_SCANNED} (ec2:instance, rds:db, lambda:function)
**Resources with missing tags:** ${UNTAGGED_COUNT}

GOVERNANCE

if [[ "$UNTAGGED_COUNT" -gt 0 ]]; then
  echo "> **Action required:** run \`untagged-resources-detector\` for the full list."
  echo "> Untagged resources cannot be attributed to a team or cost center, breaking chargeback."
else
  echo "> All scanned resources have the required tags."
fi

cat <<SAVINGS

---

## Savings Opportunities

SAVINGS

# Compute On-Demand spend for SP simulation
OD_SPEND=$(aws ce get-cost-and-usage \
  --time-period "Start=${START},End=${END}" \
  --granularity MONTHLY \
  --metrics "UnblendedCost" \
  --filter '{"And":[{"Dimensions":{"Key":"PURCHASE_TYPE","Values":["On Demand"]}},{"Dimensions":{"Key":"SERVICE","Values":["Amazon Elastic Compute Cloud - Compute"]}}]}' \
  --output json 2>/dev/null \
  | jq '[.ResultsByTime[].Total.UnblendedCost.Amount | tonumber] | add // 0')

MONTHLY_OD=$(echo "$OD_SPEND $DAYS" | awk '{printf "%.2f", $1/($2/30)}')
ANNUAL_OD=$(echo "$MONTHLY_OD" | awk '{printf "%.2f", $1*12}')

cat <<SP_TABLE
**EC2 On-Demand monthly spend:** \$${MONTHLY_OD}
**Projected annual:** \$${ANNUAL_OD}

| Plan | Est. Savings/yr | Est. Cost/yr |
|------|----------------|-------------|
SP_TABLE

echo "$ANNUAL_OD" | awk '{
  annual=$1
  printf "| Compute SP · 1yr · No Upfront | $%.2f | $%.2f |\n", annual*0.26, annual*0.74
  printf "| Compute SP · 3yr · No Upfront | $%.2f | $%.2f |\n", annual*0.40, annual*0.60
  printf "| EC2 Instance · 1yr · No Upfront | $%.2f | $%.2f |\n", annual*0.31, annual*0.69
  printf "| EC2 Instance · 3yr · No Upfront | $%.2f | $%.2f |\n", annual*0.45, annual*0.55
}'

cat <<FOOTER

> Rates are approximations (us-east-1, Linux, No Upfront). Validate at [AWS Savings Plans Pricing](https://aws.amazon.com/savingsplans/pricing/).

---

*Generated by [pe-finops](https://github.com/msabatino/pe-finops) · finops-report*
FOOTER

} > "$OUTPUT"

echo ""
echo "Report written to: ${OUTPUT}"
echo "Period:   ${START} → ${END}"
printf "Total:    \$%.2f\n" "$CURRENT_TOTAL"
echo "Trend:    ${TREND_LABEL} vs previous ${DAYS} days"
echo "Untagged: ${UNTAGGED_COUNT} / ${TOTAL_SCANNED} resources"
