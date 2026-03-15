#!/bin/bash
# generate-certs.sh — Generate a self-signed TLS certificate for nginx
#
# Usage:
#   bash nginx/generate-certs.sh                   # CN=localhost (default)
#   bash nginx/generate-certs.sh lf.example.com    # CN=lf.example.com
#   bash nginx/generate-certs.sh 203.0.113.50      # CN=203.0.113.50 with IP SAN
#
# This is the "Day 0" certificate — gets you up and running immediately.
# Once DNS is pointing at the server, run nginx/enable-letsencrypt.sh to
# switch to a free, auto-renewing Let's Encrypt certificate.

set -e

CERT_DIR="$(cd "$(dirname "$0")" && pwd)/certs"
LIVE_DIR="$CERT_DIR/live"
mkdir -p "$LIVE_DIR"

if [ -f "$LIVE_DIR/fullchain.pem" ] && [ -f "$LIVE_DIR/privkey.pem" ]; then
    echo "Certificates already exist in $LIVE_DIR — skipping generation."
    echo "Delete them and re-run if you want to regenerate."
    exit 0
fi

CN="${1:-localhost}"

# Detect if the argument looks like an IP address
SAN_EXT=""
if [[ "$CN" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    SAN_EXT="-addext subjectAltName=IP:$CN"
elif [ "$CN" != "localhost" ]; then
    SAN_EXT="-addext subjectAltName=DNS:$CN"
fi

echo "Generating self-signed TLS certificate (CN=$CN)..."
openssl req -x509 -nodes -days 397 \
    -newkey rsa:2048 \
    -keyout "$LIVE_DIR/privkey.pem" \
    -out "$LIVE_DIR/fullchain.pem" \
    -subj "/CN=$CN" \
    $SAN_EXT

chmod 600 "$LIVE_DIR/privkey.pem"
chmod 644 "$LIVE_DIR/fullchain.pem"

echo ""
echo "Self-signed certificate created:"
echo "  Cert: $LIVE_DIR/fullchain.pem"
echo "  Key:  $LIVE_DIR/privkey.pem"
echo "  CN:   $CN"
echo "  Valid for 397 days (~13 months)"
echo ""
echo "To upgrade to a trusted Let's Encrypt certificate later, run:"
echo "  bash nginx/enable-letsencrypt.sh $CN"
