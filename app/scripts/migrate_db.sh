#!/bin/bash
# migrate_db.sh — Migrate LiquidFeedback database from v3.2.2 to v4.2.2
# Run inside the app container: docker exec -it lf_app /opt/migrate_db.sh
#
# Migration path: 3.2.2 → 4.0.0 → 4.1.0 → 4.2.1 → 4.2.2

set -e

DB_PASSWORD=$(cat /run/secrets/db_password 2>/dev/null || echo "$PGPASSWORD")
export PGPASSWORD="$DB_PASSWORD"

PSQL="psql -h ${DB_HOST:-db} -p ${DB_PORT:-5432} -U ${DB_USER:-www-data} -d ${DB_NAME:-liquid_feedback} -v ON_ERROR_STOP=1"

CURRENT_VERSION=$($PSQL -tAc "SELECT string FROM liquid_feedback_version;" 2>/dev/null)
echo "Current database version: $CURRENT_VERSION"
echo "Target version: 4.2.2"
echo ""

UPDATE_DIR="/opt/liquid_feedback_core/update"

# Define the ordered upgrade steps from 3.2.2
declare -a STEPS=(
    "core-update.v3.2.2-v4.0.0.sql"
    "core-update.v4.0.0-v4.1.0.sql"
    "core-update.v4.1.0-v4.2.1.sql"
    "core-update.v4.2.1-v4.2.2.sql"
)

# Determine starting step based on current version
START=0
case "$CURRENT_VERSION" in
    "3.2.2") START=0 ;;
    "4.0.0") START=1 ;;
    "4.1.0") START=2 ;;
    "4.2.1") START=3 ;;
    "4.2.2")
        echo "Database is already at version 4.2.2. Nothing to do."
        exit 0
        ;;
    *)
        echo "ERROR: Unknown database version '$CURRENT_VERSION'."
        echo "Manual intervention required. Supported starting versions: 3.2.2, 4.0.0, 4.1.0, 4.2.1"
        exit 1
        ;;
esac

echo "Will apply $(( ${#STEPS[@]} - START )) migration step(s):"
for i in $(seq $START $(( ${#STEPS[@]} - 1 ))); do
    echo "  - ${STEPS[$i]}"
done
echo ""
read -p "Proceed with migration? (yes/no): " CONFIRM
if [ "$CONFIRM" != "yes" ]; then
    echo "Aborted."
    exit 1
fi

for i in $(seq $START $(( ${#STEPS[@]} - 1 ))); do
    SCRIPT="${UPDATE_DIR}/${STEPS[$i]}"
    echo ""
    echo "=========================================="
    echo "Applying: ${STEPS[$i]}"
    echo "=========================================="
    if [ ! -f "$SCRIPT" ]; then
        echo "ERROR: Migration script not found: $SCRIPT"
        exit 1
    fi
    $PSQL -f "$SCRIPT"
    NEW_VERSION=$($PSQL -tAc "SELECT string FROM liquid_feedback_version;")
    echo "Database now at version: $NEW_VERSION"
done

echo ""
echo "=========================================="
echo "Migration complete! Final version: $($PSQL -tAc "SELECT string FROM liquid_feedback_version;")"
echo "=========================================="
