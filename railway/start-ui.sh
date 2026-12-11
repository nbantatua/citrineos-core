#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

: "${HASURA_GRAPHQL_DATABASE_URL:?Set HASURA_GRAPHQL_DATABASE_URL to the Postgres connection string}"
: "${HASURA_GRAPHQL_ADMIN_SECRET:?Set HASURA_GRAPHQL_ADMIN_SECRET; Hasura is publicly reachable on Railway}"

pids=()

shutdown() {
  for pid in "${pids[@]}"; do kill -TERM "$pid" 2>/dev/null || true; done
  wait || true
}
trap shutdown TERM INT

# Hasura tracks tables that the core's migrations create. Applying the metadata before
# they exist leaves it inconsistent, so wait for the core to report ready first.
if [ -n "${CORE_READY_URL:-}" ]; then
  echo "Waiting for core at ${CORE_READY_URL}"
  for i in $(seq 1 120); do
    if curl -fsS -o /dev/null --max-time 5 "$CORE_READY_URL"; then
      echo "Core is ready."
      break
    fi
    if [ "$i" -eq 120 ]; then
      echo "Core not ready after 10 minutes; starting Hasura anyway."
    fi
    sleep 5
  done
fi

# The cli-migrations entrypoint applies /hasura-metadata, then execs its arguments.
# Calling graphql-engine directly would skip that and leave every table untracked.
/bin/docker-entrypoint.sh graphql-engine serve &
pids+=($!)

# Applying metadata briefly runs a second engine plus the CLI (about 700 MiB measured);
# starting Next.js only afterwards keeps the two peaks from stacking.
until curl -fs -o /dev/null --max-time 5 "http://127.0.0.1:${HASURA_GRAPHQL_SERVER_PORT}/healthz"; do
  if ! kill -0 "${pids[0]}" 2>/dev/null; then
    echo "Hasura exited during startup."
    exit 1
  fi
  sleep 2
done

# Scoped to Next.js: Hasura's CLI converts actions.graphql with a bundled Node binary
# that exits with status 4 when NODE_OPTIONS carries a heap flag.
(
  cd /app
  NODE_OPTIONS="${UI_NODE_OPTIONS:-}" PORT=3000 HOSTNAME=0.0.0.0 \
    exec /usr/local/bin/node apps/operator-ui/server.js
) &
pids+=($!)

set +e
wait -n "${pids[@]}"
status=$?
echo "A child process exited with status ${status}; stopping the container."
shutdown
exit "$status"
