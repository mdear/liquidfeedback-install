# Operations Guide

Day-to-day operation, monitoring, backup/restore, and troubleshooting for your LiquidFeedback Docker deployment.

## Container Management

### Service Status

```bash
cd /opt/liquidfeedback-docker
docker-compose ps
```

Expected output:

```
  Name       Command                  State     Ports
───────────────────────────────────────────────────────────────
lf_app     /opt/entrypoint.sh       Up        8080/tcp
lf_db      docker-entrypoint.s...   Up (healthy) 5432/tcp
lf_nginx   /docker-entrypoint...    Up        0.0.0.0:443->443/tcp,
                                                0.0.0.0:80->80/tcp
```

### Starting / Stopping

```bash
# Start all services
docker-compose up -d

# Stop all services (preserves data)
docker-compose down

# Restart a single service
docker-compose restart app

# Full rebuild (after Dockerfile or config changes)
docker-compose build --no-cache
docker-compose up -d
```

### Auto-Restart

All containers are configured with `restart: unless-stopped`. Docker itself should be enabled at boot:

```bash
systemctl is-enabled docker
# Should show: enabled

# If not:
systemctl enable docker
```

---

## Logs

### View Logs

```bash
# All containers
docker-compose logs --tail=100

# Single container, follow mode
docker-compose logs -f app

# Just the app (Moonbridge + lf_update)
docker logs lf_app --tail=50

# Just the database
docker logs lf_db --tail=50

# Just nginx
docker logs lf_nginx --tail=50
```

### Key Log Messages

**Healthy startup (lf_app):**
```
=== LiquidFeedback 4 Entrypoint ===
Core: 4.2.2, Frontend: 4.0.0
Database is ready.
Database already initialized. Current DB version: 4.2.2
Configuring msmtp email relay via yourdomain.com:465...
Email relay configured. From: noreply@yourdomain.com
Starting lf_update daemon...
Starting LiquidFeedback Frontend via Moonbridge on port 8080...
```

**DB version mismatch warning (non-fatal):**
```
WARNING: DB version (4.2.1) does not match Core version (4.2.2).
Run the migration script manually if needed: /opt/migrate_db.sh
```

> This warning can appear after migration if the final update script doesn't bump the version view. If LiquidFeedback functions correctly, it's safe to ignore.

### Email Log

```bash
# Check msmtp delivery log
docker exec lf_app cat /var/log/msmtp.log

# Successful delivery looks like:
# smtpstatus=250 smtpmsg='250 OK id=...' exitcode=EX_OK

# Authentication failure looks like:
# smtpstatus=535 smtpmsg='535 Incorrect authentication data'
```

---

## Database

### Connecting to PostgreSQL

```bash
# Interactive psql session
docker exec -it lf_db psql -U www-data -d liquid_feedback

# Run a single query
docker exec lf_db psql -U www-data -d liquid_feedback \
    -c "SELECT string FROM liquid_feedback_version;"
```

### Useful Queries

```sql
-- Check database version
SELECT string FROM liquid_feedback_version;

-- List all active members
SELECT id, name, login, admin, notify_email, active, last_activity
FROM member WHERE active = true ORDER BY id;

-- Check member TTL setting
SELECT member_ttl FROM system_setting;

-- Count initiatives by state
SELECT state, COUNT(*) FROM issue GROUP BY state ORDER BY state;

-- Check pending password resets
SELECT m.login, m.name, m.password_reset_secret IS NOT NULL as has_reset
FROM member m WHERE m.password_reset_secret IS NOT NULL;

-- Reactivate a member whose account expired (member_ttl)
UPDATE member SET active = true, last_activity = now() WHERE login = 'username';
```

### Backup

#### Automated Backup Script

A ready-to-use backup script is included in the repo:

```bash
# Run manually
bash /opt/liquidfeedback-docker/backup.sh

# Or to a custom directory
bash /opt/liquidfeedback-docker/backup.sh /mnt/nfs/backups
```

The script creates timestamped gzipped SQL dumps and prunes backups older than the 30 most recent.

#### Schedule Daily Backups

```bash
crontab -e
# Add:
0 2 * * * /opt/liquidfeedback-docker/backup.sh >> /var/log/lf_backup.log 2>&1
```

