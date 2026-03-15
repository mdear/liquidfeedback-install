# LiquidFeedback 4 — Docker Deployment

A complete Docker Compose setup for running [LiquidFeedback](https://www.public-software-group.org/liquid_feedback) 4.0.0 (Core 4.2.2) with PostgreSQL 15, nginx reverse proxy, and email relay.

## Architecture

```
┌─────────────────────────────────────────────────┐
│  VPS / Server                                   │
│                                                 │
│  ┌──────────┐   ┌──────────┐   ┌────────────┐  │
│  │  nginx   │──▶│   app    │──▶│     db     │  │
│  │ :443/:80 │   │  :8080   │   │  :5432     │  │
│  │ (TLS     │   │ Moonbridge│  │ PostgreSQL │  │
│  │  proxy)  │   │ + msmtp  │   │ + pgLatLon │  │
│  └──────────┘   └──────────┘   └────────────┘  │
│       ▲              │                          │
│       │              ▼                          │
│    Internet    SMTP relay ──▶ mail provider     │
└─────────────────────────────────────────────────┘
```

| Container | Image | Purpose |
|-----------|-------|---------|
| `lf_nginx` | `nginx:stable-bookworm` | TLS termination, HTTP→HTTPS redirect |
| `lf_app` | Custom (Debian bookworm) | LiquidFeedback Frontend + Moonbridge + msmtp |
| `lf_db` | Custom (PostgreSQL 15) | Database with pgLatLon extension |

## Quick Start (Fresh Install)

```bash
# 1. Clone this repo
git clone <repo-url> && cd liquidfeedback-docker

# 2. Create instance-specific config from templates
cp .env.example .env                               # Edit SMTP & deploy settings
cp app/config/myconfig.lua.example app/config/myconfig.lua  # Edit instance name, URL, email
cp secrets/db_password.txt.example secrets/db_password.txt   # Set a real DB password
cp secrets/email_password.txt.example secrets/email_password.txt  # Set SMTP password
chmod 600 secrets/*.txt

# 3. Edit your config files
vi .env                    # SMTP host, port, credentials
vi app/config/myconfig.lua # Instance name, base URL, admin email

# 4. Generate TLS certs
bash nginx/generate-certs.sh

# 5. Build and launch
docker-compose up -d --build
```

The first boot automatically initializes the database schema and creates an admin account with invite code `firstadmin`.

## Documentation

| Guide | Description |
|-------|-------------|
| [Installation Guide](docs/installation-guide.md) | Complete first-time setup from scratch |
| [Migration Guide](docs/migration-guide.md) | Upgrading from LiquidFeedback 3.x to 4.x |
| [Email Setup](docs/email-setup.md) | Configuring SMTP relay for password recovery and notifications |
| [Domain & DNS Setup](docs/domain-dns-setup.md) | DNS records, SSL certificates, domain redirects |
| [Operations Guide](docs/operations-guide.md) | Monitoring, backups, disaster recovery, troubleshooting |

## Project Structure

```
liquidfeedback-docker/
├── README.md                       # This file
├── docker-compose.yml              # Service definitions (db, app, nginx)
├── .env.example                    # Template: SMTP & deployment settings
├── .env                            # (gitignored) Your instance-specific settings
├── .gitattributes                  # Line ending enforcement (LF for Linux containers)
├── deploy.sh                       # Automated deployment script (reads from .env)
├── retire-old-lf.sh               # Script to retire old LF installations
├── backup.sh                       # Database backup with rotation (cron-ready)
├── app/
│   ├── Dockerfile                  # LF Frontend + Core + Moonbridge + WebMCP + msmtp
│   ├── config/
│   │   ├── myconfig.lua.example    # Template: LiquidFeedback configuration
│   │   └── myconfig.lua            # (gitignored) Your instance configuration
│   └── scripts/
│       ├── entrypoint.sh           # Container startup (DB init, msmtp config, services)
│       ├── lf_update_loop.sh       # Background daemon for issue/suggestion updates
│       └── migrate_db.sh           # Interactive DB migration (3.2.x → 4.2.2)
├── db/
│   └── Dockerfile                  # PostgreSQL 15 + pgLatLon extension
├── nginx/
│   ├── nginx.conf                  # Reverse proxy config (HTTPS → app:8080)
│   ├── generate-certs.sh           # Self-signed TLS certificate generator (Day 0)
│   ├── enable-letsencrypt.sh       # Upgrade to Let's Encrypt with auto-renewal
│   ├── certs/                      # (gitignored) TLS cert + key in certs/live/
│   └── certbot-webroot/            # (gitignored) ACME challenge directory
├── secrets/                        # Password files (gitignored except templates)
│   ├── db_password.txt.example     # Template: database password
│   ├── email_password.txt.example  # Template: SMTP password
│   ├── db_password.txt             # (gitignored) Your database password
│   └── email_password.txt          # (gitignored) Your SMTP password
└── docs/                           # Documentation
    ├── installation-guide.md
    ├── migration-guide.md
    ├── email-setup.md
    ├── domain-dns-setup.md
    └── operations-guide.md
```

## Version Matrix

| Component | Version |
|-----------|---------|
| LiquidFeedback Frontend | 4.0.0 |
| LiquidFeedback Core | 4.2.2 |
| WebMCP | 2.2.1 |
| Moonbridge | 1.1.3 |
| PostgreSQL | 15 |
| pgLatLon | 0.16 |
| nginx | stable-bookworm |
| msmtp | 1.8.x |

## Auto-Recovery

All containers use `restart: unless-stopped`. Combined with Docker's systemd service (`enabled`), the full stack automatically restarts after a VPS reboot.

## License

LiquidFeedback is developed by the [Public Software Group](https://www.public-software-group.org/). This Docker deployment configuration is provided as-is for community use.
