#!/bin/bash
# deploy.sh — Deploy LiquidFeedback 4 to a remote server
#
# This script:
# 1. Copies the docker-compose project to the server
# 2. Generates self-signed TLS certs
# 3. Installs docker-compose if missing
# 4. Optionally loads an old v3.2.x database backup
# 5. Optionally runs the DB migration (3.2.x → 4.2.2)
# 6. Starts the full stack
#
# Prerequisites:
# - Copy .env.example to .env and fill in your values
# - Copy secrets/*.example to secrets/*.txt with real passwords
# - SSH access to the server configured in ~/.ssh/config

set -e

# ── Load configuration from .env ──
if [ ! -f .env ]; then
    echo "ERROR: .env file not found."
    echo "       Copy .env.example to .env and fill in your values first."
    exit 1
fi
set -a; source .env; set +a

SERVER="${DEPLOY_SERVER:?Set DEPLOY_SERVER in .env}"
REMOTE_DIR="${DEPLOY_REMOTE_DIR:-/opt/liquidfeedback-docker}"
OLD_CONTAINER="${DEPLOY_OLD_CONTAINER:-}"
OLD_BACKUP="${DEPLOY_OLD_BACKUP:-}"

echo "============================================"
echo " LiquidFeedback 4 Deployment"
echo "============================================"
echo ""

# Validate password file
LOCAL_PW=$(cat secrets/db_password.txt | tr -d '\n')
if [ "$LOCAL_PW" = "changeme_use_a_real_password" ]; then
    echo "ERROR: Please edit secrets/db_password.txt with a real password first."
    exit 1
fi

echo "[1/9] Copying project files to server..."
ssh "$SERVER" "mkdir -p $REMOTE_DIR"
# Use tar+ssh instead of rsync (rsync not always available on Windows Git Bash)
tar cf - --exclude='.git' --exclude='deploy.sh' --exclude='retire-old-lf.sh' . \
    | ssh "$SERVER" "tar xf - -C $REMOTE_DIR"
ssh "$SERVER" "chmod +x $REMOTE_DIR/app/scripts/*.sh $REMOTE_DIR/nginx/generate-certs.sh $REMOTE_DIR/nginx/enable-letsencrypt.sh $REMOTE_DIR/backup.sh"

echo ""
echo "[2/9] Locking down secrets on server..."
ssh "$SERVER" "
    chmod 700 $REMOTE_DIR/secrets/
    chmod 600 $REMOTE_DIR/secrets/db_password.txt
    chmod 600 $REMOTE_DIR/secrets/email_password.txt
    chown root:root $REMOTE_DIR/secrets/
    chown root:root $REMOTE_DIR/secrets/db_password.txt
    chown root:root $REMOTE_DIR/secrets/email_password.txt
    echo '  secrets/ → 700 (owner access only)'
    echo '  secrets/db_password.txt → 600 (root read/write only)'
    echo '  secrets/email_password.txt → 600 (root read/write only)'
"

echo ""
echo "[3/9] Generating self-signed TLS certificate on server..."
ssh "$SERVER" "cd $REMOTE_DIR && bash nginx/generate-certs.sh"

echo ""
echo "[4/9] Installing docker-compose if needed..."
ssh "$SERVER" "
    if ! command -v docker-compose &>/dev/null; then
        echo 'Installing docker-compose v2.24.7...'
        curl -SL https://github.com/docker/compose/releases/download/v2.24.7/docker-compose-linux-x86_64 \
            -o /usr/local/bin/docker-compose
        chmod +x /usr/local/bin/docker-compose
    fi
    docker-compose version
"

echo ""
echo "[5/9] Stopping old services (preserving for rollback)..."
if [ -n "$OLD_CONTAINER" ]; then
    ssh "$SERVER" "
        # Snapshot old container to a reusable image (captures all data including PG)
        # This allows re-launching on any port without conflicting with the new stack
        if docker ps -a -q -f name=$OLD_CONTAINER | grep -q .; then
            echo '  Snapshotting old container to image ${OLD_CONTAINER}_snapshot...'
            docker commit $OLD_CONTAINER ${OLD_CONTAINER}_snapshot
            echo '  ✓ Image ${OLD_CONTAINER}_snapshot created'
        fi

        # Stop old LF container (do NOT remove — disaster recovery escape hatch)
        if docker ps -q -f name=$OLD_CONTAINER | grep -q .; then
            echo '  Stopping old container $OLD_CONTAINER...'
            docker stop $OLD_CONTAINER
            echo '  ✓ Container stopped (preserved for rollback)'
        else
            echo '  Old container $OLD_CONTAINER already stopped.'
        fi
    "
else
    echo "  No OLD_CONTAINER configured — skipping."
fi

ssh "$SERVER" '
    # Stop host Apache (port 80, only serving default page)
    if systemctl is-active --quiet apache2 2>/dev/null; then
        systemctl stop apache2
        systemctl disable apache2
        echo "  ✓ Apache stopped and disabled."
    fi

    # Stop host PostgreSQL (only used by unused native LF skeleton)
    if systemctl is-active --quiet postgresql 2>/dev/null; then
        systemctl stop postgresql
        systemctl disable postgresql
        echo "  ✓ Host PostgreSQL stopped and disabled."
    fi
