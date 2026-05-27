# atomic-pg-dump

A PostgreSQL backup script that does **not** silently produce 20-byte files when something is wrong.

```bash
PG_DATABASE=myapp PG_USER=myapp ./pg-dump-atomic.sh
```

## The bug this exists to prevent

Walk into any small/mid sysadmin shop and run this:

```bash
ls -laS /var/backups/postgres/ | head -20
```

Sort by size, look at the bottom. If you see files that are **exactly 20 bytes** or **exactly 80 bytes**, those are not backups. Those are empty gzip headers. The cron has been running for months and nobody noticed.

Three ways this happens:

1. **`pg_dump` fails but `gzip` doesn't.** The canonical `pg_dump | gzip > file.sql.gz` pattern is broken: `$?` reads from gzip, which exits 0 because it successfully compressed... nothing. You need `set -o pipefail`.

2. **The source moves.** Original script targets `docker exec my-pg-container pg_dump ...`. Six months later someone renames or recreates the container. `docker exec` errors to stderr, stdin to gzip is empty, you get a 20-byte file. Nobody sees the stderr because cron drops it.

3. **Disk fills mid-dump.** gzip writes a partial stream. The resulting `.gz` decompresses partially with no error code — `psql` will happily import the first half and exit with a constraint violation that looks like an application bug.

I personally found a production server where the daily backup script had been silently failing for **7 days** because the script was targeting a container that had been deleted during a migration. The cron ran fine. Files were created. They were 20 bytes. The fix that ships in this repo would have caught it on the first day.

## What this script does differently

Six guarantees:

1. **`set -euo pipefail`** at the top. A `pg_dump` failure exits the script with `pg_dump`'s exit code, not gzip's.
2. **Writes to a temp file**, then renames atomically. The previous successful backup stays intact until the new one is fully validated.
3. **Validates exit code.** Implicit via `set -e` + `pipefail`.
4. **Validates minimum size.** Defaults to 1KB — any plausibly-real `pg_dump` produces more than that just from SET statements and search_path setup. Catches the "empty pg_dump" case.
5. **Validates gzip integrity** with `gunzip -t`. Catches mid-stream truncation, disk-full, kernel-OOM-killed-gzip-halfway.
6. **Returns non-zero on any failure.** So cron actually mails you. So your monitoring picks it up. So you find out on day 1, not day 7.

## Configuration

All via env vars. See [`.env.example`](.env.example).

Required:

```bash
PG_DATABASE=myapp
PG_USER=myapp
```

Pick a mode:

```bash
# Mode A: pg_dump runs on this host, connects to PG over TCP/socket
PG_MODE=local
PG_HOST=127.0.0.1
PG_PORT=5432
PGPASSWORD=...     # or use ~/.pgpass

# Mode B: pg_dump runs inside a container via docker exec
PG_MODE=docker
PG_CONTAINER=my-postgres
```

Output:

```bash
BACKUP_DIR=./backups
BACKUP_NAME=myapp.sql.gz
LOG_FILE=./backups/backup.log
MIN_SIZE_BYTES=1024
```

## Running it

### Manually

```bash
chmod +x pg-dump-atomic.sh
source .env       # or export the vars
./pg-dump-atomic.sh
```

Exit codes:

| Code | Meaning |
|---|---|
| 0 | Backup written and verified |
| 1 | Generic failure (any unhandled error caught by `set -e`) |
| 2 | Invalid config (e.g., `PG_MODE=docker` without `PG_CONTAINER`) |
| 3 | Temp file was not created (rare; usually means `pg_dump` failed in a way pipefail somehow missed) |
| 4 | Dump produced a file below the size floor |
| 5 | `gunzip -t` rejected the resulting `.gz` |

### As a cron job

```cron
0 4 * * *  /usr/local/bin/pg-dump-atomic.sh >> /var/log/pg-dump.log 2>&1
```

The `>> ... 2>&1` is important: by default cron mails stderr but not stdout, and the script logs OK lines to stderr (so they show up in the cron mail too). Or use the systemd unit below if you want journal-native logs.

### As a systemd timer

```bash
sudo install -m 755 pg-dump-atomic.sh /usr/local/bin/pg-dump-atomic.sh
sudo cp systemd/pg-dump-atomic.{service,timer} /etc/systemd/system/
sudo cp .env.example /etc/atomic-pg-dump.env
sudo chmod 600 /etc/atomic-pg-dump.env
sudo nano /etc/atomic-pg-dump.env

sudo mkdir -p /var/lib/atomic-pg-dump
sudo chown postgres:postgres /var/lib/atomic-pg-dump

sudo systemctl daemon-reload
sudo systemctl enable --now pg-dump-atomic.timer

# Trigger once to verify
sudo systemctl start pg-dump-atomic.service
sudo journalctl -u pg-dump-atomic.service -n 20
```

## Testing that it works

The real test is restoring it. Pick a random recent backup and pipe it back in:

```bash
gunzip -c backups/myapp.sql.gz | psql -h test-pg -U postgres -d myapp_restored
```

You can also force each failure path to verify the script catches it:

```bash
# Force "source missing" (will hit exit 4 or 5)
PG_DATABASE=does-not-exist ./pg-dump-atomic.sh

# Force size-floor failure (will hit exit 4)
MIN_SIZE_BYTES=999999999 ./pg-dump-atomic.sh

# Force gzip integrity failure (truncate manually after a successful run)
./pg-dump-atomic.sh
truncate -s 200 backups/myapp.sql.gz
gunzip -t backups/myapp.sql.gz   # this is what the script runs internally
```

## What this script does NOT do

- **Encryption** — pipe the output through `gpg` or `age` if you need it at rest. The script writes to disk first then mvs, so insert encryption between `pg_dump` and `gzip`, or as a post-step before the mv.
- **Off-site upload** — separate concern; chain a second unit/cron after this one. Doing it inline would mean the local backup is held hostage by S3 being slow.
- **Rotation / retention** — explicit non-goal. `BACKUP_NAME` is fixed; each run overwrites the prior. If you need 7-day retention, change `BACKUP_NAME` to include `$(date +%F)` and add a `find ... -mtime +7 -delete` step after the mv.
- **Multiple databases** — call the script once per database in a wrapper. Keeps each backup's success/failure independent.
- **Point-in-time recovery** — that's WAL archiving, not `pg_dump`. Use `pgBackRest` or `wal-g` if you need it.

## License

MIT. See [LICENSE](LICENSE).
