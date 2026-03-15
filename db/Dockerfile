FROM postgres:15-bookworm

# Install pgLatLon extension (required by LiquidFeedback 4 for geographic features)
ENV PGLATLON_VERSION=0.16

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        postgresql-server-dev-15 \
    && cd /tmp \
    && curl -sSL "https://www.public-software-group.org/pub/projects/pgLatLon/v${PGLATLON_VERSION}/pgLatLon-v${PGLATLON_VERSION}.tar.gz" \
        | tar xz \
    && cd pgLatLon-v${PGLATLON_VERSION} \
    && make \
    && make install \
    && cd / && rm -rf /tmp/pgLatLon-v${PGLATLON_VERSION} \
    && apt-get purge -y --auto-remove build-essential curl postgresql-server-dev-15 \
    && rm -rf /var/lib/apt/lists/*
