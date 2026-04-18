# pe-finops

A collection of small, self-contained Bash scripts for AWS FinOps tasks — built for SRE and Platform Engineering day-to-day cost management and governance.

## Requirements

- `aws` (AWS CLI v2)
- `jq`

## Configuration

```bash
export AWS_PROFILE="your-profile"
export AWS_DEFAULT_REGION="us-east-1"
```

Or copy `.env.example` to `.env` and source it:

```bash
cp .env.example .env
source .env
```

> **Note:** Cost Explorer scripts use the global AWS endpoint (us-east-1) regardless of `AWS_DEFAULT_REGION`. The tagging API uses the region you set.

## IAM Permissions Required

```json
{
  "Effect": "Allow",
  "Action": [
    "ce:GetCostAndUsage",
    "sts:GetCallerIdentity",
    "iam:ListAccountAliases",
    "tag:GetResources"
  ],
  "Resource": "*"
}
```

## Scripts

| Script | Description |
|--------|-------------|
| [cost-by-tag](./cost-by-tag/) | Group and rank AWS costs by any tag key (service, env, team) with CSV export |
| [savings-plan-simulator](./savings-plan-simulator/) | Simulate 1yr/3yr Savings Plans commitment and estimated savings from On-Demand spend |
| [untagged-resources-detector](./untagged-resources-detector/) | Detect EC2, RDS, and Lambda resources missing required governance tags |
| [finops-report](./finops-report/) | Generate a full FinOps executive report in Markdown (spend, trends, governance, SP opportunities) |
