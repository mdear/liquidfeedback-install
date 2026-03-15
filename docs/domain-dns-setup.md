# Domain, DNS & SSL Setup

This guide covers configuring a domain to point to your LiquidFeedback VPS and/or web host, setting up redirects, and managing SSL certificates.

## Architecture Overview

```
                          ┌─────────────────────────────────┐
  yourdomain.com          │         DNS Provider            │
  (DNS registrar)         │                                 │
                          │  A @       → YOUR.WEBHOST.IP    │
                          │  A www     → YOUR.WEBHOST.IP    │
                          │  A mail    → YOUR.WEBHOST.IP    │
                          │  A webmail → YOUR.WEBHOST.IP    │
                          │  MX @      → mail.yourdomain.com│
                          │  TXT @     → v=spf1 ...         │
                          └──────────┬──────────────────────┘
                                     │
            ┌────────────────────────┼─────────────────────┐
            ▼                        ▼                     ▼
    Web Hosting               Web Hosting            VPS (direct IP)
    YOUR.WEBHOST.IP           YOUR.WEBHOST.IP        YOUR.VPS.IP
    ┌──────────────┐          ┌──────────┐            ┌──────────────┐
    │ cPanel 301   │          │ Webmail  │            │  nginx:443   │
    │ redirect to  │──▶       │ port 2096│            │  ▼           │
    │ target site  │          │          │            │  LiquidFbk   │
    └──────────────┘          └──────────┘            └──────────────┘
```

In this setup:
- **yourdomain.com** resolves to the web hosting IP (for redirect + webmail)
- LiquidFeedback runs directly on the VPS IP (no domain required)
- Email is handled by the web hosting provider

---

## Part 1: DNS Configuration

The steps below use Namecheap as an example, but the process is similar for any DNS registrar (Cloudflare, GoDaddy, Route 53, etc.).

### 1.1 Access DNS Settings

1. Log into your DNS registrar
2. Navigate to the DNS management page for your domain
3. Find the section for editing DNS records (Namecheap: **Advanced DNS** tab)

### 1.2 Remove Parking Records

If your domain was recently renewed or transferred, it may have parking records:

| Type | Host | Value |
|------|------|-------|
| CNAME | @ | parkingpage.namecheap.com |
| URL Redirect | @ | http://www.yourdomain.com |

**Delete all parking records** before adding new ones.

### 1.3 Add DNS Records

Add the following records (replace IPs with yours):

| Type | Host | Value | TTL |
|------|------|-------|-----|
| **A** | `@` | `YOUR.WEBHOST.IP` | Automatic |
| **A** | `www` | `YOUR.WEBHOST.IP` | Automatic |
| **A** | `mail` | `YOUR.WEBHOST.IP` | Automatic |
| **A** | `webmail` | `YOUR.WEBHOST.IP` | Automatic |
| **MX** | `@` | `mail.yourdomain.com` | Automatic |
| **TXT** | `@` | `v=spf1 +a +mx +ip4:YOUR.WEBHOST.IP ~all` | Automatic |

**Record explanations:**

- **A @** — Root domain → your web host
- **A www** — `www.yourdomain.com` → your web host
- **A mail** — `mail.yourdomain.com` → mail server (required for MX)
- **A webmail** — `webmail.yourdomain.com` → direct webmail access
- **MX** — Tells the internet where to deliver email for your domain
- **TXT (SPF)** — Authorizes your IP to send email, reducing spam classification

### 1.4 Verify DNS Propagation

DNS changes typically propagate in 5-30 minutes (sometimes up to 48 hours).

```bash
# Check A record
dig +short yourdomain.com A
# Expected: YOUR.WEBHOST.IP

# Check MX record
dig +short yourdomain.com MX
# Expected: 10 mail.yourdomain.com.

# Check SPF
dig +short yourdomain.com TXT
# Expected: "v=spf1 +a +mx +ip4:YOUR.WEBHOST.IP ~all"

# Online tool
# https://www.whatsmydns.net
```

---

## Part 2: Redirect Setup (cPanel)

If you want your domain to redirect to a different site (e.g., `olddomain.com` → `newdomain.org`):

### 2.1 Create Redirect in cPanel

1. Log into cPanel
2. Go to **Domains → Redirects**
3. Configure:
   - **Type:** Permanent (301)
   - **Domain:** Select your domain
   - **Redirects to:** `https://target-domain.org`
   - ☑ **Wild Card Redirect** (catches all subpaths)
   - ☑ **www. redirect** (catches `www.` requests too)
