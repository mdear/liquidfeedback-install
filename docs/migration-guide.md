# Migration Guide — LiquidFeedback 3.x to 4.x

This guide covers migrating an existing LiquidFeedback 3.2.x instance to LiquidFeedback 4.x using this Docker setup.

## Overview

The migration involves:

1. **Backing up** the existing v3.2.x PostgreSQL database
2. **Loading** the backup into the new Dockerized PostgreSQL 15
3. **Running** the schema migration scripts (3.2.2 → 4.0.0 → 4.1.0 → 4.2.1 → 4.2.2)
4. **Adjusting** settings for the new version
5. **Starting** the new Docker stack

### Migration Path

```
v3.2.2 → v4.0.0 → v4.1.0 → v4.2.1 → v4.2.2
```

Each step applies a SQL migration script shipped with LiquidFeedback Core. They must be applied in order.

---

## Prerequisites

- A working LiquidFeedback 3.2.x instance (Docker or native)
- SSH access to both old and new servers (or same server)
- This Docker project cloned and configured per the [Installation Guide](installation-guide.md)

---

## Step 1: Back Up the Existing Database

### From a Docker container

```bash
# Find the container name
docker ps

# Dump the database
docker exec <container_name> pg_dump -U www-data liquid_feedback \
    > liquid_feedback_backup_$(date +%Y%m%d).sql
```

### From a native PostgreSQL installation

```bash
sudo -u postgres pg_dump liquid_feedback \
    > liquid_feedback_backup_$(date +%Y%m%d).sql
```

### Verify the backup

```bash
# Check it's not empty and has the right version
head -50 liquid_feedback_backup_*.sql
grep -i "liquid_feedback_version" liquid_feedback_backup_*.sql
```

> **⚠️ Keep this backup safe.** Store a copy somewhere off-server before proceeding.

### Snapshot the old Docker container (recommended)

If your existing v3 instance runs in Docker, capture the entire container as a reusable image **before** you change anything. This preserves the running OS, PostgreSQL data directory, LiquidFeedback binaries, and configuration in a single artifact — a more complete safety net than the SQL dump alone:

```bash
# Find the old container name
docker ps --format '{{.Names}}  {{.Image}}  {{.Status}}'

# Commit it to a local image
docker commit <old_container_name> <old_container_name>_snapshot

# Verify
docker images | grep snapshot
```

