# Installation Guide — LiquidFeedback 4 on Docker

This guide walks through deploying a fresh LiquidFeedback 4 instance from scratch using Docker Compose on a Linux VPS.

## Prerequisites

### Server Requirements

| Requirement | Minimum | Recommended |
|-------------|---------|-------------|
| RAM | 1 GB | 2 GB |
| Disk | 10 GB | 20 GB |
| OS | Debian 11+ / Ubuntu 20.04+ | Debian 12 (Bookworm) |
| Network | Public IPv4 address | Static IP |

### Software on the Server

- **Docker Engine** 20.10+
- **Docker Compose** v2.x (plugin or standalone)
- **OpenSSL** (for TLS certificate generation)

### On Your Local Machine

- **SSH access** to the server (key-based recommended)
- **Git** (to clone this repo)
- **Git Bash** or WSL (if on Windows)

---

## Step 1: Install Docker on the Server

SSH into your server and install Docker:

```bash
# Debian/Ubuntu
curl -fsSL https://get.docker.com | sh
systemctl enable docker
systemctl start docker

# Verify
docker --version
docker compose version
```

If `docker compose` (plugin) isn't available, install standalone docker-compose:

```bash
curl -SL https://github.com/docker/compose/releases/download/v2.24.7/docker-compose-linux-x86_64 \
    -o /usr/local/bin/docker-compose
chmod +x /usr/local/bin/docker-compose
docker-compose version
```

## Step 2: Clone the Repository

On your local machine:

```bash
git clone <repo-url> liquidfeedback-docker
cd liquidfeedback-docker
```

## Step 3: Create Instance Configuration

The repo ships with `.example` template files. Copy them and fill in your values:

```bash
# Environment settings (SMTP, deployment)
cp .env.example .env

# LiquidFeedback frontend configuration
cp app/config/myconfig.lua.example app/config/myconfig.lua

# Secrets
cp secrets/db_password.txt.example secrets/db_password.txt
cp secrets/email_password.txt.example secrets/email_password.txt

# Use a strong random DB password
openssl rand -base64 18 > secrets/db_password.txt

# Set your SMTP email account password
echo 'your-email-password-here' > secrets/email_password.txt

# Lock down permissions
chmod 600 secrets/*.txt
```

> **⚠️ Never commit secrets to Git.** The `.env`, `secrets/*.txt`, and `app/config/myconfig.lua` files are all in `.gitignore`.

## Step 4: Configure LiquidFeedback

Edit the `app/config/myconfig.lua` you created in Step 3:

```lua
-- Instance name (displayed in the UI)
config.instance_name = "Your Instance Name"

-- Service provider info (shown in footer, HTML allowed)
config.app_service_provider = "Your Organization<br/>City, Province<br/>Country"

-- Base URL — MUST match how users access the site
-- Use your domain if you have one, otherwise the IP address
config.absolute_base_url = "https://your-domain.com/"
-- or: config.absolute_base_url = "https://YOUR.SERVER.IP/"

-- Email configuration
config.mail_envelope_from = "noreply@your-domain.com"
config.mail_from = { name = "Your Instance", address = "noreply@your-domain.com" }
config.mail_reply_to = "noreply@your-domain.com"
config.mail_subject_prefix = "[Your Instance] "
```

### Key Settings Explained

| Setting | Purpose | Example |
|---------|---------|---------|
| `config.instance_name` | Display name in UI | `"My LF Instance"` |
| `config.absolute_base_url` | Full URL for links in emails | `"https://your-domain.com/"` or `"https://YOUR.SERVER.IP/"` |
| `config.mail_envelope_from` | SMTP envelope sender | `"noreply@yourdomain.com"` |
| `config.mail_from` | From header in emails | `{ name = "My LF Instance", address = "noreply@yourdomain.com" }` |
| `config.mail_subject_prefix` | Prefix for all email subjects | `"[My LF Instance] "` |
| `config.public_access` | Who can view without login | `"none"`, `"anonymous"`, or `"full"` |
| `config.port` | Internal listen port | `8080` (leave as-is, nginx proxies to this) |
| `config.localhost` | Bind to localhost only | `false` (must be false when behind nginx) |

### Fork Settings (Tuning for Server RAM)

The `config.fork` section controls Moonbridge worker processes. For a 1 GB VPS:

```lua
config.fork = {
  pre = 2,        -- pre-forked workers
  min = 2,        -- minimum workers
  max = 16,       -- maximum workers (keep low on small VPS)
  delay = 0.125,
  error_delay = 2,
  exit_delay = 2,
  idle_timeout = 900,
  memory_limit = 0,
  min_requests = 50,
  max_requests = 200
}
```

For a 2+ GB server, you can increase `pre` and `min` to 4, and `max` to 32.

## Step 5: Configure SMTP and Docker Compose

### SMTP Settings

Edit `.env` (created in Step 3) with your email provider's SMTP details:

