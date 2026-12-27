#!/usr/bin/env bats

SCRIPT="${BATS_TEST_DIRNAME}/../scripts/backup/db-backup.sh"

setup() {
  STUB_DIR="$(mktemp -d)"
  OUT="$(mktemp -d)"
  # Stub dump tools: print a small SQL dump, record their arguments, and
  # fail halfway through when DUMP_FAIL=1 (simulating a dropped connection).
  for tool in mysqldump pg_dump; do
    cat > "${STUB_DIR}/${tool}" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" > "${STUB_DIR}/${tool}.args"
echo "-- ${tool} dump"
echo "CREATE TABLE tickets (id INT);"
if [[ "\${DUMP_FAIL:-0}" == 1 ]]; then
  echo "error: lost connection" >&2
  exit 2
fi
echo "INSERT INTO tickets VALUES (1);"
STUB
    chmod +x "${STUB_DIR}/${tool}"
  done
  PATH="${STUB_DIR}:${PATH}"
  unset NOTIFY_WEBHOOK_URL
}

teardown() {
  rm -rf "$STUB_DIR" "$OUT"
}

backups() {
  find "$OUT" -maxdepth 1 -name '*.sql.gz' | sort
}

@test "mysql backup is gzipped, complete and has a valid checksum" {
  run "$SCRIPT" -e mysql -d ticketing_db -o "$OUT"
  [ "$status" -eq 0 ]
  file="$(backups)"
  [[ "$file" == "$OUT"/ticketing_db_mysql_*.sql.gz ]]
  zcat "$file" | grep -q "INSERT INTO tickets"
  (cd "$OUT" && sha256sum -c "$(basename "$file").sha256")
}

@test "mysqldump uses a consistent snapshot without locking tables" {
  run "$SCRIPT" -e mysql -d ticketing_db -o "$OUT"
  grep -q -- "--single-transaction" "${STUB_DIR}/mysqldump.args"
  grep -q "ticketing_db" "${STUB_DIR}/mysqldump.args"
}

@test "postgres backups use pg_dump" {
  run "$SCRIPT" -e postgres -d app -o "$OUT"
  [ "$status" -eq 0 ]
  [[ "$(backups)" == "$OUT"/app_postgres_*.sql.gz ]]
  zcat "$(backups)" | grep -q -- "-- pg_dump dump"
}

@test "a failed dump exits 1 and leaves no backup or partial file" {
  DUMP_FAIL=1 run "$SCRIPT" -e mysql -d ticketing_db -o "$OUT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Dump of 'ticketing_db' failed"* ]]
  [ -z "$(ls -A "$OUT")" ]
}

@test "retention removes only this database's old backups" {
  touch -d '20 days ago' "$OUT/ticketing_db_mysql_20200101T000000Z.sql.gz" \
                         "$OUT/ticketing_db_mysql_20200101T000000Z.sql.gz.sha256" \
                         "$OUT/other_db_mysql_20200101T000000Z.sql.gz" \
                         "$OUT/notes.txt"
  touch -d '3 days ago' "$OUT/ticketing_db_mysql_20261224T000000Z.sql.gz"

  run "$SCRIPT" -e mysql -d ticketing_db -o "$OUT" -r 14
  [ "$status" -eq 0 ]
  [ ! -e "$OUT/ticketing_db_mysql_20200101T000000Z.sql.gz" ]
  [ ! -e "$OUT/ticketing_db_mysql_20200101T000000Z.sql.gz.sha256" ]
  [ -e "$OUT/ticketing_db_mysql_20261224T000000Z.sql.gz" ]
  [ -e "$OUT/other_db_mysql_20200101T000000Z.sql.gz" ]
  [ -e "$OUT/notes.txt" ]
  [[ "$output" == *"Removed 1 backup(s)"* ]]
}

@test "rejects an unknown engine" {
  run "$SCRIPT" -e oracle -d app -o "$OUT"
  [ "$status" -eq 2 ]
}

@test "rejects database names that could inject options or paths" {
  run "$SCRIPT" -e mysql -d "--all-databases" -o "$OUT"
  [ "$status" -eq 2 ]
  run "$SCRIPT" -e mysql -d "../etc" -o "$OUT"
  [ "$status" -eq 2 ]
}

@test "rejects invalid retention" {
  run "$SCRIPT" -e mysql -d app -o "$OUT" -r 0
  [ "$status" -eq 2 ]
}
