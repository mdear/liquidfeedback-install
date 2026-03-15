#!/bin/bash
# enable-letsencrypt.sh — Switch from self-signed to Let's Encrypt certificates
#
# Usage (run ON the server as root):
#   bash nginx/enable-letsencrypt.sh lf.example.com
#   bash nginx/enable-letsencrypt.sh lf.example.com admin@example.com
#
# Prerequisites:
#   - DNS A record for the domain pointing to THIS server's IP
#   - Ports 80 and 443 open in firewall
#   - The Docker stack already running (nginx serves the ACME challenge)
#
# What this script does:
#   1. Installs certbot if not present
#   2. Creates the ACME webroot directory
#   3. Obtains a Let's Encrypt certificate via webroot validation
#   4. Replaces the self-signed cert symlinks with Let's Encrypt ones
#   5. Reloads nginx (zero downtime)
#   6. Installs a cron job for automatic renewal
#
# The transition is seamless — nginx never goes down.

set -e

DOMAIN="${1:?Usage: $0 <domain> [email]}"
EMAIL="${2:-}"
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CERT_DIR="$PROJECT_DIR/nginx/certs"
LIVE_DIR="$CERT_DIR/live"

echo "============================================"
echo " Let's Encrypt Setup for $DOMAIN"
echo "============================================"
echo ""