'

echo ""
echo "[6/9] Building LiquidFeedback 4 app image..."
ssh "$SERVER" "cd $REMOTE_DIR && docker-compose build app"

echo ""
echo "[7/9] Starting database container..."
ssh "$SERVER" "cd $REMOTE_DIR && docker-compose up -d db"
echo "Waiting for database to be ready..."
ssh "$SERVER" "
    cd $REMOTE_DIR
    for i in \$(seq 1 30); do
        if docker-compose exec -T db pg_isready -U www-data -d liquid_feedback >/dev/null 2>&1; then
            echo 'Database ready.'
            exit 0
        fi
        sleep 2
    done
    echo 'ERROR: Database did not become ready within 60 seconds.'
    exit 1
"

if [ -n "$OLD_BACKUP" ]; then
    echo "Loading old database backup from $OLD_BACKUP..."
    ssh "$SERVER" "
        cd $REMOTE_DIR
        # The backup was created with owner www-data, which matches our setup
        # psql via docker exec uses local trust auth — no password needed
        docker-compose exec -T db psql -U www-data -d liquid_feedback \
            < $OLD_BACKUP
    "
    echo "Backup loaded."
else
    echo "  No OLD_BACKUP configured — starting with fresh database."
fi

echo ""
if [ -n "$OLD_BACKUP" ]; then
    echo "[8/9] Running database migration (3.2.x → 4.2.2)..."
    echo "Starting app container temporarily for migration..."
    ssh "$SERVER" "
    cd $REMOTE_DIR
    docker-compose run --rm -T app bash -c '
        export PGPASSWORD=\$(cat /run/secrets/db_password)
        PSQL=\"psql -h db -p 5432 -U www-data -d liquid_feedback -v ON_ERROR_STOP=1\"

        echo \"Current DB version:\"
        \$PSQL -tAc \"SELECT string FROM liquid_feedback_version;\"

        echo \"\"
        echo \"Applying migration: 3.2.2 → 4.0.0\"
        \$PSQL -f /opt/liquid_feedback_core/update/core-update.v3.2.2-v4.0.0.sql
        echo \"Now at: \$(\$PSQL -tAc \"SELECT string FROM liquid_feedback_version;\")\"

        echo \"\"
        echo \"Applying migration: 4.0.0 → 4.1.0\"
        \$PSQL -f /opt/liquid_feedback_core/update/core-update.v4.0.0-v4.1.0.sql
        echo \"Now at: \$(\$PSQL -tAc \"SELECT string FROM liquid_feedback_version;\")\"

        echo \"\"
        echo \"Applying migration: 4.1.0 → 4.2.1\"
        \$PSQL -f /opt/liquid_feedback_core/update/core-update.v4.1.0-v4.2.1.sql
        echo \"Now at: \$(\$PSQL -tAc \"SELECT string FROM liquid_feedback_version;\")\"

        echo \"\"
        echo \"Applying migration: 4.2.1 → 4.2.2\"
        \$PSQL -f /opt/liquid_feedback_core/update/core-update.v4.2.1-v4.2.2.sql
        echo \"Now at: \$(\$PSQL -tAc \"SELECT string FROM liquid_feedback_version;\")\"

        echo \"\"
        echo \"Updating member_ttl to 1 year (was 2 months)...\"
        \$PSQL -c \"UPDATE system_setting SET member_ttl = \$\$1 year\$\$;\"

        echo \"\"
        echo \"Reactivating members so they can log in again...\"
        \$PSQL -c \"UPDATE member SET active = true, last_activity = now() WHERE activated IS NOT NULL AND locked = false;\"

        echo \"\"
        echo \"Migration complete!\"
    '
"
else
    echo "[8/9] No old backup — skipping migration."
fi

echo ""
echo "[9/9] Starting full stack..."
ssh "$SERVER" "cd $REMOTE_DIR && docker-compose up -d"

echo ""
echo "============================================"
echo " Deployment complete!"
echo ""
echo " HTTPS: https://$(ssh $SERVER 'curl -s https://ifconfig.me')/"
echo " HTTP (redirects): http://$(ssh $SERVER 'curl -s https://ifconfig.me')/"
echo ""
echo " The self-signed cert will show a browser"
echo " warning — this is expected."
echo ""
echo " To upgrade to Let's Encrypt later:"
echo "   ssh $SERVER 'cd $REMOTE_DIR && bash nginx/enable-letsencrypt.sh yourdomain.com'"
echo "============================================"
echo ""
if [ -n "$OLD_CONTAINER" ]; then
    echo "── Disaster Recovery ──"
    echo "To bring back the old LF alongside the new stack:"
    echo ""
    echo "  ssh $SERVER 'docker run -d --name lf_old_recovery -p 8081:8080 ${OLD_CONTAINER}_snapshot'"
    echo "  Browse: http://YOUR-SERVER-IP:8081/"
    echo "  Remove: ssh $SERVER 'docker rm -f lf_old_recovery'"
    if [ -n "$OLD_BACKUP" ]; then
        echo ""
        echo "Backup also at: $OLD_BACKUP"
    fi
    echo "============================================"
fi