4. Click **Add**

### 2.2 Verify the Redirect

```bash
curl -I https://yourdomain.com
# Should show:
# HTTP/1.1 301 Moved Permanently
# Location: https://target-domain.org/
```

---

## Part 3: SSL Certificates

### 3.1 Web Host SSL (cPanel AutoSSL)

cPanel provides free SSL via AutoSSL (Let's Encrypt or Sectigo):

1. Log into cPanel
2. Go to **Security → SSL/TLS Status**
3. If your cert is expired or missing, click **Run AutoSSL**
4. Wait 5-10 minutes for provisioning

**If AutoSSL fails:**
- Ensure DNS A records point to your cPanel server IP
- Check that no CAA records block certificate issuance
- Contact your hosting provider's support

### 3.2 VPS Certificates (LiquidFeedback)

The Docker setup uses a two-phase TLS approach:

**Phase 1: Self-signed (Day 0)**

```bash
# Generates nginx/certs/live/fullchain.pem and privkey.pem
bash nginx/generate-certs.sh lf.yourdomain.com
```

This gets you running immediately. Browsers will show a security warning — acceptable when accessing by IP or before DNS is configured.

**Phase 2: Let's Encrypt (once DNS is pointing here)**

Once your domain's A record resolves to the VPS, run the upgrade script:

```bash
bash nginx/enable-letsencrypt.sh lf.yourdomain.com admin@yourdomain.com
```

This script:
1. Installs certbot if needed
2. Verifies DNS resolves correctly
3. Obtains a certificate via **webroot validation** (nginx stays running — zero downtime)
4. Backs up the self-signed cert and installs the Let's Encrypt cert
5. Reloads nginx
6. Installs a daily cron job (`nginx/renew-certs.sh`) that automatically renews and reloads

> **How renewal works:** certbot certificates are valid for 90 days. The cron job runs `certbot renew` daily. When a cert is within 30 days of expiry, certbot renews it, copies the new cert into `nginx/certs/live/`, and reloads nginx — all automatically, zero downtime.

**Rollback to self-signed:**

```bash
cp nginx/certs/selfsigned-backup/* nginx/certs/live/
docker exec lf_nginx nginx -s reload
```

**Verify the issuer:**

```bash
curl -vI https://lf.yourdomain.com 2>&1 | grep issuer
# Should show: issuer: C = US; O = Let's Encrypt; CN = ...
```

---

## Part 4: Email / Webmail Access

### 4.1 Webmail URLs

After DNS is configured, webmail can be accessed at any of these:

| URL | Description |
|-----|-------------|
| `https://yourdomain.com:2096` | Direct webmail port |
| `https://yourdomain.com/webmail` | cPanel webmail redirect |
| `https://server.host.com:2096` | Via hosting server hostname |

### 4.2 Email Client Settings

For desktop/mobile email clients:

| Setting | Value |
|---------|-------|
| **Incoming (IMAP)** | `yourdomain.com`, Port 993, SSL |
| **Incoming (POP3)** | `yourdomain.com`, Port 995, SSL |
| **Outgoing (SMTP)** | `yourdomain.com`, Port 465, SSL |
| **Username** | Full email address |
| **Password** | Email account password |

---

## Troubleshooting

### Domain shows "parking page"

- Your DNS registrar may still have CNAME parking records — delete them in your DNS management panel
- If using a premium DNS service, ensure the records are in the correct panel (not the basic DNS tab)

### Redirect not working

- DNS may not have propagated yet (check with `dig` or whatsmydns.net)
- cPanel redirect may need the domain to be **Addon** or **Parked** — check **Domains** in cPanel
- Clear browser cache or test with `curl -I`

### SSL certificate expired

- Run **AutoSSL** in cPanel (Security → SSL/TLS Status)
- If AutoSSL can't reach your domain, DNS isn't pointing to cPanel yet

### "Connection refused" on webmail port

- Port 2096 may be blocked by your firewall
- Try `https://yourdomain.com/webmail` instead
- Try the server hostname directly: `https://server.host.com:2096`

### SPF / Email going to spam

The SPF record tells receiving mail servers that your IP is authorized to send for your domain. Without it, emails may be classified as spam.

```
v=spf1 +a +mx +ip4:YOUR_SERVER_IP ~all
```

You can also add **DKIM** via cPanel → **Email Deliverability** for better spam scores.
