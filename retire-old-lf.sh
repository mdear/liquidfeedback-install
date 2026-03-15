#!/bin/bash
# retire-old-lf.sh — Retire old LiquidFeedback installations on the host
#
# Usage:  ./retire-old-lf.sh <old-container-name>
#
# This script:
# 1. Stops the old Docker container
# 2. Stops and disables the host-level PostgreSQL 10
# 3. Stops and disables Apache (only serving default page, not needed)
# 4. Archives old native LF files to /root/old_lf_archive/
# 5. Leaves old Docker image and container in place (stopped) for rollback
#
# Run ON the server as root.

set -e

OLD_CONTAINER="${1:-}"
if [ -z "$OLD_CONTAINER" ]; then
    echo "Usage: $0 <old-container-name>"
    exit 1
fi

echo "============================================"
echo " Retiring Old LiquidFeedback Installations"
echo "============================================"
echo ""

# ── 1. Stop old Docker container ──
echo "[1/5] Stopping old Docker container ($OLD_CONTAINER)..."
if docker ps -q -f name="$OLD_CONTAINER" | grep -q .; then
    docker stop "$OLD_CONTAINER"
    echo "  Container stopped. (NOT removed — available for rollback)"
else
    echo "  Container already stopped."
fi

# ── 2. Stop host PostgreSQL ──
echo ""
echo "[2/5] Stopping and disabling host PostgreSQL 10..."
if systemctl is-active --quiet postgresql; then
    systemctl stop postgresql
    systemctl disable postgresql
    echo "  PostgreSQL stopped and disabled."
else
    echo "  PostgreSQL already stopped."
fi

# ── 3. Stop Apache ──
echo ""
echo "[3/5] Stopping and disabling Apache (default config only, not needed)..."
if systemctl is-active --quiet apache2; then
    systemctl stop apache2
    systemctl disable apache2
    echo "  Apache stopped and disabled."
else
    echo "  Apache already stopped."
fi

# ── 4. Archive native LF files ──
echo ""
echo "[4/5] Archiving old native LF installation files..."
ARCHIVE_DIR="/root/old_lf_archive"
mkdir -p "$ARCHIVE_DIR"

for dir in /opt/liquid_feedback_core /opt/liquid_feedback_frontend /opt/moonbridge /opt/webmcp; do
    if [ -d "$dir" ]; then
        BASENAME=$(basename "$dir")
        echo "  Archiving $dir → $ARCHIVE_DIR/$BASENAME.tar.gz"
        tar czf "$ARCHIVE_DIR/$BASENAME.tar.gz" -C /opt "$BASENAME"
        rm -rf "$dir"
    fi
done

# Archive old docker build context
if [ -d "/root/install/liquid-feedback-docker-master" ]; then
    echo "  Archiving old Docker build context..."
    tar czf "$ARCHIVE_DIR/old_docker_build.tar.gz" -C /root/install liquid-feedback-docker-master
    rm -rf /root/install/liquid-feedback-docker-master
fi

# Archive /home/downloads LF files
if [ -d "/home/downloads" ]; then
    echo "  Archiving /home/downloads..."
    tar czf "$ARCHIVE_DIR/home_downloads.tar.gz" -C /home downloads
    rm -rf /home/downloads
fi

# ── 5. Summary ──
echo ""
echo "[5/5] Verifying cleanup..."
echo ""
echo "Stopped services:"
for svc in postgresql apache2; do
    STATUS=$(systemctl is-active "$svc" 2>/dev/null || echo "inactive")
    echo "  $svc: $STATUS"
done

echo ""
echo "Old Docker container (available for rollback):"
docker ps -a -f name="$OLD_CONTAINER" --format "  {{.Names}}: {{.Status}}"

echo ""
echo "Archives saved to: $ARCHIVE_DIR"
ls -lh "$ARCHIVE_DIR/"

echo ""
echo "Backups available:"
ls -lh /root/liquid_feedback_*backup*.sql 2>/dev/null || echo "  (none found)"

echo ""
echo "============================================"
echo " Old installations retired successfully."
echo " To rollback: docker start $OLD_CONTAINER"
echo " and: systemctl start postgresql apache2"
echo "============================================"