#### Manual Backup

```bash
docker exec lf_db pg_dump -U www-data -d liquid_feedback > backup.sql
```

### Restore

```bash
# Stop the app (to prevent writes during restore)
docker-compose stop app

# Restore from backup
gunzip -c /opt/backups/liquidfeedback/lf_backup_YYYYMMDD_HHMMSS.sql.gz \
    | docker exec -i lf_db psql -U www-data -d liquid_feedback

# Restart
docker-compose up -d app
```

### Restore to a Fresh Database

If you need to drop and recreate:

```bash
docker-compose stop app

# Drop and recreate the database
docker exec lf_db psql -U www-data -d postgres \
    -c "DROP DATABASE liquid_feedback;"
docker exec lf_db psql -U www-data -d postgres \
    -c "CREATE DATABASE liquid_feedback OWNER \"www-data\";"

# Restore
gunzip -c backup.sql.gz | docker exec -i lf_db psql -U www-data -d liquid_feedback

docker-compose up -d app
```

---

## Disaster Recovery

### Rollback to Old Container Snapshot

The deployment script (`deploy.sh`) automatically captures the old LiquidFeedback v3 container as a Docker image via `docker commit` before starting the new stack. If you migrated manually, the [Migration Guide](migration-guide.md#step-1-back-up-the-existing-database) recommends doing this as a pre-migration step.

This snapshot contains the entire old system — OS, PostgreSQL data, LF binaries, config — so it can be relaunched instantly:

```bash
# Check if the snapshot image exists
docker images | grep snapshot

# Stop the new stack first to free ports
cd /opt/liquidfeedback-docker && docker-compose down

# Re-launch the old system on a different port
docker run -d --name lf_old_recovery \
    -p 8888:8080 <old_container_name>_snapshot

# Access at http://your-vps-ip:8888
```

### Rollback to Old Stopped Container

If the old container was stopped but not removed, you can restart it directly:

```bash
docker start <old_container_name>
# Old system comes back on its original port mapping
```

> **Warning:** Make sure the new stack is stopped first to avoid port conflicts.

### Full Rebuild from Scratch

If everything is broken:

```bash
cd /opt/liquidfeedback-docker

# Remove everything (PRESERVES pg_data volume)
docker-compose down

# Rebuild all images
docker-compose build --no-cache

# Start fresh (will detect existing DB and skip initialization)
docker-compose up -d
```

To also reset the database:

```bash
docker-compose down -v   # -v removes volumes including pg_data
docker-compose up -d     # Fresh DB, runs core.sql, creates admin invite code
```

---

## Secrets Management

### File Locations

| Secret | Local (dev) | Server |
|--------|-------------|--------|
| DB password | `secrets/db_password.txt` | `/opt/liquidfeedback-docker/secrets/db_password.txt` |
| Email password | `secrets/email_password.txt` | `/opt/liquidfeedback-docker/secrets/email_password.txt` |

### Server Permissions

```bash
# Verify on server
ls -la /opt/liquidfeedback-docker/secrets/
# drwx------  root root  secrets/
# -rw-------  root root  db_password.txt
# -rw-------  root root  email_password.txt
```

### Rotating Passwords

#### Database Password

```bash
# 1. Update the file
echo 'new_password_here' > secrets/db_password.txt

# 2. Update PostgreSQL
docker exec lf_db psql -U www-data -d postgres \
    -c "ALTER USER \"www-data\" PASSWORD 'new_password_here';"

# 3. Restart app (re-reads the bind-mounted secret file on startup)
docker-compose restart app
```

> **Note:** In Docker Compose (standalone), file-based secrets are bind-mounted from the host, so the updated file is visible immediately inside the container. The `restart` re-runs the entrypoint, which re-reads the password. If you ever migrate to Docker Swarm (where secrets are immutable copies), use `docker-compose up -d --force-recreate app` instead.

#### Email Password

```bash
# 1. Update the password in your email provider (cPanel → Email Accounts)
# 2. Update the file
echo 'new_email_password' > secrets/email_password.txt

# 3. Restart app (regenerates /etc/msmtprc from the updated secret at startup)
docker-compose restart app

# 4. Test
docker exec lf_app bash -c 'echo -e "Subject: Test\n\nTest" | /usr/bin/msmtp recipient@email.com'
```

> Same bind-mount note as above applies — `restart` works in Compose standalone; use `--force-recreate` in Swarm.

---

## Database Migration

If the entrypoint shows a version mismatch warning:

```bash
# Run the interactive migration script
docker exec -it lf_app /opt/migrate_db.sh
```

The script handles the full migration path:
- 3.2.2 → 4.0.0 → 4.1.0 → 4.2.1 → 4.2.2

**Always back up before migrating:**

```bash
docker exec lf_db pg_dump -U www-data -d liquid_feedback > pre_migration_backup.sql
```

---

## Deployment

### From Your Local Machine

```bash
# Full deploy (copies files, builds, restarts)
bash deploy.sh
```

### Quick Config Update (Rebuild Required)

If you only changed `myconfig.lua`:

```bash
scp app/config/myconfig.lua your-server:/opt/liquidfeedback-docker/app/config/
ssh your-server "cd /opt/liquidfeedback-docker && docker-compose build app && docker-compose up -d app"
```

> **Note:** `myconfig.lua` is baked into the app image at build time (`COPY` in the Dockerfile), so a rebuild is required for changes to take effect. A plain `restart` will keep using the old image.

### Quick nginx Config Update

```bash
scp nginx/nginx.conf your-server:/opt/liquidfeedback-docker/nginx/
ssh your-server "docker exec lf_nginx nginx -s reload"
```

> **Note:** `nginx.conf` is bind-mounted into the container, so a zero-downtime `reload` picks up changes instantly — no container restart needed.

---

## Common Issues

### "member_ttl" — Accounts Expiring

LiquidFeedback has a `member_ttl` setting that deactivates members who haven't logged in. Default is set to 1 year.

```sql
-- Check current setting
SELECT member_ttl FROM system_setting;

-- Change to 2 years
UPDATE system_setting SET member_ttl = '2 years';

-- Disable expiry entirely
UPDATE system_setting SET member_ttl = NULL;

-- Reactivate expired members (last_activity must be bumped or TTL will re-deactivate)
UPDATE member SET active = true, last_activity = now()
  WHERE active = false AND login IS NOT NULL;
```

### Password Reset Says "Unknown Login"

LiquidFeedback's password reset matches on the **login** field, not the display **name**.

```sql
-- Find a user's login
SELECT id, name, login FROM member WHERE name ILIKE '%display name%';
```

### lf_update Errors in Logs

```
[lf_update] WARNING: lf_update exited with code 1
```

Usually a transient connection error. The loop retries every 5 seconds. If persistent:

```bash
# Check if the DB is reachable
docker exec lf_app psql -h db -U www-data -d liquid_feedback -c "SELECT 1;"
```

### Container Won't Start — Port in Use

```bash
# Find what's using port 443
ss -tlnp | grep :443

# If old Apache or another process:
systemctl stop apache2 && systemctl disable apache2
```

### Disk Space

```bash
# Check disk usage
df -h /

# Docker disk usage
docker system df

# Clean up unused images/containers
docker system prune -f

# Nuclear option — remove all unused images
docker image prune -a -f
```

---

## Architecture Reference

```
┌────────────┐    port 443     ┌──────────┐    port 8080    ┌──────────┐
│  Browser   │ ──────────────▶ │  nginx   │ ──────────────▶ │   app    │
│            │    TLS          │ lf_nginx │    HTTP         │  lf_app  │
└────────────┘                 └──────────┘                 └─────┬────┘
                                                                  │
                                                            port 5432
                                                                  │
                                                            ┌─────▼────┐
                                                            │    db    │
                                                            │  lf_db   │
                                                            │ pg_data  │
                                                            └──────────┘
```

| Container | Image | Purpose |
|-----------|-------|---------|
| `lf_nginx` | `nginx:stable-bookworm` | TLS termination, reverse proxy |
| `lf_app` | Custom (Dockerfile) | Moonbridge + WebMCP + LF Frontend + lf_update |
| `lf_db` | Custom (PostgreSQL 15 + pgLatLon) | Database storage |