# ── 1. Verify DNS resolves to this server ──
echo "[1/6] Verifying DNS for $DOMAIN..."
RESOLVED_IP=$(dig +short "$DOMAIN" A 2>/dev/null | head -1)
MY_IP=$(curl -s https://ifconfig.me 2>/dev/null || curl -s https://api.ipify.org 2>/dev/null || echo "unknown")

if [ -z "$RESOLVED_IP" ]; then
    echo "ERROR: $DOMAIN does not resolve to any IP address."
    echo "       Set up an A record pointing to $MY_IP first."
    exit 1
fi

if [ "$RESOLVED_IP" != "$MY_IP" ]; then
    echo "WARNING: $DOMAIN resolves to $RESOLVED_IP but this server is $MY_IP."
    echo "         Let's Encrypt validation will fail unless they match."
    read -p "Continue anyway? (yes/no): " CONFIRM
    if [ "$CONFIRM" != "yes" ]; then
        echo "Aborted."
        exit 1
    fi
else
    echo "  ✓ $DOMAIN → $RESOLVED_IP (matches this server)"
fi

# ── 2. Install certbot ──
echo ""
echo "[2/6] Installing certbot..."
if command -v certbot &>/dev/null; then
    echo "  ✓ certbot already installed ($(certbot --version 2>&1))"
else
    if command -v apt-get &>/dev/null; then
        apt-get update -qq && apt-get install -y -qq certbot
    elif command -v dnf &>/dev/null; then
        dnf install -y certbot
    elif command -v yum &>/dev/null; then
        yum install -y certbot
    else
        echo "ERROR: Cannot detect package manager. Install certbot manually."
        exit 1
    fi
    echo "  ✓ certbot installed"
fi

# ── 3. Create ACME webroot ──
echo ""
echo "[3/6] Setting up ACME webroot..."

WEBROOT="$PROJECT_DIR/nginx/certbot-webroot"
mkdir -p "$WEBROOT/.well-known/acme-challenge"

echo "  ✓ Webroot: $WEBROOT"

# ── 4. Obtain certificate ──
echo ""
echo "[4/6] Requesting Let's Encrypt certificate..."

CERTBOT_ARGS=(
    certonly
    --webroot
    --webroot-path "$WEBROOT"
    -d "$DOMAIN"
    --non-interactive
    --agree-tos
)

if [ -n "$EMAIL" ]; then
    CERTBOT_ARGS+=(--email "$EMAIL")
else
    CERTBOT_ARGS+=(--register-unsafely-without-email)
    echo "  (No email provided — registering without email. Add one for expiry notices.)"
fi

certbot "${CERTBOT_ARGS[@]}"

LE_LIVE="/etc/letsencrypt/live/$DOMAIN"
if [ ! -f "$LE_LIVE/fullchain.pem" ]; then
    echo "ERROR: Certificate files not found at $LE_LIVE"
    echo "       Check certbot output above for errors."
    exit 1
fi
echo "  ✓ Certificate obtained"

# ── 5. Copy certificates into nginx certs dir ──
echo ""
echo "[5/6] Installing Let's Encrypt certs for nginx..."

# Back up the old self-signed certs
if [ -f "$LIVE_DIR/fullchain.pem" ]; then
    echo "  Backing up self-signed certs to $CERT_DIR/selfsigned-backup/"
    mkdir -p "$CERT_DIR/selfsigned-backup"
    cp "$LIVE_DIR/fullchain.pem" "$CERT_DIR/selfsigned-backup/fullchain.pem"
    cp "$LIVE_DIR/privkey.pem" "$CERT_DIR/selfsigned-backup/privkey.pem"
fi

# Copy Let's Encrypt certs (not symlinks — container can't follow host symlinks)
cp "$LE_LIVE/fullchain.pem" "$LIVE_DIR/fullchain.pem"
cp "$LE_LIVE/privkey.pem"   "$LIVE_DIR/privkey.pem"
chmod 644 "$LIVE_DIR/fullchain.pem"
chmod 600 "$LIVE_DIR/privkey.pem"
echo "  ✓ Certs installed:"
echo "    $LIVE_DIR/fullchain.pem"
echo "    $LIVE_DIR/privkey.pem"

# Reload nginx (zero downtime)
docker exec lf_nginx nginx -s reload
echo "  ✓ nginx reloaded"

# ── 6. Set up auto-renewal ──
echo ""
echo "[6/6] Configuring automatic renewal..."

RENEW_SCRIPT="$PROJECT_DIR/nginx/renew-certs.sh"
cat > "$RENEW_SCRIPT" <<RENEWAL_EOF
#!/bin/bash
# renew-certs.sh — Auto-renewal for Let's Encrypt
# Called by cron. Renews cert, copies into nginx dir, reloads nginx.
LIVE_DIR="$LIVE_DIR"
LE_LIVE="$LE_LIVE"

certbot renew --quiet --deploy-hook "
    cp \$LE_LIVE/fullchain.pem \$LIVE_DIR/fullchain.pem
    cp \$LE_LIVE/privkey.pem   \$LIVE_DIR/privkey.pem
    chmod 644 \$LIVE_DIR/fullchain.pem
    chmod 600 \$LIVE_DIR/privkey.pem
    docker exec lf_nginx nginx -s reload
    echo \"\$(date): Certificate renewed and nginx reloaded\"
"
RENEWAL_EOF
chmod +x "$RENEW_SCRIPT"

# Add cron job (idempotent — removes old entry first)
CRON_CMD="0 3 * * * $RENEW_SCRIPT >> /var/log/lf_certbot_renew.log 2>&1"
( crontab -l 2>/dev/null | grep -v "renew-certs.sh" ; echo "$CRON_CMD" ) | crontab -
echo "  ✓ Cron job installed (runs daily at 3:00 AM)"

echo ""
echo "============================================"
echo " Let's Encrypt setup complete!"
echo ""
echo " Domain:   $DOMAIN"
echo " Cert:     $LE_LIVE/fullchain.pem"
echo " Renewal:  automatic (cron → certbot renew → copy → nginx reload)"
echo ""
echo " Verify:   curl -vI https://$DOMAIN 2>&1 | grep 'issuer'"
echo "           # Should show: issuer: ... Let's Encrypt ..."
echo ""
echo " Rollback to self-signed certs:"
echo "   cp $CERT_DIR/selfsigned-backup/* $LIVE_DIR/"
echo "   docker exec lf_nginx nginx -s reload"
echo "============================================"
