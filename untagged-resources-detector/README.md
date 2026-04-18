# untagged-resources-detector

Scans AWS resources for missing governance tags using the Resource Groups Tagging API. A single API call covers multiple resource types efficiently — no per-resource polling.

## Usage

```bash
./untagged_resources_detector.sh [--tags <tag,...>] [--services <type,...>] [--region <r>] [--output table|json|csv]
```

## Examples

```bash
# Default: check env, owner, service tags on EC2, RDS, Lambda
./untagged_resources_detector.sh

# Custom required tags
./untagged_resources_detector.sh --tags env,owner,service,cost-center

# Check only EC2 and RDS, export to CSV for a compliance report
./untagged_resources_detector.sh --services ec2:instance,rds:db --output csv > untagged.csv

# Multi-region scan (run once per region)
for region in us-east-1 us-west-2 eu-west-1; do
  echo "=== $region ==="
  ./untagged_resources_detector.sh --region "$region"
done
```

## Supported resource types

`ec2:instance`, `rds:db`, `lambda:function`, `s3:bucket`, `ecs:cluster`, `eks:cluster`

## Sample Output

```
Required tags: env,owner,service
Services:      ec2:instance,rds:db,lambda:function
Region:        us-east-1

Resource Type          Resource ID                              Missing Tags
──────────────────────  ────────────────────────────────────────  ─────────────────────────
ec2:instance           i-0a1b2c3d4e5f6a7b8                      owner, service
ec2:instance           i-0f9e8d7c6b5a4321                       env
lambda:function        process-payments-prod                    owner, service
rds:db                 mysql-analytics-prod                     env, owner, service

Summary: 4 of 47 resources missing at least one required tag.
```

## Why this matters

Untagged resources break:
- **Chargeback/showback** — costs can't be attributed to a team or product
- **Compliance** — many organizations mandate tag policies for audit trails
- **Automation** — lifecycle policies (e.g., stop dev instances at night) rely on tags
