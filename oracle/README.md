# Deploying CitrineOS on an Oracle Cloud Always Free VM

The whole stack on one VM, built from this checkout: PostgreSQL + PostGIS, RabbitMQ, the OCPP server, Hasura,
the operator UI, and Caddy for HTTPS. Every image is multi-arch, so it runs on Oracle's free Ampere (arm64)
shape.

| File                     | Purpose                                                                     |
| ------------------------ | --------------------------------------------------------------------------- |
| `compose.yaml`           | The stack. Only Caddy publishes ports (80, 443).                            |
| `postgis.Dockerfile`     | Official `postgres:16` + PostGIS from apt: `postgis/postgis` is amd64-only  |
| `postgis-init.sql`       | Creates the `postgis` extension at first start; the migrations need it      |
| `operator-ui.Dockerfile` | The UI build, taking its public URLs as build arguments                     |
| `Caddyfile`              | `ui.`, `api.`, `hasura.` and `ocpp.` under `BASE_DOMAIN`, with automatic TLS |
| `.env.example`           | Secrets and the domain; copy to `oracle/.env`, which git ignores           |
| `setup-vm.sh`            | Installs Docker on the VM and opens 80/443 in the host firewall             |

## Sizing

Measured on x86 with this compose file, idle with one station: about 1.2 GiB in total (core 470 MiB, Hasura
330, RabbitMQ 185, Postgres 115, UI 105, Caddy 17), and Hasura briefly reaches ~700 MiB on its own while it
applies metadata. The free Ampere allowance (2 OCPU / 12 GB on free-tier accounts since June 2026, 4 / 24 on
pay-as-you-go) has ample room; the build is what takes time on 2 cores.

## 1. Create the VM

1. Sign up at https://signup.cloud.oracle.com/ ([what's free](https://www.oracle.com/cloud/free/)). The home
   region is permanent, and Always Free resources only run there. Pick one close to your stations.
2. **Compute > Instances > Create instance**:
   - Image: **Canonical Ubuntu 24.04**.
   - Shape: **Ampere > VM.Standard.A1.Flex**, 2 OCPU and 12 GB (within the free allowance).
   - Add your SSH public key.
   - If creation fails with "Out of host capacity", retry later or pick another availability domain.
3. Allow web traffic in the VCN: **Networking > Virtual cloud networks > (your VCN) > Security Lists > Default
   Security List > Add Ingress Rules**, source `0.0.0.0/0`: TCP 80, TCP 443, UDP 443.

## 2. Prepare the VM

```sh
ssh ubuntu@<public-ip>
git clone <your fork of citrineos-core> && cd citrineos-core
sudo ./oracle/setup-vm.sh
exit   # log back in so the docker group applies
```

## 3. Configure

```sh
cp oracle/.env.example oracle/.env
nano oracle/.env
```

- `BASE_DOMAIN`: with your own domain, create DNS A records for `ui`, `api`, `hasura` and `ocpp` (or a wildcard)
  pointing at the VM. Without one, use `<ip-with-dashes>.sslip.io` (for 203.0.113.10:
  `203-0-113-10.sslip.io`); sslip.io answers every subdomain with that IP and needs no setup.
- Secrets: `openssl rand -hex 24` for each.

## 4. Start

```sh
docker compose -f oracle/compose.yaml --env-file oracle/.env up -d --build
docker compose -f oracle/compose.yaml --env-file oracle/.env ps
```

The first build compiles the monorepo twice (server and UI); on 2 OCPU allow 20–40 minutes. Then:

| URL                                   | What                                                           |
| ------------------------------------- | -------------------------------------------------------------- |
| `https://ui.<BASE_DOMAIN>`            | Operator UI (`ADMIN_EMAIL` / `ADMIN_PASSWORD`)                 |
| `https://api.<BASE_DOMAIN>/docs`      | Core HTTP API and Swagger UI                                   |
| `https://hasura.<BASE_DOMAIN>`        | GraphQL API used by the UI (console disabled)                  |
| `wss://ocpp.<BASE_DOMAIN>/<stationId>` | Charging stations, security profile 1 (basic auth)            |

For a quick simulator test without provisioning station credentials, uncomment the `ocpp-open` block in the
`Caddyfile` (profile 0, unknown stations accepted) and `docker compose ... restart caddy`. Comment it out again
afterwards.

## Operating it

- **Update**: `git pull`, then the `up -d --build` command again. Migrations run on the core's start.
- **Logs**: `docker compose -f oracle/compose.yaml --env-file oracle/.env logs -f citrine`.
- **Back up the database**:
  `docker compose -f oracle/compose.yaml --env-file oracle/.env exec postgis pg_dump -U citrine -Fc citrine > citrine-$(date +%F).dump`.
  Oracle gives 200 GB of free block storage, but a copy off the VM is the one that survives losing it.
- **Moving data from an x86 database**: use `pg_dump` / `pg_restore`, not the data directory. A data directory is
  not guaranteed to be portable across CPU architectures.
- **PostGIS upgrades**: rebuilding `postgis` installs the newest PostGIS 3.x from apt (3.7 as of December 2026;
  `postgis/postgis:16-3.5` gave 3.5). The existing database keeps its extension version until you run
  `docker compose ... exec postgis psql -U citrine -d citrine -c 'ALTER EXTENSION postgis UPDATE;'`.
  To change the Postgres major version, change `PG_MAJOR` in `compose.yaml` and dump/restore.

## Known limits

- **The core API is effectively open.** `auth.mode` defaults to `localDev`, which mints its own tokens, and
  `api.` is public because the UI calls it from the browser. Configure `CITRINEOS_AUTH_MODE=jwt` with an identity
  provider before real stations depend on this.
- **The UI authenticates to Hasura with the admin secret** (the upstream default when `HASURA_ADMIN_SECRET` is
  set). Anyone who can use the UI has full GraphQL access.
- **Security profiles 2 and 3 are not exposed.** Caddy terminates TLS, so the server never sees a station's
  client certificate. Profile 3 (mTLS) needs the core's 8444 published directly with real certificates in
  `dist/assets/certificates`; the bundled ones are test material.
- **Files under `dist/assets` do not persist** across rebuilds (generated certificates, runtime edits to the
  websocket config).
- **Oracle may reclaim idle Always Free VMs.** A running CSMS is rarely idle by Oracle's measure (CPU, network
  and memory), but upgrading the account to pay-as-you-go removes the policy while keeping the free allowance.
