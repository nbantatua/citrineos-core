# Deploying CitrineOS on Railway

Three Railway services, which is the Free plan's limit:

| Service        | Source                             | Runs                                   | Public domains                              |
| -------------- | ---------------------------------- | -------------------------------------- | ------------------------------------------- |
| `postgis`      | Docker image `postgis/postgis:16-3.5` | PostgreSQL + PostGIS                | none (private network only)                 |
| `citrine-core` | this repo, `railway/core.railway.json` | OCPP server (`APP_NAME=all`) + RabbitMQ | `:8080` HTTP API, `:8081` OCPP profile 0, `:8082` OCPP profile 1 |
| `citrine-ui`   | this repo, `railway/ui.railway.json`   | Hasura + operator UI                | `:3000` UI, `:8090` Hasura                  |

Railway's default Postgres image does not include PostGIS, and the migrations need it
(the `coordinates` columns are PostGIS points), so deploy `postgis/postgis` as an image.

## Test locally first

[.devcontainer/compose.yaml](../.devcontainer/compose.yaml) runs the same three services with Railway's limits
(1 vCPU, no swap; 512 MB for `postgis` and `citrine-core`, 1 GB for `citrine-ui`, which does not fit in 512 MB),
so an out-of-memory kill shows up locally before you deploy. In VS Code, run
**Dev Containers: Reopen in Container**; or, without VS Code, `docker compose -f .devcontainer/compose.yaml up --build`.

Then, from the container's terminal:

```sh
docker stats --no-stream   # memory used against the 512 MiB limit
docker inspect -f '{{.Name}} OOMKilled={{.State.OOMKilled}} restarts={{.RestartCount}}' \
  $(docker ps -aq --filter label=com.docker.compose.project=citrineos-railway)
```

The UI is at http://localhost:3000, the API at http://localhost:8080/docs, and stations connect to
`ws://localhost:8081/<stationId>`. Leave it running under a charger simulator for a while before you trust
the numbers: idle memory is not peak memory.

## 1. `postgis`

- New service, then **Docker Image**: `postgis/postgis:16-3.5`.
- Add a volume mounted at `/var/lib/postgresql/data`.
- Variables:

  ```
  POSTGRES_DB=citrine
  POSTGRES_USER=citrine
  POSTGRES_PASSWORD=<generate one>
  PGDATA=/var/lib/postgresql/data/pgdata
  ```

## 2. `citrine-core`

- New service from this GitHub repo. In **Settings**, set the config-as-code path to
  `railway/core.railway.json`. Leave the root directory empty: both Dockerfiles build from the repo root.
- Variables:

  ```
  PORT=8080
  CITRINEOS_DATABASE_HOST=${{postgis.RAILWAY_PRIVATE_DOMAIN}}
  CITRINEOS_DATABASE_USERNAME=${{postgis.POSTGRES_USER}}
  CITRINEOS_DATABASE_PASSWORD=${{postgis.POSTGRES_PASSWORD}}
  CITRINEOS_DATABASE_DATABASE=${{postgis.POSTGRES_DB}}
  CITRINEOS_TIMEOUTS_MAXCALLLENGTHSECONDS=20
  ```

  `PORT` tells Railway's healthcheck to probe `/health/ready` on 8080. The image already sets
  everything else (see `core.Dockerfile`).

- **Networking**: generate three domains, with target ports 8080, 8081 and 8082.
  Stations connect to `wss://<8082-domain>/<stationId>` (basic auth) or `wss://<8081-domain>/<stationId>`
  (no auth, unknown stations accepted: for testing only).

To use an external broker instead of the embedded one (frees about 120 MiB), set
`EMBEDDED_RABBITMQ=false` and `CITRINEOS_MESSAGEBROKER_AMQP_URL=amqps://...`.

## 3. `citrine-ui`

