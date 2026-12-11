# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0

# Build context is the repository root. Same build as apps/ocpp-server/deploy.Dockerfile,
# plus an optional RabbitMQ inside the container so the stack fits Railway's
# three-service Free plan.

FROM node:24.16.0 AS build

RUN corepack enable

WORKDIR /usr/local/apps/citrineos

COPY . .
RUN pnpm install --frozen-lockfile
RUN pnpm --filter "@citrineos/ocpp-server..." build
RUN pnpm --filter "@citrineos/ocpp-server" deploy --legacy --prod /deploy

FROM node:24.16.0-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends rabbitmq-server ca-certificates \
 && rm -rf /var/lib/apt/lists/*

ENV APP_DIR=/usr/local/apps/citrineos/apps/ocpp-server

COPY --from=build /deploy ${APP_DIR}
COPY --from=build /usr/local/apps/citrineos/apps/ocpp-server/entrypoint.sh ${APP_DIR}/entrypoint.sh
COPY --from=build /usr/local/apps/citrineos/apps/ocpp-server/.sequelizerc ${APP_DIR}/.sequelizerc
COPY railway/websocket-servers.json ${APP_DIR}/dist/assets/websocket-servers.railway.json
COPY railway/start-core.sh /usr/local/bin/start-core.sh

RUN chmod +x ${APP_DIR}/entrypoint.sh /usr/local/bin/start-core.sh

WORKDIR ${APP_DIR}

ENV APP_NAME=all \
    DB_STRATEGY=migrate \
    EMBEDDED_RABBITMQ=true \
    NODE_OPTIONS=--max-old-space-size=256 \
    CITRINEOS_HOST=0.0.0.0 \
    CITRINEOS_PORT=8080 \
    CITRINEOS_WEBSOCKETSERVERCONFIGFILE=websocket-servers.railway.json \
    CITRINEOS_FILEACCESS_LOCAL_DEFAULTFILEPATH=/usr/local/apps/citrineos/apps/ocpp-server/dist/assets \
    CITRINEOS_SWAGGER_LOGOPATH=/usr/local/apps/citrineos/apps/ocpp-server/dist/assets/logo.png

EXPOSE 8080 8081 8082

CMD ["/usr/local/bin/start-core.sh"]
