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
| Monitoring | [`ssl-cert-expiry.sh`](scripts/monitoring/ssl-cert-expiry.sh) | Days left on TLS certificates, with warning/critical windows and expired detection |
| Monitoring | [`system-snapshot.sh`](scripts/monitoring/system-snapshot.sh) | JSON snapshot of load, CPU, memory, swap and top processes |
| Backup | [`db-backup.sh`](scripts/backup/db-backup.sh) | MySQL/PostgreSQL dump to gzip with SHA-256 checksum, atomic write and retention |
| Backup | [`s3-dir-backup.sh`](scripts/backup/s3-dir-backup.sh) | Directory archive to S3 with date-partitioned keys, SSE, checksum and read-back verification |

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

# Nightly database backup, keeping 14 days (credentials from ~/.my.cnf)
./scripts/backup/db-backup.sh -e mysql -d ticketing_db -o /var/backups/db -r 14

# Verify a backup later
cd /var/backups/db && sha256sum -c ticketing_db_mysql_20261227T020000Z.sql.gz.sha256

# Nightly upload of app data to S3, skipping logs and cache (try -d first)
./scripts/backup/s3-dir-backup.sh -s /srv/ticketing/uploads -b zn-backups -x '*.log' -x cache

# Retention is an S3 lifecycle rule, not the script (30d -> Glacier IR, delete at 1y)
aws s3api put-bucket-lifecycle-configuration --bucket zn-backups \
  --lifecycle-configuration file://docs/s3-backup-lifecycle.json

# JSON snapshot of the host, e.g. for incident notes or a cron history
./scripts/monitoring/system-snapshot.sh -n 10 -p
./scripts/monitoring/system-snapshot.sh | jq '.memory.used_percent'

# Warn 30 days before certificates expire, critical at 7
./scripts/monitoring/ssl-cert-expiry.sh -w 30 -c 7 example.com api.example.com:8443
```

Example cron entry:

```cron
*/5 * * * * /opt/devops-automation-scripts/scripts/monitoring/http-health-check.sh -f /etc/healthcheck/urls.txt >> /var/log/healthcheck.log 2>&1
```

## Notifications

The health, disk and TLS checks can post alerts to Slack, Discord or any
webhook that accepts JSON. Set two environment variables, for example in
the crontab:

```bash
NOTIFY_WEBHOOK_URL=https://hooks.slack.com/services/T000/B000/XXXX
NOTIFY_FORMAT=slack        # slack (default) | discord | json
```

- Exit code 1 sends a **warning** and 2 a **critical**. A healthy run sends nothing.
- Each script sends one message listing all its problems, not one per host or mount.
- If the webhook is down, the script logs a warning and still exits with the
  check's real result, so cron and CI behave the same either way.
- Leave `NOTIFY_WEBHOOK_URL` unset to disable notifications.

The helpers live in [`lib/notify.sh`](lib/notify.sh), so new scripts can
call `notify_exit_status "$status" "title" "${problems[@]}"`.

## Development

```bash
make lint   # shellcheck
make test   # bats
make check  # both
```

Requires `bash` 4+, `shellcheck`, `bats` and `jq`.

## License

MIT
