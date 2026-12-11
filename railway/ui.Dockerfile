# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0

# Build context is the repository root. Hasura and the operator UI share one Railway
# service so the whole stack fits the Free plan's three-service limit.

FROM node:24.16.0 AS ui-builder

RUN corepack enable

WORKDIR /app

# Next.js inlines NEXT_PUBLIC_* at build time. Railway passes service variables to
# the build only when they are declared as ARG.
ARG NEXT_PUBLIC_API_URL
ARG NEXT_PUBLIC_WS_URL
ARG NEXT_PUBLIC_CITRINE_CORE_URL
ARG NEXT_PUBLIC_ADMIN_EMAIL
ARG NEXT_PUBLIC_TENANT_ID
ARG NEXT_PUBLIC_DEFAULT_MAP_CENTER_LATITUDE
ARG NEXT_PUBLIC_DEFAULT_MAP_CENTER_LONGITUDE
ENV NEXT_PUBLIC_API_URL=$NEXT_PUBLIC_API_URL \
    NEXT_PUBLIC_WS_URL=$NEXT_PUBLIC_WS_URL \
    NEXT_PUBLIC_CITRINE_CORE_URL=$NEXT_PUBLIC_CITRINE_CORE_URL \
    NEXT_PUBLIC_ADMIN_EMAIL=$NEXT_PUBLIC_ADMIN_EMAIL \
    NEXT_PUBLIC_TENANT_ID=$NEXT_PUBLIC_TENANT_ID \
    NEXT_PUBLIC_DEFAULT_MAP_CENTER_LATITUDE=$NEXT_PUBLIC_DEFAULT_MAP_CENTER_LATITUDE \
    NEXT_PUBLIC_DEFAULT_MAP_CENTER_LONGITUDE=$NEXT_PUBLIC_DEFAULT_MAP_CENTER_LONGITUDE

COPY . .
RUN pnpm install --frozen-lockfile
RUN pnpm --filter "@citrineos/operator-ui..." build

FROM node:24.16.0-slim AS node-runtime

# Same Hasura version as docker-compose.yml, which the metadata is tested against.
FROM hasura/graphql-engine:v2.40.3.cli-migrations-v3

RUN apt-get update \
 && apt-get install -y --no-install-recommends libstdc++6 curl \
 && rm -rf /var/lib/apt/lists/*

COPY --from=node-runtime /usr/local/bin/node /usr/local/bin/node

# Standalone output only: the server and the modules it traces, not the monorepo's
# node_modules.
WORKDIR /app
COPY --from=ui-builder /app/apps/operator-ui/.next/standalone ./
COPY --from=ui-builder /app/apps/operator-ui/.next/static ./apps/operator-ui/.next/static
COPY --from=ui-builder /app/apps/operator-ui/public ./apps/operator-ui/public

COPY apps/ocpp-server/db/hasura-metadata /hasura-metadata
COPY railway/start-ui.sh /usr/local/bin/start-ui.sh
RUN chmod +x /usr/local/bin/start-ui.sh

ENV HASURA_GRAPHQL_SERVER_PORT=8090 \
    HASURA_GRAPHQL_METADATA_DIR=/hasura-metadata \
    HASURA_GRAPHQL_ENABLE_CONSOLE=false \
    HASURA_GRAPHQL_DEV_MODE=false \
    HASURA_GRAPHQL_ENABLE_TELEMETRY=false \
    HASURA_GRAPHQL_ENABLED_LOG_TYPES="startup, http-log, webhook-log, websocket-log" \
    UI_NODE_OPTIONS=--max-old-space-size=192 \
    NODE_ENV=production

EXPOSE 8090 3000

ENTRYPOINT []
CMD ["/usr/local/bin/start-ui.sh"]