This takes only seconds and costs no downtime. If the migration fails you can relaunch the old system instantly (see [Rollback](#rollback)).

> **Note:** `deploy.sh` performs this snapshot automatically. If you're using the automated deployment script you can skip this manual step.

---

## Step 2: Copy Backup to the New Server

```bash
scp liquid_feedback_backup_20260313.sql root@new-server:/root/
```

---

## Step 3: Start the Database Container

On the new server, start only the database:

```bash
cd /opt/liquidfeedback-docker
docker-compose up -d db
```

Wait for it to be healthy:

```bash
docker-compose exec db pg_isready -U www-data -d liquid_feedback
# Should print: accepting connections
```

---

## Step 4: Load the Backup

```bash
docker-compose exec -T db psql -U www-data -d liquid_feedback \
    < /root/liquid_feedback_backup_20260313.sql
```

Verify the old version is loaded:

```bash
docker exec lf_db psql -U www-data -d liquid_feedback \
    -c "SELECT string FROM liquid_feedback_version;"
# Expected: 3.2.2
```

---

## Step 5: Run the Migration

### Option A: Interactive (Recommended)

Start the app container temporarily and run the migration script:

```bash
docker-compose run --rm app bash
# Inside the container:
/opt/migrate_db.sh
```

The script will:
1. Detect the current version
2. Show which migration steps will be applied
3. Ask for confirmation
4. Apply each step sequentially
5. Report the final version

### Option B: Automated (via deploy.sh)

The included `deploy.sh` script handles the full migration automatically. It's designed for a specific deployment scenario but can be adapted:

```bash
# From your local machine (with SSH access configured)
bash deploy.sh
```

### Option C: Manual SQL

If you prefer to run each migration manually:

```bash
docker exec -it lf_app bash

export PGPASSWORD=$(cat /run/secrets/db_password)
PSQL="psql -h db -p 5432 -U www-data -d liquid_feedback -v ON_ERROR_STOP=1"

# Check current version
$PSQL -tAc "SELECT string FROM liquid_feedback_version;"

# Apply migrations in order
$PSQL -f /opt/liquid_feedback_core/update/core-update.v3.2.2-v4.0.0.sql
$PSQL -f /opt/liquid_feedback_core/update/core-update.v4.0.0-v4.1.0.sql
$PSQL -f /opt/liquid_feedback_core/update/core-update.v4.1.0-v4.2.1.sql
$PSQL -f /opt/liquid_feedback_core/update/core-update.v4.2.1-v4.2.2.sql

# Verify
$PSQL -tAc "SELECT string FROM liquid_feedback_version;"
# Expected: 4.2.2
```

---

## Step 6: Post-Migration Adjustments

### Fix Member TTL

The v3.x default `member_ttl` was often set to 2 months, which causes all members to be deactivated. Increase it:

```bash
docker exec lf_db psql -U www-data -d liquid_feedback \
    -c "UPDATE system_setting SET member_ttl = '1 year';"
```

### Reactivate Members

Members who were deactivated due to the short TTL can be reactivated:

```bash
docker exec lf_db psql -U www-data -d liquid_feedback \
    -c "UPDATE member SET active = true, last_activity = now()
        WHERE activated IS NOT NULL AND locked = false;"
```

### Verify Member Accounts

Check that members are active and have email addresses:

```bash
docker exec lf_db psql -U www-data -d liquid_feedback \
    -c "SELECT id, name, login, notify_email, active, admin
        FROM member WHERE activated IS NOT NULL ORDER BY id;"
```

---

## Step 7: Start the Full Stack

```bash
docker-compose up -d
```

Verify:

```bash
docker-compose ps
# All three containers should be Up

docker logs lf_app 2>&1 | tail -15
# Should show "Pool #1 created" with no errors
```

---

## Step 8: Test

1. Open `https://YOUR-SERVER-IP/` in your browser
2. Log in with an existing member account
3. Verify you can see historical data (initiatives, votes, etc.)
4. Test password reset (see [Email Setup](email-setup.md))

---

## Rollback

If something goes wrong, you have multiple safety nets:

### Restore from SQL backup

```bash
# Drop and recreate the database
docker exec lf_db psql -U www-data -d postgres \
    -c "DROP DATABASE liquid_feedback;"
docker exec lf_db psql -U www-data -d postgres \
    -c "CREATE DATABASE liquid_feedback OWNER \"www-data\";"

# Reload the backup
docker-compose exec -T db psql -U www-data -d liquid_feedback \
    < /root/liquid_feedback_backup_20260313.sql
```

### Revert to old container (if migrating from Docker)

If you captured a container snapshot in [Step 1](#step-1-back-up-the-existing-database):

```bash
# Stop the new stack first to free ports
cd /opt/liquidfeedback-docker && docker-compose down

# Launch the old system from the snapshot image
docker run -d --name lf_old_recovery \
    -p 8081:8080 \
    <old_container_name>_snapshot

# Access at http://YOUR-SERVER-IP:8081/
```

Because the snapshot contains the full filesystem — PostgreSQL data, LF binaries, and config — this restores the exact pre-migration state with no additional steps.

---

## Configuration Differences: v3 → v4

| Setting | v3.x | v4.x (this setup) |
|---------|------|-----|
| Web framework | WebMCP native | WebMCP 2.2.1 via Moonbridge |
| App server | Built-in Lua server | Moonbridge 1.1.3 |
| PostgreSQL | 9.x / 10.x | 15 |
| pgLatLon | Not required | Required (v0.16) |
| Email | Direct sendmail | msmtp relay (recommended) |
| Containerization | Single container (all-in-one) | 3 containers (db, app, nginx) |
| Config file | `myconfig.lua` | `myconfig.lua` (same format, new options) |

### Config Migration Checklist

When adapting an old `myconfig.lua` for v4:

- [ ] `config.instance_name` — same format
- [ ] `config.absolute_base_url` — must end with `/`
- [ ] `config.database` — now uses environment variables for host/port
- [ ] `config.port` — set to `8080` (nginx proxies 443 → 8080)
- [ ] `config.localhost` — set to `false` (behind nginx)
- [ ] `config.fork` — new settings for Moonbridge worker management
- [ ] `config.http_options` — new section for HTTP timeouts
- [ ] `config.mail_*` — add `mail_subject_prefix` (required for password reset)
- [ ] Remove any v3-specific settings that no longer exist

---

## Troubleshooting

### "DB version does not match Core version"

This warning appears if the migration hasn't been run. Use `migrate_db.sh`:

```bash
docker exec -it lf_app /opt/migrate_db.sh
```

### Migration script fails

- Check the error message — it often points to a specific constraint or data issue
- Ensure migrations are applied **in order**
- Some v3 databases may have custom data that conflicts with v4 constraints — you may need to clean the data first

### Members can't log in after migration

1. Check `member_ttl` (may be too short → all members expired)
2. Check `active` flag: `SELECT id, login, active FROM member;`
3. Reactivate as shown in Step 6

### Password reset doesn't work

See [Email Setup](email-setup.md) — the `config.mail_subject_prefix` setting must be set (it was not required in v3 but v4 concatenates it, causing a nil error if missing).