```dotenv
SMTP_HOST=mail.your-provider.com
SMTP_PORT=465
SMTP_FROM=noreply@your-domain.com
SMTP_USER=noreply@your-domain.com
SMTP_TLS=on
SMTP_TLS_STARTTLS=off
```

`docker-compose.yml` reads these automatically via `${SMTP_HOST}` substitution — you don't need to edit the compose file for email settings. See [Email Setup](email-setup.md) for provider-specific values.

### Bind Address (Optional)

By default, nginx listens on all interfaces. To bind to a specific IP, edit `docker-compose.yml`:

```yaml
ports:
  - "YOUR.SERVER.IP:443:443"    # HTTPS
  - "YOUR.SERVER.IP:80:80"      # HTTP (redirects to HTTPS)
```

## Step 6: Generate TLS Certificates

The project uses a two-phase approach to TLS:

1. **Day 0 — Self-signed** (instant, works everywhere, browsers show a warning)
2. **Day N — Let's Encrypt** (free, trusted, auto-renewing — requires a domain with DNS pointing here)

### Phase 1: Self-Signed (get running now)

```bash
# Default (CN=localhost)
bash nginx/generate-certs.sh

# Or with your server's IP for a better CN
bash nginx/generate-certs.sh 203.0.113.50

# Or with a domain you plan to use
bash nginx/generate-certs.sh lf.yourdomain.com
```

Browsers will show a security warning — this is expected and acceptable for initial setup.

### Phase 2: Let's Encrypt (once DNS is ready)

Once you have a domain's A record pointing at this server, upgrade to a trusted certificate with zero downtime:

```bash
# On the server, with the stack already running:
bash nginx/enable-letsencrypt.sh lf.yourdomain.com admin@yourdomain.com
```

The script will:
- Install certbot if needed
- Verify DNS resolves to this server
- Obtain a Let's Encrypt certificate via webroot validation (nginx stays up)
- Replace the self-signed cert (backs up the old one)
- Reload nginx
- Install a daily cron job for automatic renewal

See [Domain & DNS Setup](domain-dns-setup.md) for the full DNS → Let's Encrypt walkthrough.

## Step 7: Deploy

### Option A: Local Deploy (if you have SSH access)

From your local machine:

```bash
# Copy files to server
SERVER="your-server-hostname"
REMOTE_DIR="/opt/liquidfeedback-docker"

ssh $SERVER "mkdir -p $REMOTE_DIR"
tar cf - --exclude='.git' --exclude='deploy.sh' --exclude='retire-old-lf.sh' . \
    | ssh $SERVER "tar xf - -C $REMOTE_DIR"

# Lock down secrets on server
ssh $SERVER "
    chmod 700 $REMOTE_DIR/secrets/
    chmod 600 $REMOTE_DIR/secrets/*.txt
    chown root:root $REMOTE_DIR/secrets/ $REMOTE_DIR/secrets/*.txt
    chmod +x $REMOTE_DIR/app/scripts/*.sh $REMOTE_DIR/nginx/generate-certs.sh $REMOTE_DIR/nginx/enable-letsencrypt.sh $REMOTE_DIR/backup.sh
"

# Build and start
ssh $SERVER "cd $REMOTE_DIR && docker-compose up -d --build"
```

### Option B: Direct on Server

```bash
cd /opt/liquidfeedback-docker
docker-compose up -d --build
```

## Step 8: Verify

```bash
# Check all containers are running
docker-compose ps

# Expected output:
# lf_db    ... Up (healthy)
# lf_app   ... Up
# lf_nginx ... Up

# Check logs
docker logs lf_app 2>&1 | tail -20

# Expected: "Pool #1 created" and no errors
```

## Step 9: First Login

1. Open `https://YOUR-SERVER-IP/` in your browser
2. Accept the self-signed certificate warning (if applicable)
3. Click **"Register"**
4. Enter invite code: **`firstadmin`**
5. Set your username, password, and email address
6. You now have admin access

> **⚠️ Important:** After registering the first admin, the `firstadmin` invite code is consumed. Generate new invite codes for additional users via the admin panel.

## Step 10: Post-Install Configuration

### Create Additional Users

As admin, go to **Admin → Members → Invite new member** to generate invite codes.

### Set Member TTL

The default member TTL (time before inactive accounts lose voting rights) is 1 year. To change:

```bash
docker exec lf_db psql -U www-data -d liquid_feedback \
    -c "UPDATE system_setting SET member_ttl = '6 months';"
```

### Create Policy Areas

LiquidFeedback requires at least one **unit**, **area**, and **policy** before users can create initiatives. Configure these via the admin panel.

---

## What's Next

- [Email Setup](email-setup.md) — Configure SMTP relay for password recovery
- [Domain & DNS Setup](domain-dns-setup.md) — Point a domain at your instance
- [Operations Guide](operations-guide.md) — Backups, monitoring, troubleshooting
