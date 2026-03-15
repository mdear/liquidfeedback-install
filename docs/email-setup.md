# Email Setup — SMTP Relay for LiquidFeedback

LiquidFeedback needs to send email for password resets, notifications, and invitations. This setup uses **msmtp** as a lightweight SMTP relay, forwarding mail through an external email provider.

## Why Use an Email Relay?

A typical Linux server includes `sendmail` or `postfix`, which can send email directly. So why bother relaying through an external provider?

**The short answer: deliverability.** Emails sent directly from a VPS are overwhelmingly likely to be ignored or silently dropped by the recipient's mail server.

| Concern | Direct from VPS | Relay via provider |
|---------|----------------|--------------------|
| **IP reputation** | VPS IP ranges are heavily associated with spam. Major providers (Gmail, Outlook, Yahoo) maintain blocklists and will silently discard mail from unknown VPS IPs. | Your email provider's SMTP servers have established reputations and are actively monitored for deliverability. |
| **SPF alignment** | Your VPS IP must be in the SPF record. Even then, many providers treat unfamiliar IPs with suspicion. | The email is sent from your domain's authorized mail server, which recipients' filters already trust. |
| **DKIM signing** | You'd need to set up DKIM key generation and DNS records yourself. Most VPS setups skip this. | Your hosting provider (cPanel, Google Workspace, etc.) handles DKIM signing automatically. |
| **Reverse DNS (PTR)** | Most VPS providers set PTR to a generic hostname like `vps12345.provider.com`. Many mail servers reject senders whose PTR doesn't match the sending domain. | Not your problem — the relay server has proper PTR records. |
| **Spam filters** | Without reputation, DKIM, and proper PTR, your password reset emails land in spam — or never arrive at all. | Emails arrive in the inbox because they come from a legitimate, authenticated mail server. |
| **Maintenance** | Running a mail server (postfix/sendmail) requires ongoing security patching, queue monitoring, and bounce handling. | msmtp is a ~50 KB binary with zero maintenance. The provider handles the hard parts. |

**Bottom line:** If a user requests a password reset and the email never arrives (or lands in spam), they'll assume the system is broken. Relaying through a real email provider makes your transactional emails indistinguishable from normal email — because they *are* normal email.

## How It Works

```
LiquidFeedback (Lua) ──▶ /usr/sbin/sendmail ──▶ msmtp ──▶ SMTP server ──▶ recipient
                          (symlink to msmtp)       │
                                                   ▼
                                              /var/log/msmtp.log
```

1. LiquidFeedback calls `/usr/sbin/sendmail` (the WebMCP default)
2. `msmtp-mta` provides a sendmail-compatible symlink to `msmtp`
3. `msmtp` authenticates with your email provider and relays the message
4. The provider delivers the email to the recipient

## Prerequisites

- An email account with SMTP access (e.g., `noreply@yourdomain.com`)
- SMTP server hostname, port, and credentials from your email provider
- The email password stored in `secrets/email_password.txt`

---

## Configuration

### 1. Create the Email Account

Create an email account with your hosting provider. For **cPanel** (InMotion, GoDaddy, Bluehost, etc.):

1. Log into cPanel
2. Go to **Email Accounts**
3. Click **Create**
4. Set the address (e.g., `noreply@yourdomain.com`) and password
5. Note the SMTP settings (usually shown in **Email Accounts → Manage → Client Configuration**)

### 2. Find Your SMTP Settings

Common providers:

| Provider | SMTP Host | Port | Encryption |
|----------|-----------|------|------------|
| **cPanel / InMotion** | `yourdomain.com` | 465 | SSL |
| **Gmail** | `smtp.gmail.com` | 587 | STARTTLS |
| **Outlook/Hotmail** | `smtp.office365.com` | 587 | STARTTLS |
| **SendGrid** | `smtp.sendgrid.net` | 587 | STARTTLS |
| **Mailgun** | `smtp.mailgun.org` | 587 | STARTTLS |

> **Note on Gmail:** You'll need to create an [App Password](https://support.google.com/accounts/answer/185833) if 2FA is enabled.

### 3. Store the Password

```bash
echo 'your-email-account-password' > secrets/email_password.txt
chmod 600 secrets/email_password.txt
```

### 4. Configure SMTP in .env

