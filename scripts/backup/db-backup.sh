#!/usr/bin/env bash
#
# db-backup.sh - Dump a MySQL or PostgreSQL database to a gzip file with a
# SHA-256 checksum, then delete backups older than the retention period.
#
# Usage:
#   db-backup.sh -e mysql|postgres -d DATABASE [-o OUTPUT_DIR] [-r RETENTION_DAYS]
#
# Credentials are never passed on the command line (they would be visible
# in `ps`). Use the clients' own mechanisms:
#   MySQL:      ~/.my.cnf  or  MYSQL_HOST / MYSQL_PWD
#   PostgreSQL: ~/.pgpass  or  PGHOST / PGUSER / PGPASSWORD
#
# Exit codes:
#   0  backup written and verified
#   1  dump, compression or verification failed (no partial file is left)
#   2  invalid usage

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/common.sh
source "${SCRIPT_DIR}/../../lib/common.sh"
# shellcheck source=../../lib/notify.sh
source "${SCRIPT_DIR}/../../lib/notify.sh"

ENGINE=""
DATABASE=""
OUTPUT_DIR="/var/backups/db"
RETENTION_DAYS=14

usage() {
  sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
}

while getopts ":e:d:o:r:h" opt; do
  case "$opt" in
    e) ENGINE="$OPTARG" ;;
    d) DATABASE="$OPTARG" ;;
    o) OUTPUT_DIR="$OPTARG" ;;
    r) RETENTION_DAYS="$OPTARG" ;;
    h) usage ;;
    *) usage ;;
  esac
done

[[ "$ENGINE" == mysql || "$ENGINE" == postgres ]] || { log_error "-e must be mysql or postgres"; usage; }
[[ "$DATABASE" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || die "Invalid or missing database name: '${DATABASE}'" 2
if ! is_integer "$RETENTION_DAYS" || (( RETENTION_DAYS < 1 )); then
  die "-r must be a whole number of days >= 1" 2
fi

TMP_FILE=""
cleanup() {
  # Never leave a half-written dump that looks like a real backup.
  [[ -n "$TMP_FILE" && -f "$TMP_FILE" ]] && rm -f "$TMP_FILE"
  return 0
}
trap cleanup EXIT

fail() {
  log_error "$1"
  notify_send critical "Database backup failed: ${DATABASE}" "$1"
  exit 1
}

dump() {
  case "$ENGINE" in
    mysql)
      # --single-transaction gives a consistent snapshot of InnoDB tables
      # without locking them, so the app keeps running during the backup.
      mysqldump --single-transaction --quick --routines --triggers --events \
        --no-tablespaces "$DATABASE"
      ;;
    postgres)
      pg_dump --no-owner --no-privileges "$DATABASE"
      ;;
  esac
}

main() {
  local dump_cmd=mysqldump
  [[ "$ENGINE" == postgres ]] && dump_cmd=pg_dump
  require_cmd "$dump_cmd" gzip sha256sum find

  mkdir -p "$OUTPUT_DIR"
  local stamp final
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  final="${OUTPUT_DIR}/${DATABASE}_${ENGINE}_${stamp}.sql.gz"
  TMP_FILE="${final}.partial"

  log_info "Backing up ${ENGINE} database '${DATABASE}' to ${final}"
  # pipefail makes a failing dump fail the pipeline even though gzip
  # succeeds; without it a truncated dump would be saved as "successful".
  if ! dump | gzip -9 > "$TMP_FILE"; then
    fail "Dump of '${DATABASE}' failed"
  fi
  gzip -t "$TMP_FILE" || fail "Compressed dump failed integrity check"

  # Rename only after everything succeeded: anything matching *.sql.gz is
  # a complete backup.
  mv "$TMP_FILE" "$final"
  TMP_FILE=""
  (cd "$OUTPUT_DIR" && sha256sum "$(basename "$final")" > "$(basename "$final").sha256")

  local size
  size="$(du -h "$final" | cut -f1)"
  log_info "Backup complete (${size}), checksum written to ${final}.sha256"

  # Retention only touches this database's backups, never other files.
  local removed=0 old
  while IFS= read -r -d '' old; do
    rm -f "$old" "${old}.sha256"
    removed=$((removed + 1))
  done < <(find "$OUTPUT_DIR" -maxdepth 1 -type f \
             -name "${DATABASE}_${ENGINE}_*.sql.gz" -mtime "+${RETENTION_DAYS}" -print0)
  (( removed > 0 )) && log_info "Removed ${removed} backup(s) older than ${RETENTION_DAYS} days"
  return 0
}

main
