#!/usr/bin/env bash
# Detects AWS resources missing required governance tags across multiple services.
# Uses the AWS Resource Groups Tagging API for efficient cross-service scanning.
#
# Usage:
#   ./untagged_resources_detector.sh [--tags <tag,...>] [--services <type,...>] [--region <r>] [--output table|json|csv]
#
# Examples:
#   ./untagged_resources_detector.sh
#   ./untagged_resources_detector.sh --tags env,owner,service
#   ./untagged_resources_detector.sh --services ec2:instance,rds:db --output csv
#   ./untagged_resources_detector.sh --tags team,cost-center --region us-west-2
#
# Supported resource types (--services):
#   ec2:instance, rds:db, lambda:function, s3:bucket, ecs:cluster, eks:cluster
#
# Dependencies: aws, jq
# Env vars: AWS_PROFILE or AWS_ACCESS_KEY_ID + AWS_SECRET_ACCESS_KEY

set -euo pipefail

# ── defaults ──────────────────────────────────────────────────────────────────
REQUIRED_TAGS="env,owner,service"
SERVICES="ec2:instance,rds:db,lambda:function"
REGION="${AWS_DEFAULT_REGION:-us-east-1}"
OUTPUT="table"

# ── helpers ───────────────────────────────────────────────────────────────────
usage() {
  grep '^#' "$0" | grep -v '#!/' | sed 's/^# \{0,1\}//'
  exit 0
}

die()     { echo "ERROR: $*" >&2; exit 1; }
require() { command -v "$1" &>/dev/null || die "'$1' is required but not installed."; }

# ── parse args ────────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tags)     REQUIRED_TAGS="$2"; shift 2 ;;
    --services) SERVICES="$2";      shift 2 ;;
    --region)   REGION="$2";        shift 2 ;;
    --output)   OUTPUT="$2";        shift 2 ;;
    --help|-h)  usage ;;
    *) die "Unknown argument: $1" ;;
  esac
done

# ── validate ──────────────────────────────────────────────────────────────────
require aws
require jq

[[ "$OUTPUT" =~ ^(table|json|csv)$ ]] || die "--output must be table, json, or csv."

# Convert comma-separated strings to arrays
IFS=',' read -ra TAGS_ARRAY     <<< "$REQUIRED_TAGS"
IFS=',' read -ra SERVICES_ARRAY <<< "$SERVICES"

# Build CLI args for resource type filters (space-separated list)
RESOURCE_TYPE_ARGS=()
for svc in "${SERVICES_ARRAY[@]}"; do
  RESOURCE_TYPE_ARGS+=(--resource-type-filters "$svc")
done

# ── fetch all resources with tags ─────────────────────────────────────────────
[[ "$OUTPUT" == "table" ]] && {
  echo "Required tags: ${REQUIRED_TAGS}"
  echo "Services:      ${SERVICES}"
  echo "Region:        ${REGION}"
  echo ""
}

ALL_RESOURCES=$(aws resourcegroupstaggingapi get-resources \
  --region "$REGION" \
  "${RESOURCE_TYPE_ARGS[@]}" \
  --output json) || die "AWS CLI request failed."

TOTAL=$(echo "$ALL_RESOURCES" | jq '.ResourceTagMappingList | length')

if [[ "$TOTAL" -eq 0 ]]; then
  echo "No resources found for the specified types in ${REGION}."
  exit 0
fi

# ── detect missing tags ───────────────────────────────────────────────────────
# For each resource, check which required tags are absent
REQUIRED_JSON=$(printf '%s\n' "${TAGS_ARRAY[@]}" | jq -R . | jq -s .)

VIOLATIONS=$(echo "$ALL_RESOURCES" | jq --argjson required "$REQUIRED_JSON" '
  .ResourceTagMappingList[] |
  . as $resource |
  ($resource.Tags | map(.Key) | sort) as $present |
  ($required | map(select(. as $r | $present | index($r) | not))) as $missing |
  select($missing | length > 0) |
  {
    arn:          $resource.ResourceARN,
    resource_type: ($resource.ResourceARN | split(":") | .[2] + ":" + (.[5] | split("/")[0])),
    resource_id:  ($resource.ResourceARN | split("/") | last),
    missing_tags: ($missing | join(", ")),
    missing_count: ($missing | length)
  }
')

VIOLATION_COUNT=$(echo "$VIOLATIONS" | jq -s 'length')

if [[ "$VIOLATION_COUNT" -eq 0 ]]; then
  echo "All ${TOTAL} resources have the required tags: ${REQUIRED_TAGS}"
  exit 0
fi

# ── output ────────────────────────────────────────────────────────────────────
case "$OUTPUT" in
  json)
    echo "$VIOLATIONS" | jq -s '.'
    ;;

  csv)
    echo "resource_type,resource_id,missing_tags,arn"
    echo "$VIOLATIONS" | jq -r '
      [.resource_type, .resource_id, .missing_tags, .arn] | @csv
    '
    ;;

  table)
    echo "$VIOLATIONS" | jq -s 'sort_by(.resource_type, .resource_id)' | jq -r '
      .[] | "\(.resource_type)\t\(.resource_id)\t\(.missing_tags)"
    ' | {
      printf "%-22s %-40s %s\n" "Resource Type" "Resource ID" "Missing Tags"
      echo   "──────────────────────  ────────────────────────────────────────  ─────────────────────────"
      while IFS=$'\t' read -r rtype rid missing; do
        printf "%-22s %-40s %s\n" "$rtype" "$rid" "$missing"
      done
    }

    echo ""
    echo "Summary: ${VIOLATION_COUNT} of ${TOTAL} resources missing at least one required tag."
    ;;
esac
