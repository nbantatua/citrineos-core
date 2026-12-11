# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0

# Build context is the repository root. Same as apps/operator-ui/Dockerfile, except that
# the public URLs come in as build arguments: Next.js inlines NEXT_PUBLIC_* at build
# time, and the committed apps/operator-ui/.env.local holds localhost values.
# Variables set in the build environment take precedence over .env files.

FROM node:24.16.0 AS builder

RUN corepack enable

WORKDIR /app

ARG NEXT_PUBLIC_API_URL
ARG NEXT_PUBLIC_WS_URL
ARG NEXT_PUBLIC_CITRINE_CORE_URL
ARG NEXT_PUBLIC_ADMIN_EMAIL
ARG NEXT_PUBLIC_DEFAULT_MAP_CENTER_LATITUDE=39.833333
ARG NEXT_PUBLIC_DEFAULT_MAP_CENTER_LONGITUDE=-98.583333
ENV NEXT_PUBLIC_API_URL=$NEXT_PUBLIC_API_URL \
    NEXT_PUBLIC_WS_URL=$NEXT_PUBLIC_WS_URL \
    NEXT_PUBLIC_CITRINE_CORE_URL=$NEXT_PUBLIC_CITRINE_CORE_URL \
    NEXT_PUBLIC_ADMIN_EMAIL=$NEXT_PUBLIC_ADMIN_EMAIL \
    NEXT_PUBLIC_DEFAULT_MAP_CENTER_LATITUDE=$NEXT_PUBLIC_DEFAULT_MAP_CENTER_LATITUDE \
    NEXT_PUBLIC_DEFAULT_MAP_CENTER_LONGITUDE=$NEXT_PUBLIC_DEFAULT_MAP_CENTER_LONGITUDE

COPY . .

RUN pnpm install --frozen-lockfile
RUN pnpm --filter "@citrineos/operator-ui..." build

FROM node:24.16.0-alpine AS runner

WORKDIR /app

ENV NODE_ENV=production

RUN addgroup --system --gid 1001 nodejs \
 && adduser --system --uid 1001 nextjs

COPY --from=builder --chown=nextjs:nodejs /app/apps/operator-ui/.next/standalone ./
COPY --from=builder --chown=nextjs:nodejs /app/apps/operator-ui/.next/static ./apps/operator-ui/.next/static
COPY --from=builder --chown=nextjs:nodejs /app/apps/operator-ui/public ./apps/operator-ui/public

USER nextjs

EXPOSE 3000

ENV PORT=3000
ENV HOSTNAME="0.0.0.0"

CMD ["node", "apps/operator-ui/server.js"]
