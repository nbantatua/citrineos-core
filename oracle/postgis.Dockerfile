# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0

# postgis/postgis publishes amd64 only. This is Docker's official postgres image, which
# is multi-arch, plus PostGIS from the PostgreSQL project's apt repository (already
# configured in the base image), so it runs natively on Arm hosts.

ARG PG_MAJOR=16
FROM postgres:${PG_MAJOR}-bookworm

ARG PG_MAJOR
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      "postgresql-${PG_MAJOR}-postgis-3" \
      "postgresql-${PG_MAJOR}-postgis-3-scripts" \
 && rm -rf /var/lib/apt/lists/*

# The CitrineOS migrations expect the extension to exist already; the postgis/postgis
# image creates it at initdb, so this does the same.
COPY postgis-init.sql /docker-entrypoint-initdb.d/10-postgis.sql
