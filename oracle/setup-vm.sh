#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Contributors to the CitrineOS Project
#
# SPDX-License-Identifier: Apache-2.0
#
# One-time setup for an Oracle Cloud Ubuntu VM (tested target: Canonical Ubuntu 24.04 on
# the Ampere A1 shape). Installs Docker and opens 80/443 in the host firewall. Safe to
# re-run. Usage: sudo ./oracle/setup-vm.sh
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Run with sudo." >&2
  exit 1
fi

apt-get update
apt-get install -y docker.io docker-compose-v2 docker-buildx git iptables-persistent

systemctl enable --now docker

if [ -n "${SUDO_USER:-}" ] && ! id -nG "$SUDO_USER" | grep -qw docker; then
  usermod -aG docker "$SUDO_USER"
  echo "Added $SUDO_USER to the docker group; log out and back in for it to apply."
fi

# Oracle's Ubuntu images ship /etc/iptables/rules.v4 with a REJECT at the end of INPUT that
# allows only SSH. Insert the ACME/HTTPS ports above that REJECT and persist them.
open_port() {
  local proto=$1 port=$2
  if iptables -C INPUT -p "$proto" --dport "$port" -m state --state NEW -j ACCEPT 2>/dev/null; then
    return
  fi
  local pos
  pos=$(iptables -L INPUT --line-numbers | awk '/REJECT/ {print $1; exit}')
  iptables -I INPUT "${pos:-1}" -p "$proto" --dport "$port" -m state --state NEW -j ACCEPT
}
open_port tcp 80
open_port tcp 443
open_port udp 443
netfilter-persistent save

echo
echo "Docker $(docker version --format '{{.Server.Version}}') is installed and ports 80/443 are open on the host."
echo "Also allow them in the VCN: Networking > Virtual cloud networks > your VCN > Security Lists >"
echo "Default Security List > Add Ingress Rules: source 0.0.0.0/0, TCP 80 and 443, UDP 443."
