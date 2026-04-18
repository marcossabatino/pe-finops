# savings-plan-simulator

Analyzes current AWS On-Demand spend and simulates the financial impact of committing to Savings Plans. Shows estimated annual savings, post-commitment cost, and recommended hourly commitment rate for each plan type.

## Usage

```bash
./savings_plan_simulator.sh [--days <n>] [--service ec2|fargate|all]
```

## Examples

```bash
# Simulate based on last 30 days of EC2 On-Demand (default)
./savings_plan_simulator.sh

# Use 90-day baseline for a more stable estimate (avoids one-off spikes)
./savings_plan_simulator.sh --days 90

# Include Fargate and Lambda in the analysis
./savings_plan_simulator.sh --days 30 --service all
```

## Sample Output

```
Analyzing On-Demand spend: 2024-03-17 → 2024-04-17 (30 days)
Services: ec2

Monthly avg (On-Demand):            $4,210.33
Projected annual spend:            $50,523.96
Baseline hourly rate:                  $5.7674/hr

Plan                                 Savings/yr      Cost/yr   Commit/hr     Rate
────────────────────────────────────  ──────────  ──────────  ─────────  ──────
Compute SP   · 1yr · No Upfront       13,136.23   37,387.73     4.2679    ~26%
Compute SP   · 3yr · No Upfront       20,209.58   30,314.38     3.4624    ~40%
EC2 Instance · 1yr · No Upfront       15,662.43   34,861.53     3.9817    ~31%
EC2 Instance · 3yr · No Upfront       22,735.78   27,788.18     3.1741    ~45%

Rates are approximations. Validate at: https://aws.amazon.com/savingsplans/pricing/
Tip: run with --days 90 for a more stable baseline (avoids one-off spikes).
```

## How to interpret

| Column | Meaning |
|--------|---------|
| **Savings/yr** | Estimated annual savings vs. current On-Demand spend |
| **Cost/yr** | Projected annual spend after the commitment |
| **Commit/hr** | The hourly dollar amount you'd commit to |
| **Rate** | Approximate discount over On-Demand |

## Notes

- Discount rates are public AWS averages for **Linux, No Upfront, us-east-1**. Rates vary by instance family, OS, region, and payment option.
- Compute Savings Plans are more flexible (apply to EC2, Fargate, Lambda); EC2 Instance Plans offer higher discounts for a specific instance family.
- Always validate the recommended commitment in the [AWS Cost Management console](https://console.aws.amazon.com/cost-management/home#/savings-plans/overview) before purchasing.
