# Roadmap

Planned work, roughly in order. Each item ships with tests and docs.

## Monitoring
- [x] HTTP health check with retries and URL file input
- [x] Disk usage alert with warning/critical thresholds
- [ ] SSL certificate expiry checker (days-left threshold, multiple hosts)
- [ ] System resource snapshot (CPU, memory, load, top processes) as JSON
- [ ] Slack/webhook notifier helper used by all monitoring scripts

## Backup
- [ ] MySQL/PostgreSQL dump with gzip, retention and checksum
- [ ] Directory backup to S3 with timestamped keys and lifecycle-friendly prefixes
- [ ] Backup restore verification script

## Security
- [ ] Linux server hardening (SSH config, UFW, fail2ban, unattended upgrades) with dry-run mode
- [ ] User audit: sudoers, accounts without passwords, stale users
- [ ] Open port and listening service report

## Maintenance
- [ ] Log rotation and cleanup by age and size
- [ ] Docker cleanup (dangling images, stopped containers, unused volumes) with dry run
- [ ] Zero-downtime app deploy script (symlink releases + rollback)

## AWS (Python + boto3)
- [ ] Unused resources report (unattached EBS, idle EIPs, old snapshots)
- [ ] EC2 start/stop scheduler by tag
- [ ] Monthly cost breakdown via Cost Explorer API
- [ ] S3 bucket security audit (public access, encryption, versioning)

## Repo quality
- [x] ShellCheck + bats CI
- [ ] Python lint/test job (ruff + pytest + moto)
- [ ] Release workflow that packages scripts as a tarball