- New service from this repo, config-as-code path `railway/ui.railway.json`.
- Generate two domains first (target ports 3000 and 8090): the UI's build needs the URLs.
- Variables:

  ```
  HASURA_GRAPHQL_DATABASE_URL=postgres://${{postgis.POSTGRES_USER}}:${{postgis.POSTGRES_PASSWORD}}@${{postgis.RAILWAY_PRIVATE_DOMAIN}}:5432/${{postgis.POSTGRES_DB}}
  HASURA_GRAPHQL_ADMIN_SECRET=<generate one>
  HASURA_ADMIN_SECRET=${{HASURA_GRAPHQL_ADMIN_SECRET}}
  CORE_READY_URL=http://${{citrine-core.RAILWAY_PRIVATE_DOMAIN}}:8080/health/ready

  NEXT_PUBLIC_API_URL=https://<8090-domain>/v1/graphql
  NEXT_PUBLIC_WS_URL=wss://<8090-domain>/v1/graphql
  NEXT_PUBLIC_CITRINE_CORE_URL=https://<core 8080-domain>
  NEXT_PUBLIC_ADMIN_EMAIL=admin@citrineos.com
  ADMIN_PASSWORD=<choose one>
  NEXTAUTH_URL=https://<3000-domain>
  NEXTAUTH_SECRET=<generate one>
  ```

  Changing a `NEXT_PUBLIC_*` value needs a redeploy, not a restart: Next.js bakes them in at build time.

## Will it fit? Measured memory

Measured with the local stack above (Docker 29, `docker stats`), each service held to Railway's limits, with
one simulated station booted over OCPP 2.0.1. The Free plan caps each service at **512 MB**; the 30-day trial
allows 1 GB.

| Service        | Startup peak | Steady    | At 512 MB                                           |
| -------------- | ------------ | --------- | --------------------------------------------------- |
| `postgis`      | –            | 50–75 MiB | fits                                                |
| `citrine-core` | –            | ~285 MiB  | fits (Node ~230 MiB RSS, RabbitMQ ~120 MiB RSS)     |
| `citrine-ui`   | **812 MiB**  | ~415 MiB  | **OOM-killed on every start** (exit 137, 10 restarts) |

The UI service's peak is Hasura applying its metadata: the migrations image starts a temporary engine plus
the CLI, about 700 MiB for Hasura alone. Things that did not get it under 512 MB:

- `GHCRTS=-N1`/`-N2` (fewer runtime capabilities): peak 645–658 MiB.
- Applying metadata to the main engine instead of a temporary one: peak 537 MiB, then it stays at 451 MiB.
- A plain restart with metadata already in the database still costs ~300 MiB for Hasura before Next.js
  (105–180 MiB).

So on the **Free plan only `postgis` and `citrine-core` run**. That is a working CSMS (stations, the HTTP API
and its Swagger UI at `/docs`), without the operator UI. The full stack needs the trial or the Hobby plan.

## Will it stay up? Cost

Railway bills used RAM at about $10/GB-month and CPU at about $20/vCPU-month. Idle CPU measured under 2% per
service, so RAM is the cost:

- **Free plan, core + postgis** (~360 MiB): about **$3.5–4/month**, inside the $5 credit.
- **Hobby plan, full stack** (~790 MiB steady): about **$8/month** of usage; the $5 subscription counts toward
  it, so about $8 a month in total.
- **Trial**: the full stack fits its 1 GB per service, until the one-time $5 credit or the 30 days run out.

## Known limits

- **No TLS security profiles 2 and 3.** Railway terminates TLS at its edge, so the server never sees the
  station's client certificate. `websocket-servers.json` here defines only profiles 0 and 1; over a Railway
  domain, profile 1 is still encrypted on the wire (wss).
- **The core API is effectively open.** `auth.mode` defaults to `localDev`, which mints its own tokens. Before
  real stations connect, switch to `CITRINEOS_AUTH_MODE=jwt` with an identity provider, or do not generate the
  8080 domain (the UI's direct calls to the core then stop working).
- **Files on `dist/assets` do not persist.** Certificates and runtime edits to the websocket config are lost on
  redeploy. Use `CITRINEOS_FILEACCESS_TYPE=s3` with an S3-compatible bucket if that matters.
- **Private networking must reach IPv4.** The core binds `0.0.0.0`. Projects created before Railway's
  dual-stack private network were IPv6-only; there, `CORE_READY_URL` never answers and `citrine-ui` waits
  10 minutes before starting Hasura anyway.
- **The embedded broker keeps no state across restarts.** Messages in flight when the container restarts are lost.
