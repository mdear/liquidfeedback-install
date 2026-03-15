FROM debian:bookworm-slim

LABEL maintainer="LiquidFeedback Docker Setup"
LABEL description="LiquidFeedback 4.0.0 (Core 4.2.2, WebMCP 2.2.1, Moonbridge 1.1.3)"

# Version pins
ENV LF_CORE_VERSION=4.2.2
ENV LF_FRONTEND_VERSION=4.0.0
ENV LF_WEBMCP_VERSION=2.2.1
ENV LF_MOONBRIDGE_VERSION=1.1.3

# Install build dependencies and runtime dependencies in one layer
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        imagemagick \
        libbsd-dev \
        liblua5.3-dev \
        libpq-dev \
        lua5.3 \
        bmake \
        lsb-release \
        msmtp \
        msmtp-mta \
        postgresql-client-15 \
        postgresql-server-dev-15 \
        sassc \
        python3-markdown \
    && rm -rf /var/lib/apt/lists/*

# Create www-data group/user if not already present (debian has them)
RUN id -u www-data >/dev/null 2>&1 || (groupadd -r www-data && useradd -r -g www-data www-data)

WORKDIR /build

# ── Moonbridge ──────────────────────────────────────────────
RUN curl -sSL "https://www.public-software-group.org/pub/projects/moonbridge/v${LF_MOONBRIDGE_VERSION}/moonbridge-v${LF_MOONBRIDGE_VERSION}.tar.gz" \
        | tar xz \
    && cd moonbridge-v${LF_MOONBRIDGE_VERSION} \
    && bmake MOONBR_LUA_PATH=/opt/moonbridge/?.lua \
    && mkdir -p /opt/moonbridge \
    && cp moonbridge /opt/moonbridge/ \
    && cp moonbridge_http.lua /opt/moonbridge/

# ── WebMCP ──────────────────────────────────────────────────
RUN curl -sSL "https://www.public-software-group.org/pub/projects/webmcp/v${LF_WEBMCP_VERSION}/webmcp-v${LF_WEBMCP_VERSION}.tar.gz" \
        | tar xz \
    && cd webmcp-v${LF_WEBMCP_VERSION} \
    && make \
    && mkdir -p /opt/webmcp \
    && cp -RL framework/* /opt/webmcp/

# ── LiquidFeedback Core ────────────────────────────────────
RUN curl -sSL "http://www.public-software-group.org/pub/projects/liquid_feedback/backend/v${LF_CORE_VERSION}/liquid_feedback_core-v${LF_CORE_VERSION}.tar.gz" \
        | tar xz \
    && cd liquid_feedback_core-v${LF_CORE_VERSION} \
    && make \
    && mkdir -p /opt/liquid_feedback_core \
    && cp core.sql lf_update lf_update_issue_order lf_update_suggestion_order /opt/liquid_feedback_core/

# Copy the update scripts directory for DB migrations
RUN cp -r /build/liquid_feedback_core-v${LF_CORE_VERSION}/update /opt/liquid_feedback_core/update

# Verify all required migration scripts are present (fail fast if tarball is incomplete)
RUN for f in core-update.v3.2.2-v4.0.0.sql core-update.v4.0.0-v4.1.0.sql \
             core-update.v4.1.0-v4.2.1.sql core-update.v4.2.1-v4.2.2.sql; do \
        test -f /opt/liquid_feedback_core/update/$f \
            || { echo "FATAL: Missing migration script: $f"; exit 1; }; \
    done && echo "All 4 migration scripts verified."

# ── LiquidFeedback Frontend ────────────────────────────────
RUN curl -sSL "https://www.public-software-group.org/pub/projects/liquid_feedback/frontend/v${LF_FRONTEND_VERSION}/liquid_feedback_frontend-v${LF_FRONTEND_VERSION}.tar.gz" \
        | tar xz \
    && mv liquid_feedback_frontend-v${LF_FRONTEND_VERSION} /opt/liquid_feedback_frontend \
    && chown www-data:www-data /opt/liquid_feedback_frontend/tmp

# Cleanup build directory
RUN rm -rf /build

# ── Configuration ──────────────────────────────────────────
COPY config/myconfig.lua /opt/liquid_feedback_frontend/config/myconfig.lua

# ── Scripts ────────────────────────────────────────────────
COPY scripts/entrypoint.sh /opt/entrypoint.sh
COPY scripts/lf_update_loop.sh /opt/lf_update_loop.sh
COPY scripts/migrate_db.sh /opt/migrate_db.sh
RUN chmod +x /opt/entrypoint.sh /opt/lf_update_loop.sh /opt/migrate_db.sh

EXPOSE 8080

ENTRYPOINT ["/opt/entrypoint.sh"]
