#!/usr/bin/env bash
# Simulates AWS Savings Plans commitment and estimated annual savings.
# Analyzes current On-Demand spend and projects 1yr/3yr plan options.
#
# Usage:
#   ./savings_plan_simulator.sh [--days <n>] [--service ec2|fargate|all]
#
# Examples:
#   ./savings_plan_simulator.sh
#   ./savings_plan_simulator.sh --days 90
#   ./savings_plan_simulator.sh --days 30 --service all
#
# Note: Discount rates are approximations based on AWS public pricing (Linux,
#       No Upfront, us-east-1). Always validate in the AWS Cost Management
#       console before committing to a plan.
#
# Dependencies: aws, jq
# Env vars: AWS_PROFILE or AWS_ACCESS_KEY_ID + AWS_SECRET_ACCESS_KEY

set -euo pipefail

# ── defaults ──────────────────────────────────────────────────────────────────
DAYS=30
SERVICE="ec2"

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
    --days)    DAYS="$2";    shift 2 ;;
    --service) SERVICE="$2"; shift 2 ;;
    --help|-h) usage ;;
    *) die "Unknown argument: $1" ;;
  esac
done

# ── validate ──────────────────────────────────────────────────────────────────
require aws
require jq

[[ "$DAYS"    =~ ^[0-9]+$ ]]          || die "--days must be a positive integer."
[[ "$SERVICE" =~ ^(ec2|fargate|all)$ ]] || die "--service must be ec2, fargate, or all."

END=$(date -u +%Y-%m-%d)
START=$(date_sub "$DAYS")

# ── build service filter ──────────────────────────────────────────────────────
case "$SERVICE" in
  ec2)     SERVICE_NAMES='["Amazon Elastic Compute Cloud - Compute"]' ;;
  fargate) SERVICE_NAMES='["AWS Fargate"]' ;;
  all)     SERVICE_NAMES='["Amazon Elastic Compute Cloud - Compute","AWS Fargate","AWS Lambda"]' ;;
esac

FILTER=$(jq -cn \
  --argjson services "$SERVICE_NAMES" \
  '{"And":[
    {"Dimensions":{"Key":"PURCHASE_TYPE","Values":["On Demand"]}},
    {"Dimensions":{"Key":"SERVICE","Values":$services}}
  ]}')

# ── fetch ─────────────────────────────────────────────────────────────────────
echo "Analyzing On-Demand spend: ${START} → ${END} (${DAYS} days)"
echo "Services: ${SERVICE}"
echo ""

RESPONSE=$(aws ce get-cost-and-usage \
  --time-period "Start=${START},End=${END}" \
  --granularity MONTHLY \
  --metrics "UnblendedCost" \
  --filter "$FILTER" \
  --output json) || die "AWS CLI request failed. Ensure Cost Explorer is enabled."

# ── compute metrics ───────────────────────────────────────────────────────────
METRICS=$(echo "$RESPONSE" | jq '
  {
    total:        ([.ResultsByTime[].Total.UnblendedCost.Amount | tonumber] | add // 0),
    months:       (.ResultsByTime | length),
    monthly_avg:  ([.ResultsByTime[].Total.UnblendedCost.Amount | tonumber] | add // 0)
                  / (.ResultsByTime | length)
  }
  | . + {
    annual_proj:       (.monthly_avg * 12),
    commitment_hourly: (.monthly_avg / 730)
  }
')

MONTHLY_AVG=$(echo "$METRICS"   | jq '.monthly_avg')
ANNUAL_PROJ=$(echo "$METRICS"   | jq '.annual_proj')
HOURLY=$(echo "$METRICS"        | jq '.commitment_hourly')
MONTHS=$(echo "$METRICS"        | jq '.months')

if [[ "$(echo "$ANNUAL_PROJ" | jq '. == 0')" == "true" ]]; then
  echo "No On-Demand spend found for the selected service(s) in this period."
  exit 0
fi

# ── savings plan options ──────────────────────────────────────────────────────
# Approximate discount rates (public AWS pricing, us-east-1, No Upfront)
PLANS=$(echo "$ANNUAL_PROJ" | jq '
  . as $annual |
  [
    { name: "Compute SP   · 1yr · No Upfront", rate: 0.26 },
    { name: "Compute SP   · 3yr · No Upfront", rate: 0.40 },
    { name: "EC2 Instance · 1yr · No Upfront", rate: 0.31 },
    { name: "EC2 Instance · 3yr · No Upfront", rate: 0.45 }
  ]
  | map(. + {
    savings:    ($annual * .rate   | . * 100 | round / 100),
    after:      ($annual * (1 - .rate) | . * 100 | round / 100),
    commitment: ($annual * (1 - .rate) / 8760 | . * 10000 | round / 10000)
  })
')

# ── print results ─────────────────────────────────────────────────────────────
printf "%-35s %s\n"  "Analysis window:"            "${MONTHS} month(s)"
printf "%-35s \$%.2f\n" "Monthly avg (On-Demand):" "$MONTHLY_AVG"
printf "%-35s \$%.2f\n" "Projected annual spend:"  "$ANNUAL_PROJ"
printf "%-35s \$%.4f/hr\n" "Baseline hourly rate:"  "$HOURLY"
echo ""

printf "%-36s %12s %12s %12s %8s\n" "Plan" "Savings/yr" "Cost/yr" "Commit/hr" "Rate"
echo   "────────────────────────────────────  ──────────  ──────────  ─────────  ──────"

echo "$PLANS" | jq -r '.[] |
  "\(.name)\t\(.savings)\t\(.after)\t\(.commitment)\t\(.rate * 100 | floor)%"
' | while IFS=$'\t' read -r name savings after commit rate; do
  printf "%-36s %12.2f %12.2f %12.4f %7s\n" "$name" "$savings" "$after" "$commit" "~${rate}"
done

echo ""
echo "Rates are approximations. Validate at: https://aws.amazon.com/savingsplans/pricing/"
echo "Tip: run with --days 90 for a more stable baseline (avoids one-off spikes)."
