# cost-by-tag

Groups AWS costs by a tag key, showing spend distribution and percentage of total. Useful for chargeback/showback reports and identifying which teams, environments, or services drive costs.

## Usage

```bash
./cost_by_tag.sh [--tag <key>] [--days <n>] [--granularity DAILY|MONTHLY] [--top <n>] [--csv]
```

## Examples

```bash
# Cost by service tag, last 30 days (default)
./cost_by_tag.sh

# Cost by environment tag, last 7 days with daily granularity
./cost_by_tag.sh --tag env --days 7 --granularity DAILY

# Top 10 teams by spend, export to CSV
./cost_by_tag.sh --tag team --top 10 --csv > team-costs.csv

# Cost by cost-center tag, last quarter
./cost_by_tag.sh --tag cost-center --days 90
```

## Sample Output

```
Tag key:     service
Period:      2024-03-17 → 2024-04-17
Granularity: MONTHLY

Tag [service]                            Cost (USD)   % Total
────────────────────────────────────────  ──────────  ───────
checkout-api                               4,210.33    34.1%
user-service                               2,105.20    17.0%
data-pipeline                              1,890.44    15.3%
(untagged)                                 1,430.00    11.6%
recommendation-engine                      1,200.10     9.7%
────────────────────────────────────────  ──────────  ───────
TOTAL                                     12,345.67
```

## Notes

- Tag keys must be activated as **Cost Allocation Tags** in AWS Billing → Cost allocation tags, or no data will be returned.
- `(untagged)` represents resources with no value for the specified tag key.
- Use `--csv` to pipe into reporting tools or spreadsheets.
