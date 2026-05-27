#!/usr/bin/env bash
#
# pg-dump-atomic.sh — PostgreSQL backup that does not lie to you.
#
# Default `pg_dump | gzip > file.sql.gz` has three silent failure modes:
#   1. pg_dump errors -> gzip still writes a valid 20-byte header + EOF.
#      You get a "successful" file every night that restores to nothing.
#   2. Disk fills mid-stream -> truncated .gz that decompresses partially
#      with no obvious error until you actually run psql against it.
#   3. Source container/host moves -> docker exec fails -> stdin to gzip
#      is empty -> same 20-byte file, same fake-OK.
#
# This script avoids all three:
#   - set -o pipefail catches pg_dump failures even with | gzip
#   - dumps to a TEMP path on the same filesystem, never overwriting prior backup
#   - validates: exit code, minimum size, gunzip -t integrity
#   - only mv's to FINAL path after all three checks pass (atomic on same fs)
#   - on any failure, prior backup is untouched and exit code is non-zero
#     (so cron actually tells you)
#
# Configure via env vars; see .env.example for the full list.

set -euo pipefail

# -- Config (env vars, with defaults) -----------------------------------------

# Where pg_dump runs. Two modes:
#   PG_MODE=local  -> pg_dump on the host, talking to PG over TCP/socket
#   PG_MODE=docker -> docker exec into a container that has pg_dump installed
PG_MODE="${PG_MODE:-local}"

# Common
PG_DATABASE="${PG_DATABASE:?PG_DATABASE is required}"
PG_USER="${PG_USER:?PG_USER is required}"

# Local mode
PG_HOST="${PG_HOST:-127.0.0.1}"
PG_PORT="${PG_PORT:-5432}"
PGPASSWORD="${PGPASSWORD:-}"           # optional; can also use ~/.pgpass

# Docker mode
PG_CONTAINER="${PG_CONTAINER:-}"       # required when PG_MODE=docker

# Output
BACKUP_DIR="${BACKUP_DIR:-./backups}"
BACKUP_NAME="${BACKUP_NAME:-${PG_DATABASE}.sql.gz}"
LOG_FILE="${LOG_FILE:-${BACKUP_DIR}/backup.log}"

# Minimum size in bytes below which we treat the dump as failed.
# Empty pg_dump still outputs ~80 bytes of SET/SELECT statements, so 1KB
# is a safe floor that catches the "20 byte gzip header only" case.
MIN_SIZE_BYTES="${MIN_SIZE_BYTES:-1024}"

# -- Setup --------------------------------------------------------------------

mkdir -p "${BACKUP_DIR}"
mkdir -p "$(dirname "${LOG_FILE}")"

BACKUP_FINAL="${BACKUP_DIR}/${BACKUP_NAME}"
BACKUP_TEMP="${BACKUP_DIR}/.${BACKUP_NAME}.tmp.$$"

log() {
  local msg="[$(date -Iseconds)] $*"
  echo "${msg}" | tee -a "${LOG_FILE}" >&2
}

cleanup() {
  # Always remove temp on exit, even on success (we mv'd, so it's already gone
  # in the success path; this handles every failure path).
  rm -f "${BACKUP_TEMP}"
}
trap cleanup EXIT

# -- Dump ---------------------------------------------------------------------

log "Starting dump: db=${PG_DATABASE} mode=${PG_MODE} -> ${BACKUP_FINAL}"

case "${PG_MODE}" in
  local)
    # pipefail is critical here: without it, $? is gzip's exit code, not pg_dump's
    PGPASSWORD="${PGPASSWORD}" pg_dump \
      -h "${PG_HOST}" \
      -p "${PG_PORT}" \
      -U "${PG_USER}" \
      -d "${PG_DATABASE}" \
      --no-owner \
      --no-acl \
      | gzip -c > "${BACKUP_TEMP}"
    ;;
  docker)
    if [[ -z "${PG_CONTAINER}" ]]; then
      log "ERROR: PG_MODE=docker requires PG_CONTAINER"
      exit 2
    fi
    docker exec -i "${PG_CONTAINER}" pg_dump \
      -U "${PG_USER}" \
      -d "${PG_DATABASE}" \
      --no-owner \
      --no-acl \
      | gzip -c > "${BACKUP_TEMP}"
    ;;
  *)
    log "ERROR: invalid PG_MODE=${PG_MODE} (expected: local | docker)"
    exit 2
    ;;
esac

# -- Validate -----------------------------------------------------------------

# 1. File exists (defensive — pipefail should have caught earlier failures)
if [[ ! -f "${BACKUP_TEMP}" ]]; then
  log "ERROR: temp backup not created at ${BACKUP_TEMP}"
  exit 3
fi

# 2. Size above floor
size_bytes=$(stat -c%s "${BACKUP_TEMP}" 2>/dev/null || stat -f%z "${BACKUP_TEMP}")
if (( size_bytes < MIN_SIZE_BYTES )); then
  log "ERROR: dump is too small (${size_bytes} bytes < ${MIN_SIZE_BYTES} bytes) — keeping prior backup"
  exit 4
fi

# 3. Gzip integrity (catches mid-stream truncation, corrupted output)
if ! gunzip -t "${BACKUP_TEMP}" 2>>"${LOG_FILE}"; then
  log "ERROR: gunzip -t failed — backup is corrupted, keeping prior backup"
  exit 5
fi

# -- Atomic swap --------------------------------------------------------------

# mv within the same filesystem is atomic (rename(2)). Prior backup stays
# intact until this single syscall succeeds.
mv "${BACKUP_TEMP}" "${BACKUP_FINAL}"

size_human=$(du -h "${BACKUP_FINAL}" | cut -f1)
log "OK: backup complete (${size_human}, ${size_bytes} bytes)"

# Trap will clean up temp if anything left it behind (shouldn't, but defensive).
