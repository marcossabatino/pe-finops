# finops-report

Generates a comprehensive FinOps executive report in Markdown. Covers cost summary, top services by spend, period-over-period trend, purchase type breakdown (On-Demand vs Savings Plans vs Reserved), governance posture, and Savings Plans opportunities — all in a single command.

## Usage

```bash
./finops_report.sh [--days <n>] [--tags <tag,...>] [--region <r>] [--output <file>]
```

## Examples

```bash
# Monthly report with defaults
./finops_report.sh

# Weekly report saved to a specific file
./finops_report.sh --days 7 --output weekly-report.md

# Custom required tags and region
./finops_report.sh --days 30 --tags env,owner,team,cost-center --region us-west-2
```

## Sample Output

The script prints a summary to stdout and writes the full report to a `.md` file:

```
Generating FinOps report...
Period: 2024-03-17 → 2024-04-17 (30 days)

  → Fetching account info...
  → Fetching current period costs by service...
  → Fetching previous period costs for trend analysis...
  → Fetching purchase type breakdown...
  → Scanning for untagged resources...
  → Writing report to finops-report-2024-04-17.md...

Report written to: finops-report-2024-04-17.md
Period:   2024-03-17 → 2024-04-17
Total:    $12,345.67
Trend:    +8.3% vs previous 30 days
Untagged: 4 / 47 resources
```

The Markdown report includes:

| Section | Content |
|---------|---------|
| **Cost Summary** | Total, daily average, previous period, trend |
| **Top 5 Services** | Ranked by cost with % of total |
| **Purchase Type Breakdown** | On-Demand vs Savings Plans vs Reserved vs Spot |
| **Governance** | Untagged resource count across EC2, RDS, Lambda |
| **Savings Opportunities** | Simulated 1yr/3yr Savings Plans from On-Demand spend |

## Notes

- Generated `.md` files are excluded from git via `.gitignore` — they're point-in-time snapshots, not versioned artifacts.
- Share reports with finance or leadership teams by converting to PDF: `pandoc finops-report-*.md -o report.pdf`
- The governance section scans only the configured `--region`. Run per-region for multi-region accounts.
