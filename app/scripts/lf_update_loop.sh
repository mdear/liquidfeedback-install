#!/bin/bash
# lf_update_loop.sh — Runs lf_update, lf_update_issue_order, and
# lf_update_suggestion_order in a supervised loop as www-data.
#
# Unlike the old lf_updated script, this loop:
# - Uses PGPASSWORD + host/port to connect to the separate DB container
# - Logs errors and continues rather than dying silently
# - Has no PID file race conditions

set -u
set -o pipefail

# Single-quote the password in the connection string to handle special chars
# Escape any literal single quotes in the password by replacing ' with \'
SAFE_PW=$(echo "$PGPASSWORD" | sed "s/'/'\\\\'/g")
CONNSTR="host=$DB_HOST dbname=$DB_NAME user=$DB_USER password='$SAFE_PW' port=$DB_PORT"

echo "[lf_update] Starting update loop (connecting to $DB_HOST:$DB_PORT/$DB_NAME)"

while true; do
    /opt/liquid_feedback_core/lf_update "$CONNSTR" 2>&1 \
        | while read -r line; do echo "[lf_update] $line"; done \
        || echo "[lf_update] WARNING: lf_update exited with code $?"

    /opt/liquid_feedback_core/lf_update_issue_order "$CONNSTR" 2>&1 \
        | while read -r line; do echo "[lf_update_issue_order] $line"; done \
        || echo "[lf_update] WARNING: lf_update_issue_order exited with code $?"

    /opt/liquid_feedback_core/lf_update_suggestion_order "$CONNSTR" 2>&1 \
        | while read -r line; do echo "[lf_update_suggestion_order] $line"; done \
        || echo "[lf_update] WARNING: lf_update_suggestion_order exited with code $?"

    sleep 5
done
