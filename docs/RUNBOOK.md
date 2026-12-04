# Runbook

All commands run from the repo root on the monitoring host. Start with
`docker compose ps` and the **Stack Health** dashboard. Between them they answer most
"what is wrong" questions.

![Stack Health dashboard](img/stack-health.png)

In that capture, the red export-failure spike is a Tempo outage and the gap in
the ingest panel is a backup/restore drill.

## Incident workflow

1. Open **Stack Health** at the incident time. Check **Scrape Status**
   and **Collector Export Failures** before trusting application charts.
   A failed scrape or missing backend can hide the application's condition.
2. Find the affected project and environment in **Ingest by Project**.
   Open **Service Health**, then select the service. Keep the incident time
   range while comparing request rate, errors and latency.
   Check **Outside-in Probes** for HTTP probe status and sample age. A target
   with no recent result is not a failed probe. An empty table means Prometheus
   had no matching scrape target at the end of the selected time range.
3. Open **Logs** with the same project, environment and service. Expand an
   error or warning. Follow its `trace_id` link into Tempo when one exists.
   A log without a trace ID cannot open a correlated trace.
   Operators with the Editor role (see
   [changing the Cloudflare edge](#changing-the-cloudflare-edge)) can use
   **Search project traces** to search Tempo in Explore without a trace ID. The link carries the project, environment and time range.
4. After a repair, check fresh telemetry and current scrape status. Confirm
   the error rate falls with observed traffic and the alert resolves.
   An old healthy chart or an empty error panel does not prove recovery.

**Unknown** or **No data** means the query has no usable observations.
Check the selected filters, time range, telemetry age and backend status.
An idle service can have a zero request rate without a measurable error rate.
Availability measures successful requests among observed requests; it does
not measure wall-clock uptime.

A panel error means its query failed. Open the panel's inspection menu for
the error, then check that backend's container logs. Widening the time range
can find historical data, but does not establish current health.

## A service is down or misbehaving

```sh
docker compose ps                 # what's running, what's restarting
docker compose logs -f <service>  # follow logs (otel-collector, loki, tempo, prometheus, grafana)
just restart <service>
```

Two alerts point here. `TargetDown` fires after two minutes when Prometheus
cannot scrape a service. It scrapes every service, so the alert names the one
that went quiet. `OtelExportFailures` means the collector is up but a backend
is rejecting its data. Read that backend's logs, not the collector's.

## Disk filling up (`HostDiskSpaceLow`)

Retention is only partially size-bounded:

| Data | Time limit | Size limit |
| --- | --- | --- |
| Container stdout logs | none | json-file 10m × 3 per service |
| Prometheus TSDB | 30d | 15GB (`--storage.tsdb.retention.size`) |
| Loki chunks | 30d | none |
| Tempo blocks | 7d | none |

For evidence beyond raw metric retention, use the
[independent uptime reports](UPTIME-EVIDENCE.md). Their evidence directory lives
on a second host and needs its own backup; `just backup` does not include it.

Loki can still answer scrapes while refusing log writes. At 90% disk usage it
throttles writes to its write-ahead log. If the collector retries and Loki says
`Ingester is shutting down`, check `docker compose logs loki` for
`disk usage exceeded threshold, throttling writes` and check free space on the
filesystem that holds `loki_data`. Free space before retrying.

Loki and Tempo cannot cap their total size, so the disk alert at 80% is the
backstop. Two warnings fire earlier. `HostDiskFilling` means a 6-hour linear
fit says a filesystem is full within 3 days. `PrometheusCardinalityHigh`
means active series passed 30k, about 4x the baseline of ~7k with one spoke,
which is roughly 18 spokes of room at ~1,400 series each.
`PrometheusCardinalitySpike` means 5,000 series appeared in 30 minutes, far
faster than onboarding explains, so a label has most likely exploded. Series
count, not time, is what grows the TSDB.

When one fires:

1. Check the Filesystem panel on Stack Health.
2. Free space, or shorten a retention window:
   `retention_period` in `config/loki.yaml`, `block_retention` in
   `config/tempo.yaml`, or the `--storage.tsdb.retention.*` flags in
   `compose.yml`. Restart Loki or Tempo after a config change. After changing
   Prometheus command arguments, run `docker compose up -d prometheus` to
   recreate its container with the new retention settings.
3. If disk pressure keeps returning, move Loki and Tempo to object storage.
   The appendix of ADR 0001 describes the change.

Memory is bounded per service: every service has a `mem_limit` in
`compose.yml`, sized from observed usage. Raise it there if a component
legitimately grows into its ceiling.

## Alert reference

All alerts evaluate in Grafana (`config/grafana/alerting/`) and deliver to
`ALERT_WEBHOOK_URL` (with `Watchdog` pinging `HEARTBEAT_URL`). See the complete
[Alert catalog](#alert-catalog) below for all 18 provisioned rules and triage procedures.

## Backup and restore

```sh
just backup                # pauses stateful services for seconds, writes backups/monitoring-<ts>.tar.gz
just restore backups/monitoring-<ts>.tar.gz   # stops the stack, wipes volumes, restores
just up
```

Backups are crash-consistent. Restoring one is like recovering from a power
loss, which every component handles through its write-ahead log.

- The tarball is mode 0600 and contains secrets, including the Grafana
  database. Copy it off-host over a private channel.
- `just restore` refuses to run if the stack's volumes do not exist yet. On a
  fresh host, run `just up` once to create them, then restore.
- It covers the docker volumes only. The OpenTofu state for the Cloudflare
  edge is not in it. See "Where every secret lives" below.
- During the pause the collector buffers incoming telemetry for five minutes
  (`retry_on_failure.max_elapsed_time` in `config/otel-collector.yaml`). A
  backup that runs longer drops data. On large volumes, run it at a quiet
  hour.

Worst-case loss equals the interval between backups. Run it from a daily cron
on the host.

## Rotating secrets

- **OTLP token:** set the new `OTLP_AUTH_TOKEN` in `.env`, run
  `docker compose up -d otel-collector`, then update every sender's
  `OTEL_EXPORTER_OTLP_HEADERS`. Senders on the old token get 401s until
  updated. A running demo overlay is a sender too: re-run `just demo`.
  The token is shared, and the collector does not check `project` or `env`
  against the sender. Every project host can therefore spoof another
  project's labels.

  Bearer is the only scheme the collector accepts. The host Alloy agent does
  not receive OTLP. Application SDKs send directly to the collector.
- **Tunnel token:** rotate the tunnel secret in Cloudflare Zero Trust, then
  run `cd infra && tofu apply` to refresh the token data source, then read
  the new value with `tofu output -raw tunnel_token`. To rotate from code
  instead, run `tofu apply -replace=cloudflare_zero_trust_tunnel_cloudflared.monitoring`.
  That builds a new tunnel and repoints all three CNAMEs (grafana, otel, ntfy) at it, and ingestion and
  Grafana are unreachable for about a minute. Either way, put the new token
  in `CLOUDFLARE_TUNNEL_TOKEN` in `.env`, then `just up`.
- **Grafana admin password:** changing `GRAFANA_ADMIN_PASSWORD` only initializes
  a new database. To rotate an existing password, update its value in `.env`.
  Enter the same value at the prompt below; it stays out of shell history and
  process arguments:

  ```bash
  read -r -s -p 'New Grafana admin password: ' grafana_password
  printf '\n'
  printf '%s\n' "$grafana_password" | docker compose exec -T grafana grafana cli \
    --homepath /usr/share/grafana admin reset-admin-password --password-from-stdin
  unset grafana_password
  docker compose up -d grafana
  ```

  Confirm that a fresh login accepts the new password and rejects the old one.
- **Alert webhook and heartbeat URLs:** the URL is the credential. Mint a new
  topic or check at the provider, put it in `ALERT_WEBHOOK_URL` or
  `HEARTBEAT_URL`, then `docker compose up -d notification-relay`. Revoke the
  old capability URL at the provider after confirming delivery.
- **healthchecks.io API key:** regenerate it in the project's settings and
  set `HEALTHCHECKS_API_KEY` in `.env`. Only `bootstrap.sh` reads it, so
  nothing restarts.
- **Cloudflare API token:** it is never stored here. Create a new one with
  the same three permissions, revoke the old one, and export the new value
  before the next `tofu` run.

### Where every secret lives

Three gitignored files hold everything. `just backup` archives none of them,
but the tarball contains Grafana's database. New contact points contain only
internal relay routes; destination credentials live in the relay environment.
Backups made before the relay migration contain the old destination URLs.
Rotate those URLs when migrating and protect old backups until the URLs are
revoked. Copy `.env` and `infra/terraform.tfstate` off-host together with the
backups and treat all three the same way.

| Secret | Lives in | Comes from |
| --- | --- | --- |
| `OTLP_AUTH_TOKEN` | `.env` | `openssl rand -hex 32` |
| `GRAFANA_ADMIN_PASSWORD` | `.env` | you |
| `ALERT_WEBHOOK_URL`, `HEARTBEAT_URL` | `.env` | the notification provider |
| `HEALTHCHECKS_API_KEY` | `.env` | healthchecks.io project settings |
| `CLOUDFLARE_TUNNEL_TOKEN` | `.env` | `tofu output -raw tunnel_token` |
| `NTFY_BASE_URL` | `.env` (optional) | public ntfy hostname, e.g. `https://ntfy.example.com` |
| `CF_ACCESS_AUD` | `.env` (not secret, but paired) | `tofu output -raw grafana_access_aud` |
| Tunnel secret, API responses | `infra/terraform.tfstate` | written by every `tofu apply` |
| `CLOUDFLARE_API_TOKEN` | your shell, per session | Cloudflare dashboard |

`infra/terraform.tfvars` holds identifiers only (account, zone, domain, the
Access email list). It is gitignored for privacy, not because it holds a
credential.

## Alert catalog

Eighteen alert rules guard the stack and reporting spokes across seven alert groups in the Stack alerts folder.
The PromQL threshold evaluates instant expressions; a rule fires when its
comparison stays true for the duration of `for`:

| Rule | Group | Severity | For | Trigger & Intent |
| --- | --- | --- | --- | --- |
| `Watchdog` | meta | none | 0m | Heartbeat while Grafana scrapes succeed and recent notification deliveries have not failed. |
| `AlertDeliveryFailing` | meta | critical | 10m | Grafana failing to deliver webhook notifications. |
| `TargetDown` | stack-health | critical | 2m | Prometheus cannot scrape an internal job target (`up == 0`). |
| `OtelExportFailures` | stack-health | warning | 5m | OTel Collector failing to export spans, metrics, or logs. |
| `BlackboxProbeFailed` | service-red | critical | 2m | Outside-in HTTP probe failed for an endpoint (`probe_success == 0`). |
| `ErrorBudgetBurnFast` | service-red | critical | 2m | 14.4x burn rate (2% of 30d 99.5% SLO consumed in 1h; short 5m + long 1h). |
| `ErrorBudgetBurnSlow` | service-red | warning | 15m | 6x burn rate (5% of 30d 99.5% SLO consumed in 6h; short 30m + long 6h). |
| `HighErrorRate` | service-red | warning | 5m | Over 5% 5xx HTTP response codes on a service over 5 minutes. |
| `HighLatencyP99` | service-red | warning | 5m | Slowest 1% of requests exceed 2 seconds over 5 minutes. |
| `HostDiskSpaceLow` | capacity | warning | 15m | Storage volume under 20% free space. |
| `HostDiskFilling` | capacity | warning | 30m | Linear fit predicts volume exhaust within 3 days. |
| `HostMemoryHigh` | capacity | warning | 15m | Host RAM over 90% utilized for 15 minutes. |
| `PrometheusCardinalityHigh` | capacity | warning | 30m | Active series exceed 30,000 threshold (~18 spokes baseline). |
| `PrometheusCardinalitySpike` | capacity | warning | 15m | Head series spike by >5,000 in 30 minutes. |
| `ContainerRestarting` | container-lifecycle | warning | 10m | Container restarts >3 times within 1 hour. |
| `ContainerOOMKilled` | container-lifecycle | warning | 0m | Container terminated by host kernel OOM killer. |
| `ProjectTelemetrySilent` | spoke | critical | 15m | Spoke service stopped shipping OTel telemetry. |
| `ProjectsUncovered` | _coverage | warning | 15m | Telemetry received from unlisted project; register in projects.yaml. For `unknown` or `invalid`, fix the sender instead. |

## Alert delivery

Grafana evaluates and delivers the rules. Rules, contact points, and the
routing tree are provisioned from `config/grafana/alerting/`, so the UI shows
them read-only. Edit the YAML.

- `ALERT_WEBHOOK_URL` receives all alerts except Watchdog.
- `HEARTBEAT_URL` receives `Watchdog` every five minutes while delivery is healthy.
  Point it at a dead man's switch that raises the alarm when pings stop.

The internal `notification-relay` owns both destination URLs. Grafana stores
only `http://notification-relay:8080/alerts` and `/heartbeat`, so its Viewer
contact point API cannot disclose destination credentials. The relay has no
published port and its private network is separate from tunnel ingress. Only
trusted stack services may call it; this does not isolate a compromised
Grafana administrator or container. Keep the ntfy publisher account write-only.
The relay forwards POST JSON with a 1 MiB body limit and a five-second socket
timeout, refuses redirects, and reports delivery errors to Grafana without
returning provider bodies or credentials. An empty destination returns 503.
With the tunnel overlay active, `just up` refuses to start without both URLs.
`AlertDeliveryFailing` fires if a configured notifier fails to deliver alerts.
Watchdog stops after a notification failure or a failed Grafana scrape. It resumes
when scraping is healthy and notification failures leave the ten-minute query
window. A failed channel can therefore trigger the external check even when
Grafana itself is running. Resolved Watchdog notifications are disabled so they
cannot send a misleading recovery ping. Check the failed destination before
trusting resumed heartbeats; a quiet channel has no new delivery attempts to prove
its recovery.

When migrating from direct delivery, set both destination URLs and run
`just up` to apply the tunnel guards and provision the relay and Grafana routes.
Verify that both destinations receive notifications before rotating the old URLs.

After changing either variable, run
`docker compose up -d notification-relay`. A plain `restart` keeps the old environment. Compose rebuilds a container's
environment only on `up`.

### Self-hosted alert delivery with ntfy

Alert bodies carry infrastructure detail — hostnames, mount points, job names,
and environment tags. A public hosted push service where topic names are the
only protection allows anyone who discovers the topic to eavesdrop or forge
alerts.

The monitoring stack includes a self-hosted `ntfy` service running behind
Cloudflare Tunnel with strict zero-trust authentication (`auth-default-access: "deny-all"`):

```text
+------------------------------------------------------------------+
| Monitoring Host                                                  |
|                                                                  |
|   Grafana --> notification-relay --> ntfy                         |
|              (publisher credentials)       |                     |
|                                                     [auth.db]    |
|                                                          ^       |
|                                                          |       |
|   cloudflared <---(https://ntfy.example.com)-------------+       |
|   (tunnel)                                                       |
+-------^----------------------------------------------------------+
        |
   Mobile / Web client (authenticated subscriber)
```

#### 1. Create the Grafana publisher user

Generate a password and add the user inside the container:

```sh
docker compose exec -e NTFY_PASSWORD="<grafana-secret>" ntfy ntfy user add grafana
docker compose exec ntfy ntfy access grafana alerts write-only
```

#### 2. Configure the notification relay

Point `ALERT_WEBHOOK_URL` in `.env` to the local ntfy instance using native
message templating (`?tpl=1`):

```sh
ALERT_WEBHOOK_URL=http://grafana:<grafana-secret>@ntfy:80/alerts?tpl=1&title={{or .commonAnnotations.summary .groupLabels.alertname}}&message={{or .commonAnnotations.description .commonAnnotations.summary "Alert firing"}}
```

Apply the change to the relay:

```sh
docker compose up -d notification-relay
```

#### 3. Create subscriber users for operators

Each team member gets their own account with read-only access to the alerts topic:

```sh
docker compose exec -e NTFY_PASSWORD="<user-secret>" ntfy ntfy user add simon
docker compose exec ntfy ntfy access simon alerts read-only
```

#### 4. Subscribe from phone or desktop

Operators subscribe to `https://ntfy.<domain>/alerts` using the ntfy mobile app
(iOS / Android) or web UI, authenticating with their username and password.
Do NOT put the ntfy domain behind Cloudflare Access SSO: mobile push clients
cannot complete the browser-based OAuth flow, breaking notifications silently.
ntfy's internal credentials over TLS provide the access boundary.

## Changing the Cloudflare edge

The tunnel, its ingress rules, both DNS records, and the Access policy in
front of Grafana are all OpenTofu in `infra/`. Change them there, not in the
Zero Trust dashboard. The next apply reverts anything clicked in by hand.

```sh
just infra-validate                 # tofu init + validate, in a container
cd infra                           # needs CLOUDFLARE_API_TOKEN exported
tofu plan
tofu apply
```

- **Granting or revoking Grafana access:** edit `grafana_allowed_emails` in
  `infra/terraform.tfvars` and apply. That list is the entire allowlist. A
  removed address keeps working until its Access session expires (24h). For
  an urgent revocation, also revoke the session in Zero Trust. The variable
  rejects an empty list, which would lock everyone out. Before adding people,
  check your plan's Zero Trust seat limit in the Cloudflare dashboard.
- **Per-user Grafana logins:** by default everyone who clears Access shares
  the admin password. Set `GRAFANA_JWT_AUTH=true`,
  `CF_ACCESS_TEAM_DOMAIN=<team>`, and `CF_ACCESS_AUD` (from
  `tofu output -raw grafana_access_aud`) in `.env`. Grafana then verifies
  the Access JWT. New accounts start as Viewer. After an operator signs in,
  a Grafana admin can change that account's organization role to Editor to
  enable Explore. Editor also lets the account edit dashboards, add alert
  rules and contact points (including webhooks to any URL Grafana can
  reach), and add silences that mute critical alerts. The provisioned rules
  and notification policies stay locked. Give it to trusted operators only.
  Grafana preserves manual role assignments on later logins, so when an
  operator leaves, set the account back to Viewer, remove them from
  `grafana_allowed_emails` and revoke their Access session (see granting or
  revoking Grafana access above). Verify Explore works for the
  operator and stays unavailable to a Viewer. Viewer can still query data
  sources in the same organization.
  The aud pin is required. The JWK set is team-wide, so without it a token
  minted for any other Access app in the team would be accepted here.
- **Adding a hostname:** add an `ingress` entry pointing at the service's
  container port, plus a matching `cloudflare_dns_record`. The catch-all
  `http_status:404` entry stays last, or it swallows everything after it.
- **First apply against an edge built by hand:** an empty state plans the
  existing tunnel, DNS records, and Access app as "create", and applying
  that mints duplicates. Run `infra/generate-imports.sh > infra/imports.tf`
  first, check the plan reads 0 to add for the imported resources, apply,
  then delete `imports.tf`.
- **State lives on this host only, and it is a secret.** It stores the
  tunnel secret and every API response in plain text. Copy
  `infra/terraform.tfstate` off-host next to the backups. Losing it orphans
  the Cloudflare resources: they keep running, but the next apply creates
  duplicates. Recovery is the same import path as the first apply above,
  `infra/generate-imports.sh > infra/imports.tf`, which reads the live objects
  back out of the Cloudflare API and adopts them into a fresh state.

## Production host deployment and pre-flight guards

In production, run the tunnel overlay alongside the core compose file:

```sh
test -e .env || install -m 600 .env.example .env
# Edit .env and set COMPOSE_FILE=compose.yml:compose.tunnel.yml
just up
just check
```

When the tunnel overlay is active, `just up` and `just restart` validate critical security settings before starting:

- **`OTLP_AUTH_TOKEN`**: Refuses the default `local-dev-token`. Generate one with `openssl rand -hex 32`.
- **`GRAFANA_ADMIN_PASSWORD`**: Refuses `change-me`. Set a strong password.
- **`GRAFANA_ROOT_URL`**: Must match the `https://` tunnel hostname for Grafana.
- **`GRAFANA_COOKIE_SECURE=true`**: Required when Grafana runs behind an HTTPS tunnel.
- **`ALERT_WEBHOOK_URL`**: Cannot be empty when exposing the stack; the relay needs an alert destination.
- **`NTFY_BASE_URL`**: Must be an https:// URL when exposing ntfy via tunnel.
- **`GRAFANA_JWT_AUTH=true`**: Requires both `CF_ACCESS_TEAM_DOMAIN` and `CF_ACCESS_AUD` set.
- **File permissions**: Refuses to start if `.env`, `infra/terraform.tfvars`, or Terraform state files are readable by other users (mode must be `0600`).
- **`HEARTBEAT_URL`**: Cannot be empty when exposing the stack; the relay needs a heartbeat destination.

### Verification commands

| Command | Action |
| --- | --- |
| `just lint` | Runs static checks (Compose, alert templates, YAML, workflows, shell, Python, JSON), plus secret-scan and browser RUM regression tests. |
| `just validate` | Validates each service config with its respective tool container. |
| `just check` | Checks the default Compose file and shell scripts, then runs `just lint` and `just validate`. |
| `just smoke` | Boots an isolated copy of the stack and asserts ingestion, storage, and query APIs end-to-end. |
| `just restore-check` | Verifies backup snapshot creation and restoration against the smoke stack. |
| `just overlay-check` | Checks both CML overlay renders, tagged updates, SDK environment expansion, and rendered Alloy configs. |
| `just probe-add` | Registers an outside-in HTTP/S probe target in `config/targets/probes.yaml`. |
| `just hooks` | Installs pre-commit checks for secrets and citations, commit-msg checks for the title and sign-off, and pre-push validation. |

## Storage architecture and S3 migration

Telemetry persists to local Docker volumes managed by `docker compose`:

- `loki_data`: Loki log chunks.
- `tempo_data`: Tempo trace blocks.
- `prometheus_data`: Prometheus time-series metrics.
- `grafana_data`: Dashboard definitions and alert state.
- `ntfy_data`: SQLite user database and message cache for ntfy.
- `otel_queue`: Ephemeral collector export buffer (skipped during backups).

Create volume snapshots using `just backup`, which creates a timestamped archive in `backups/`.

### Migrating to S3 object storage

When local disk space no longer accommodates Loki or Tempo retention:

1. Provision S3-compatible buckets for logs and traces (e.g. AWS S3, Cloudflare R2, MinIO).
2. Update `config/loki.yaml` storage schema to use `s3` object storage.
3. Update `config/tempo.yaml` storage block with bucket and endpoint configuration.
4. Restart services with `just restart loki` and `just restart tempo`.
See the appendix of [ADR 0001](adr/0001-observability-stack.md) for detailed configuration snippets.

## Cutting a release

`bootstrap.sh` selects the highest stable `vX.Y.Z` tag reachable from the checkout.
It can select that tag before a GitHub release exists.
Restrict tag creation, updates and deletion to release maintainers with a GitHub
tag ruleset covering every tag bootstrap can select. The tag supplies the release
workflow and verification script, so anyone who can create a tag can change the
checks that run for it.

1. Add the maintainer's SSH signing public key to `.github/allowed_signers` on
   `main` before the first signed release. Configure Git to sign tags with that key.
2. Put upgrade instructions for spokes under `Upgrade` in `[Unreleased]`. On a
   release branch, run `just release X.Y.Z` to cut the changelog. Review the
   complete release diff and run `just review-stamp` on the reviewed commit.
   Merge the release and stamp, update local `main`, then run `just release X.Y.Z`
   to sign and push `vX.Y.Z`. CI runs `just check`, verifies the tag signature against the
   allowed keys on the default branch and publishes that version's changelog section.
3. Deploy the hub (below). Each spoke repo then takes the tag with
   `copier update --vcs-ref=vx.y.z` and the answers file of each layer it
   carries; [templates/README.md](../templates/README.md#upgrading-a-spoke)
   has the steps.

## Updating the hub template

The default Compose file, `compose.yaml`, is a symlink to the hub in `compose.yml`.
Keep hub operations in `just/local.just`.

The weekly Copier workflow reads `.copier-answers.yml` and proposes changes on
`chore/copier-update`. Run `copier update --answers-file .copier-answers.yml` in a
clean hub checkout to review an update locally. The root `copier.yml` publishes the
spoke layers. The hub consumes only the base template.

Enable the update App only for templates whose release process you trust.
An App-created pull request can run its proposed workflows with repository
credentials before anyone merges it. Keep the built-in token and review workflow
changes manually when the template does not meet that requirement.

For automatic PRs that change workflows, restrict the `copier-update` GitHub
environment to `main`. Give the update App access to this repository, with write
access to contents, pull requests and workflows. Set the environment variable
`COPIER_UPDATE_CLIENT_ID` and the environment secret `COPIER_UPDATE_PRIVATE_KEY`.
With the built-in token, workflow changes open an issue for a manual update.
Other updates need GitHub Actions permission to create pull requests. See the
[template update guide](https://github.com/simonvanlierde/project-templates/blob/v0.19.0/docs/updates.md#the-update-app).

## Upgrading images

Dependabot opens PRs that bump the pinned versions, and CI runs `just validate`
and `just smoke` on each one. The validators read their image versions from
`compose.yml`, so every bump is checked with the exact binaries the stack
will run. Patch bumps arrive grouped. A minor or major comes on its own, so a
red PR names the one image that broke.

Dependabot also watches the Cloudflare provider in `infra/`. Those PRs need
one manual step: it bumps the constraint in `main.tf` but not the hashes in
`.terraform.lock.hcl`. Check the branch out, run `cd infra && tofu init
-upgrade`, then `just infra-validate` and `tofu plan` against the real
account. Only a plan proves the provider still maps the config to the same
resources.

Nothing watches the tool images pinned in `just/local.just` (yamllint, yamlfmt,
ruff, gitleaks, OpenTofu, jq, Node) and `just/docker.just` (shellcheck,
shfmt). Bump those by hand.
Node runs the browser RUM regression tests inside a container; contributors
do not need a local Node installation.
The backup recipes reuse the alpine image of `otel-queue-init` in
`compose.yml`.

After merging, on the host:

```sh
git pull && docker compose pull && just up
```

`just up` adds the exposure guards, but a plain `docker compose up -d` is now
safe too: the `otel-queue-init` service chowns the collector's queue volume to
uid 10001 before the collector starts.
