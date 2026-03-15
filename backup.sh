#!/bin/bash
# backup.sh — Backup LiquidFeedback database
#
# Usage:
#   bash backup.sh                    # Backup to default directory
#   bash backup.sh /path/to/backups   # Backup to custom directory
#
# Backups are gzipped SQL dumps. The 30 most recent are kept; older ones
# are pruned automatically.
#
# Schedule daily backups via cron:
#   crontab -e
#   0 2 * * * /opt/liquidfeedback-docker/backup.sh >> /var/log/lf_backup.log 2>&1

set -e
set -o pipefail

BACKUP_DIR="${1:-/opt/backups/liquidfeedback}"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="$BACKUP_DIR/lf_backup_$TIMESTAMP.sql.gz"
KEEP=30

mkdir -p "$BACKUP_DIR"

echo "[$(date)] Starting LiquidFeedback database backup..."

docker exec lf_db pg_dump -U www-data -d liquid_feedback \
    | gzip > "$BACKUP_FILE"

# Verify the backup isn't empty (catches silent pg_dump failures)
if [ ! -s "$BACKUP_FILE" ]; then
    echo "[$(date)] ERROR: Backup file is empty — pg_dump may have failed."
    rm -f "$BACKUP_FILE"
    exit 1
fi

SIZE=$(du -h "$BACKUP_FILE" | cut -f1)
echo "[$(date)] Backup created: $BACKUP_FILE ($SIZE)"

# Prune old backups (keep most recent $KEEP)
PRUNED=$(ls -t "$BACKUP_DIR"/lf_backup_*.sql.gz 2>/dev/null | tail -n +$((KEEP + 1)) | wc -l)
if [ "$PRUNED" -gt 0 ]; then
    ls -t "$BACKUP_DIR"/lf_backup_*.sql.gz | tail -n +$((KEEP + 1)) | xargs rm -f
    echo "[$(date)] Pruned $PRUNED old backup(s) (keeping $KEEP most recent)"
fi
