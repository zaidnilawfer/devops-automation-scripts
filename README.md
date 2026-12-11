# DevOps Automation Scripts

![CI](https://github.com/zaidnilawfer/devops-automation-scripts/actions/workflows/ci.yml/badge.svg)
![Shell](https://img.shields.io/badge/Shell-Bash-4EAA25)
![License](https://img.shields.io/badge/License-MIT-blue)

Production-style Bash and Python tools for everyday operations: monitoring,
backups, security hardening, maintenance and AWS housekeeping. Every script
is linted with ShellCheck, covered by tests and safe to run from cron or CI.

## Scripts

| Area | Script | Purpose |
| --- | --- | --- |
| Monitoring | [`http-health-check.sh`](scripts/monitoring/http-health-check.sh) | Check HTTP endpoints with retries, timeouts and an expected status |
| Monitoring | [`disk-usage-alert.sh`](scripts/monitoring/disk-usage-alert.sh) | Warning and critical alerts for filesystem usage |

More are on the way. See the [roadmap](ROADMAP.md).

## Conventions

All scripts follow the same rules:

- `set -Eeuo pipefail` and a shared [`lib/common.sh`](lib/common.sh) for
  logging, `die` and dependency checks
- `-h` prints usage. Exit codes are documented in each script header.
- No colours when output is not a terminal, so cron logs stay clean
- Every script passes `shellcheck` and has a `bats` test in [`tests/`](tests)

## Usage

```bash
# Check endpoints (exit 1 if any are down)
./scripts/monitoring/http-health-check.sh -t 3 -r 2 https://example.com https://api.example.com

# Or from a file, one URL per line
./scripts/monitoring/http-health-check.sh -f urls.txt

# Alert when disks pass 75% (warning) or 90% (critical)
./scripts/monitoring/disk-usage-alert.sh -w 75 -c 90
```

Example cron entry:

```cron
*/5 * * * * /opt/devops-automation-scripts/scripts/monitoring/http-health-check.sh -f /etc/healthcheck/urls.txt >> /var/log/healthcheck.log 2>&1
```

## Development

```bash
make lint   # shellcheck
make test   # bats
make check  # both
```

Requires `bash` 4+, `shellcheck` and `bats`.

## License

MIT
