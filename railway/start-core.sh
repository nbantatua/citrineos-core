#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail

# Both processes run as children so that if either one dies the container exits and
# Railway's restart policy brings the pair back together, instead of leaving the OCPP
# server running against a dead broker.

pids=()

shutdown() {
  for pid in "${pids[@]}"; do kill -TERM "$pid" 2>/dev/null || true; done
  wait || true
}
trap shutdown TERM INT

if [ "${EMBEDDED_RABBITMQ:-true}" = "true" ]; then
  ulimit -n 65536 || true

  mkdir -p /etc/rabbitmq
  cat > /etc/rabbitmq/rabbitmq-env.conf <<EOF
NODENAME=rabbit@localhost
LOGS=-
EOF
  # Erlang busy-waits idle schedulers by default; on Railway that is billed CPU.
  # One scheduler and no busy-wait keeps an idle broker near 0% CPU.
  echo 'SERVER_ADDITIONAL_ERL_ARGS="+S 1:1 +sbwt none +sbwtdcpu none +sbwtdio none"' \
    >> /etc/rabbitmq/rabbitmq-env.conf
  # The absolute watermark keeps the broker's share of the 512 MB service predictable.
  # Above it RabbitMQ blocks publishers rather than growing until the container is killed.
  cat > /etc/rabbitmq/rabbitmq.conf <<EOF
listeners.tcp.default = 127.0.0.1:5672
vm_memory_high_watermark.absolute = ${RABBITMQ_MEMORY_LIMIT:-160MiB}
disk_free_limit.absolute = 50MB
EOF
  echo "[]." > /etc/rabbitmq/enabled_plugins

  rabbitmq-server &
  pids+=($!)

  for i in $(seq 1 60); do
    if ! kill -0 "${pids[0]}" 2>/dev/null; then
      echo "RabbitMQ exited during startup."
      exit 1
    fi
    if (echo > /dev/tcp/127.0.0.1/5672) >/dev/null 2>&1; then
      echo "RabbitMQ ready after ~$((i * 2))s"
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "Timed out waiting for RabbitMQ on 127.0.0.1:5672"
      exit 1
    fi
    sleep 2
  done

  export CITRINEOS_MESSAGEBROKER_AMQP_URL="${CITRINEOS_MESSAGEBROKER_AMQP_URL:-amqp://guest:guest@127.0.0.1:5672}"
fi

# entrypoint.sh runs migrations and partition provisioning, then execs node.
"${APP_DIR}/entrypoint.sh" &
pids+=($!)

set +e
wait -n "${pids[@]}"
status=$?
echo "A child process exited with status ${status}; stopping the container."
shutdown
exit "$status"