Edit the `.env` file in the project root (copy from `.env.example` if you haven't already):

```dotenv
SMTP_HOST=yourdomain.com        # SMTP server hostname
SMTP_PORT=465                    # 465 for SSL, 587 for STARTTLS
SMTP_FROM=noreply@yourdomain.com # Envelope from address
SMTP_USER=noreply@yourdomain.com # SMTP login username
SMTP_TLS=on                      # Enable TLS
SMTP_TLS_STARTTLS=off            # "off" for port 465, "on" for port 587
```

`docker-compose.yml` reads these via `${SMTP_HOST}` substitution — you don't edit the compose file directly.

The SMTP *password* is stored separately in `secrets/email_password.txt` (mounted as a Docker secret).

**Port 465 vs 587:**

| Port | Protocol | `SMTP_TLS` | `SMTP_TLS_STARTTLS` |
|------|----------|-----------|---------------------|
| 465 | Implicit SSL/TLS | `"on"` | `"off"` |
| 587 | STARTTLS | `"on"` | `"on"` |

### 5. Configure myconfig.lua

In `app/config/myconfig.lua`, set the email headers:

```lua
-- Who the email appears to be from
config.mail_envelope_from = "noreply@yourdomain.com"
config.mail_from = { name = "Your Instance Name", address = "noreply@yourdomain.com" }
config.mail_reply_to = "noreply@yourdomain.com"

-- REQUIRED — prefix for all email subjects
-- Without this, password reset emails will silently fail!
config.mail_subject_prefix = "[Your Instance] "
```

> **⚠️ Critical:** `config.mail_subject_prefix` **must** be set. LiquidFeedback 4 concatenates this with the email subject. If it's `nil`, the Lua string concatenation fails silently and no email is sent.

### 6. Rebuild and Restart

```bash
docker-compose build app
docker-compose up -d app
```

---

## Testing

### Test 1: Direct msmtp test

Send a test email from inside the container:

```bash
docker exec lf_app bash -c '
echo -e "Subject: Test from LiquidFeedback\nFrom: noreply@yourdomain.com\nTo: your@email.com\n\nThis is a test." \
| /usr/bin/msmtp -t
'
```

### Test 2: Check the msmtp log

```bash
docker exec lf_app cat /var/log/msmtp.log
```

A successful send looks like:

```
Mar 13 23:04:10 host=yourdomain.com tls=on auth=on user=noreply@yourdomain.com
from=noreply@yourdomain.com recipients=recipient@example.com mailsize=734
smtpstatus=250 smtpmsg='250 OK id=...' exitcode=EX_OK
```

### Test 3: Password reset

1. Go to `https://your-instance/index/reset_password.html`
2. Enter a **login name** (not display name)
3. Check the msmtp log and recipient's inbox

> **Tip:** To find a user's login name:
> ```bash
> docker exec lf_db psql -U www-data -d liquid_feedback \
>     -c "SELECT id, name, login, notify_email FROM member WHERE active = true;"
> ```

---

## Troubleshooting

### Email not sent — empty msmtp.log

**Cause:** The most common cause is msmtp can't read its config file.

**Check:** The entrypoint sets `/etc/msmtprc` to be owned by `www-data` (the user Moonbridge runs as). Verify:

```bash
docker exec lf_app ls -la /etc/msmtprc
# Should show: -rw------- 1 www-data www-data ...
```

If it's owned by root, the fix is in `entrypoint.sh`:

```bash
chown www-data:www-data /etc/msmtprc
chmod 600 /etc/msmtprc
```

### "password_reset_secret" is set but no email received

The reset code was generated (database confirms it) but `net.send_mail` returned false.

1. Check `config.mail_subject_prefix` is set (not nil)
2. Check msmtp config is readable by www-data
3. Try the direct msmtp test above

### msmtp log shows authentication error

```
smtpstatus=535 smtpmsg='535 Incorrect authentication data'
```

- Verify the password in `secrets/email_password.txt` matches the email account
- Check for trailing whitespace/newlines: `cat -A secrets/email_password.txt`
- Try logging into webmail with those credentials to verify they work

### msmtp log shows TLS error

```
msmtp: TLS handshake failed
```

- Check `SMTP_TLS` and `SMTP_TLS_STARTTLS` match your port (see table above)
- Verify the server's SSL certificate is valid
- Try the alternate port (465 ↔ 587)

### msmtp log shows "connection refused"

- Verify the SMTP host and port are correct
- Check if your VPS provider blocks outgoing port 465/587 (some do by default)
- Try: `docker exec lf_app bash -c 'echo | openssl s_client -connect yourdomain.com:465 2>&1 | head -5'`

### Gmail "Less secure app" blocked

Gmail requires either:
- An **App Password** (if 2FA is enabled)
- Or enabling "Less secure app access" (deprecated)

Use an App Password: Google Account → Security → 2-Step Verification → App passwords.

---

## Security Notes

- The email password is stored as a **Docker secret** (mounted at `/run/secrets/email_password` as tmpfs)
- `/etc/msmtprc` is generated at runtime and owned by `www-data:www-data` with mode `600`
- The password file on disk (`secrets/email_password.txt`) should be:
  - Mode `600`, owned by root on the server
  - Listed in `.gitignore` (already configured)
  - Never committed to version control
