# Changelog

Notable changes to this stack. Format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[SemVer](https://semver.org/).

## [Unreleased]

## [0.7.0] - 2026-12-04

### Upgrade

- Before upgrading the hub, check that every sender's `project` and `env` match
  `[a-z0-9][a-z0-9-]*`: `count by (project, env) ({__name__=~"telemetry_(datapoints|logs|spans)_total"})` in
  Prometheus lists them. A sender with any other value reports as `invalid` after the
  upgrade, and its project alerts as silent.

### Added

- Append `:metrics-only` to a `stacks` mapping (`worker=example-worker/staging:metrics-only`)
  to ship a stack's container metrics without its stdout logs. Remove the suffix before
  rolling a host back below 0.7.0; older templates reject it. See the
  [host overlay setup](templates/README.md#onboarding-a-project-and-its-machine).
- During an incident, check outside-in HTTP probe status and sample age, and
  search a project's traces in Tempo without a trace ID. Project and environment
  filters keep projects that went silent earlier in the time range. See the
  [incident workflow](docs/RUNBOOK.md#incident-workflow).
- A Grafana admin can give a Cloudflare Access operator the Editor role to enable
  Explore; Grafana keeps that role on later logins. See
  [changing the Cloudflare edge](docs/RUNBOOK.md#changing-the-cloudflare-edge).
- A [roadmap](docs/roadmap.md) of the work planned for the hub and spokes.

### Security

- The hub records a `project` or `env` value outside `[a-z0-9][a-z0-9-]*` as `invalid`,
  so a sender can't break the dashboard queries and links those labels feed. See the
  [naming conventions](docs/ONBOARDING.md#required-naming-conventions).

## [0.6.0] - 2026-12-03

### Upgrade

- Hub operators upgrading from direct Grafana delivery must set both `ALERT_WEBHOOK_URL`
  and `HEARTBEAT_URL` in `.env` and run `just up`. Verify receipt at both destinations
  before rotating the old URLs. See [alert delivery](docs/RUNBOOK.md#alert-delivery).

- Spokes that vendored the templates by `curl` move to the CML overlay, one layer at a time:
  - In each project repo, the project layer:
    `copier copy --vcs-ref=<tag> --data project=<project> --data env=<env> gh:CMLPlatform/monitoring .`
  - Once per machine, in the repo that owns it, the host layer, listing every Compose project on
    the machine in `stacks`:
    `copier copy --vcs-ref=<tag> --data layer=host --answers-file .copier-answers.cml-host.yml --data project=<owner> --data env=<env> --data stacks='<compose-project>=<project>/<env> ...' gh:CMLPlatform/monitoring .`
  - Before opting out of GPU monitoring, stop and remove its exporter using the old Compose file;
    see `templates/README.md`. Removing the file alone does not stop an existing container.
  - On NVIDIA hosts, set `gpu=true` and include `-f compose.telemetry.gpu.yml` when starting the host agent.
  - Start from a clean checkout; review and commit each layer update before updating another.
  - Permanently retire obsolete telemetry overlay references in non-owner repos, then stop/remove
    only their old telemetry services before deleting the files. Verify a normal app redeploy
    cannot restart them; see [migration steps](templates/README.md#migrate-hand-vendored-agents).
    Later tags arrive with `copier update` and each layer's answers file.

### Added

- Follow an alert into the affected project's metrics, logs, traces and runbook without
  losing its time range. See the [incident workflow](docs/RUNBOOK.md#incident-workflow).
- Keep [independent daily uptime reports](docs/UPTIME-EVIDENCE.md) beyond Prometheus's
  retention window. Reports keep successful, failed and unobserved slots separate.
- Run a [backup and restore drill](docs/RUNBOOK.md#verification-commands) against a
  disposable copy of the stack.

- The hub uses v0.19.0 of the shared project template and checks weekly for
  updates. See [updating the hub template](docs/RUNBOOK.md#updating-the-hub-template).
- `just release X.Y.Z` cuts `[Unreleased]` into a release commit. Before merging,
  record the reviewed tree with `just review-stamp`. Once the release commit and
  stamp are on `main`, rerun the release command to sign and push the tag.
  The release workflow checks the signature against the keys in
  `.github/allowed_signers`. See [cutting a release](docs/RUNBOOK.md#cutting-a-release).
- A commit-msg hook refuses a commit without a `Signed-off-by` line: commit with `git commit -s`.
- `just down` removes the stack and containers from dropped Compose overlays.
  `just logs` follows the stack logs.

- The CML overlay: two Copier templates in `copier.yml`, picked by `layer`, each with its own
  answers file. The project layer (`.copier-answers.cml.yml`) vendors `run_scheduled.sh` and
  renders the project's non-secret `.env` variables into `telemetry.env.example`. The host layer
  (`.copier-answers.cml-host.yml`), once per machine, vendors the Alloy agent and the GPU overlay
  and renders `telemetry-host.env.example`. See
  [ADR 0003](docs/adr/0003-spoke-files-as-copier-overlay.md).
- `just overlay-check`, run in CI, renders both layers (the host one with and without GPU),
  checks that every vendored file matches its source byte for byte, refuses bad answers, and
  validates each rendered agent config with the pinned Alloy.

### Fixed

- Route Grafana alerts and the dead-man's-switch heartbeat through an internal relay.
  Destination credentials stay outside Grafana, and Watchdog stops sending when
  notification delivery or the Grafana scrape fails.
- Report the latest LCP paint and the largest CLS session in the browser RUM snippet.
  The snippet omits raw error messages, stacks, referrers and browser authorization.

- Require Copier 9.19.1, matching the version used to validate both layers and tagged updates.
- Reject newline-bearing project, environment and stack answers before rendering environment files.
- Document host-owner reassignment and final-agent retirement when removing a project.

- Keep spoke image updates configured after moving the Compose files into `templates/spoke/host`.
- Supply SDK HTTP transport and authentication settings in the project example, with explicit
  application-container wiring instructions.
- Reject duplicate Compose project mappings, which otherwise assign ambiguous telemetry identities.
- Verify tagged updates preserve application files and base-template answers, including GPU removal
  and repeat updates.

### Changed

- **Breaking:** one agent per machine. `config.alloy` ships the containers of every Compose project
  the host layer's `stacks` answer names, each with its own project and env, from the
  `projects.alloy` the host layer renders next to it. The agent loads the `deploy/alloy/`
  directory, so a hand-vendored `config.alloy` no longer runs alone. Host-level series carry the
  machine owner's project and env.
- **Breaking:** the spoke files moved to `templates/spoke/project/` and `templates/spoke/host/`,
  at the paths they take in a repo, so their raw URLs at new tags differ.
- The R9lab API probe and uptime target check `/readyz`, which also checks the database and Redis,
  in place of `/health`, which the API no longer serves.
- `bootstrap.sh` prints the `copier copy` commands for both layers, pinned at the latest tag,
  instead of `curl` commands and checksums, and refuses a tag without `copier.yml`.

## [0.5.0] - 2026-11-01

### Upgrade

- Re-vendor `templates/run_scheduled.sh` on spokes for accurate cancellation and SIGINT reporting (exit code 130).
- Re-vendor `templates/alloy/compose.telemetry.yml` on spokes for Alloy `v1.21.2`.
- Hub operators:
  - If using Cloudflare Tunnel, run `tofu apply` in `infra/` to provision the new tunnel ingress route and CNAME for `ntfy`.
  - Run `just up` to create the `ntfy_data` persistent volume and launch the Blackbox exporter and `ntfy` containers.
  - In `.env`, ensure `ALERT_WEBHOOK_URL` uses `.commonAnnotations` rather than `.CommonAnnotations` so alert titles and messages render correctly in webhook payloads.

### Added

- Dynamic file-based service discovery for blackbox uptime probing (`config/targets/probes.yaml`
  via `file_sd_configs`), enabling outside-in monitoring of edge and static websites (such as
  `cml-gallery`) without restarting Prometheus.
- `just probe-add` recipe for registering probe targets with project and environment labels.
- Browser Real User Monitoring (RUM) spoke template (`templates/web/rum.html`) capturing Core Web
  Vitals (LCP, CLS) and unhandled JavaScript errors into standard OTLP logs.
- Cross-origin resource sharing (CORS) support on the OpenTelemetry Collector HTTP receiver
  for browser telemetry from `*.github.io` and `*.leidenuniv.nl`.
- Prometheus Blackbox Exporter service for outside-in uptime probing of HTTP/S
  endpoints (`prom/blackbox-exporter:v0.26.0`), reporting `probe_success` and latency
  telemetry for research applications.
- Multi-window SLO burn rate alerting (`ErrorBudgetBurnFast` and `ErrorBudgetBurnSlow`)
  in `config/grafana/alerting/rules.yaml`, tracking 99.5% availability error budgets
  across dual short and long evaluation windows.
- `BlackboxProbeFailed` critical alert firing when an outside-in HTTP probe fails.
- Self-hosted notification channel via `ntfy` (`binwiederhier/ntfy:v2.11.0`) with
  zero-trust ACLs (`deny-all`), message caching, Prometheus metrics, and Cloudflare
  Tunnel ingress to replace public push topics.
- `CITATION.cff`, so GitHub offers a citation and a Zenodo archive of a release
  has the metadata it needs.
- `SECURITY.md` says how to report a vulnerability and what is in scope;
  `CONTRIBUTING.md` covers issues, pull requests and the checks.
- An OpenSSF Scorecard run, weekly and on each push to `main`, with its score
  as a README badge.
- A code of conduct (Contributor Covenant 3.0), issue forms for bugs and
  feature requests, and a pull request template.
- Unified dashboard navigation bar across all five dashboards, preserving active
  project/environment variables and time range.
- Six headline KPI cards on Service Health (RED): request rate, error rate %, p95
  and p50 latency, rolling availability (SLI), and 99.5% SLO error budget remaining.
- "Who reports here" adoption table in the README and a 15-rule alert catalog
  matrix in `docs/RUNBOOK.md`.
- Log detail expansion and Tempo trace drill-down documentation in the Logs
  dashboard.

### Changed

- Streamlined repository documentation and onboarding guides around researcher workflows, extracting host deployment guards and S3 storage migration into `docs/RUNBOOK.md` and refreshing dashboard screenshots.
- Renamed covered research project identifier from `relab` to `r9lab` across `projects.yaml` and dashboard filters.
- `bootstrap.sh` creates only a `watchdog` healthchecks.io check per
  project/environment, since that check reports the other scheduled jobs.
  The `backup` and `restore-check` checks it used to create were never
  pinged; delete them at healthchecks.io. `HC_JOBS` still overrides the list.

### Fixed

- Stat panels in Service Health dashboard explicitly request instant metrics to prevent Prometheus query timeouts on 30-day time ranges.
- Webhook alert templates use lowercase `.commonAnnotations` to prevent template render errors and ntfy HTTP 400 Bad Request delivery drops.
- Replaced the dead upstream `nvidia_gpu_exporter` tag link in the GPU dashboard
  with unified stack navigation.
- Moved `Container Restarts (1h)` to the top of the Containers section in Host &
  Containers with restart alert thresholds.
- `bootstrap.sh` prints each `PING_<JOB>=` line on its own line.
- The OpenTelemetry Collector runs the multi-arch `0.163.2` image again. The
  Dependabot bump to `0.163.2-386` pulled the 32-bit x86 build. `just lint` now
  refuses single-platform image tags.
- `run_scheduled.sh` stops its job when interrupted with Ctrl-C. Before, the
  job kept running after the script had exited. Re-vendor the template to pick
  this up.
- `just smoke` sends an admin password or OTLP token that contains `"` or `\`
  as written. Before, curl changed it and the smoke run failed on auth.
- `just backup` prints the backup it just wrote, not a `pre-restore-*`
  snapshot from an earlier restore.

### Removed

- `retired.yaml`: the hub has dropped the per-project rules it deleted.

## [0.4.0] - 2026-10-02

### Upgrade

- Re-vendor `templates/alloy/config.alloy` and `templates/run_scheduled.sh` on
  each spoke at `v0.4.0`. Host & Containers needs the first for the new panels and the
  corrected host network panel.
- On the hub, `git pull` and restart Grafana once. `retired.yaml` removes the
  old per-project rules; delete it after that restart.
- **Breaking:** `just ps`, `logs`, `pull`, `down` and `tail` are gone. Use
  `docker compose ps|logs -f|pull|down --remove-orphans`, which read the same
  `COMPOSE_FILE` from `.env`.

### Added

- **`HighLatencyP99`**: p99 request latency above 2s for 5 minutes, per
  (job, project, env), once a service handles more than 30 requests in 5
  minutes.
- **`HostMemoryHigh`**: host memory above 90% used (by `MemAvailable`) for 15
  minutes.
- Service Health shows a **DB connection pool** panel (used and idle) from the
  OpenTelemetry SQLAlchemy instrumentation.
- **Host & Containers covers the USE method.** Host rows add CPU by mode,
  load per core, disk utilisation and throughput, transmit traffic,
  temperature and scheduler activity, from collectors the agent already ran.
  Container rows add CPU, memory and I/O pressure (PSI wait time, which works
  without limits), memory against the limit, and network and disk I/O.

### Changed

- **The spoke agent's cAdvisor skips its per-container filesystem walk**, a
  third of its CPU on a 12-container host, by enabling only the metric kinds
  the stack reads.
- **The spoke agent ships 8 of its own series instead of ~415**: `up`, the
  export failures and the export queue gauges.
- The spoke agent batches for 5s instead of 200ms, so a trickle of logs is
  one request per 5s rather than up to five a second.
- The hub drops its own Prometheus histogram buckets, like the other
  stack jobs.
- GPU panels no longer request exemplars, which the GPU exporter never has.
- **One `ProjectTelemetrySilent` rule covers every project.** `bootstrap.sh`
  renders it and the coverage backstop into `projects.yaml`, instead of a file
  per project/env. Each silent pair is still its own alert instance, and
  removing a project is now one edit to the `# COVERS:` line.
- `run_scheduled.sh` pings `<ping_url>/<exit status>`; success pings still send
  no job output.
- The GPU dashboard drops the MIG and NVLink fabric panels, which only
  datacentre cards report.
- Removed config that restated defaults (Loki `server`, datasource `access`,
  dashboard provider, Prometheus `evaluation_interval` and its unread
  `origin` label, Grafana sign-up), the empty Cloudflare provider block, and
  the pre-rename branches of `infra/generate-imports.sh`.
- The demo installs only the OTLP HTTP exporter, without gRPC, in a
  single-stage image.

### Fixed

- **The host network panel showed the agent container's own interface.**
  `/host/proc/net` resolves to the reading process's namespace; the agent now
  reads PID 1's, and leaves out bridges and veths. Transmit is shown too.
- `just check` and `bootstrap.sh` no longer stop early on a checkout without
  `.env`.
- ADR 0002 no longer claims three GPU alert rules; none exist.

## [0.3.1] - 2026-09-07

### Upgrade

- Re-vendor `compose.telemetry.yml` on each spoke at `v0.3.1` for Alloy
  v1.19.2.

### Added

- Pushing a `v*` tag cuts the GitHub release. The workflow takes the tag's
  section of this file as the body and refuses a tag without one, or one that
  fails `just check`.

### Changed

- **`PrometheusCardinalityHigh` fires at 30k active series, not 100k.** 100k
  would have put Prometheus near its 2g `mem_limit` before the warning
  arrived; 30k is ~18 spokes of room.
- **New `PrometheusCardinalitySpike`**, on 5,000 new series in 30 minutes: a
  label that explodes, which a ceiling cannot catch. One spoke onboarding adds
  ~1,400.
- Hub images: Grafana 13.2.1, Prometheus v3.14.0, otel-collector-contrib
  0.160.0. Dependabot groups the `/infra` provider bumps and action advisories.

### Fixed

- **Prometheus rejected the ingest counters every few minutes**, so five of
  eight `telemetry_logs_total` senders never reached it. Both coverage alerts
  read that counter. Three faults: `batch` reordered timestamps after
  `deltatocumulative`; the count connector emitted one sample per incoming
  batch, which Prometheus rejects as duplicates; and the counters carried the
  source telemetry's timestamp, so a log backlog fell outside
  `out_of_order_time_window`. The pipeline now drops `batch`, collapses each
  stream to one sample per 30s, and stamps samples on receipt.
- The ingest counters get their own `otlp_http/prometheus_count` exporter, so
  their send failures are counted apart from a spoke's application metrics.
- `deltatocumulative` streams are capped at 5000. A service that mints a new
  `service.instance.id` per restart added one each time.
- `ProjectsUncovered` no longer fires for `demo/demo`, the pair `just demo`
  sets. A real project named `demo` is still caught.

## [0.3.0] - 2026-09-06

The hub runs the department's telemetry in production, with one spoke on the
contract (hostname, labels, templates pinned by tag). This release hardens the
stack around that contract and makes the checks prove the data paths, not just
the config syntax. 1.0 waits for a second consumer to confirm the contract.

### Upgrade

- Point every spoke's `OTEL_EXPORTER_OTLP_ENDPOINT` at `otel.<domain>`. The
  old `otlp.<domain>` name is gone.
- Set `COMPOSE_FILE` in `.env` to name the overlays this host runs
  (`compose.yml:compose.tunnel.yml` in production). `just up-tunnel` is gone;
  `just up` runs the exposure guards whenever the tunnel overlay is active.
- Remove the orphaned `alertmanager_data` volume when convenient. Alerting is
  Grafana-managed (ADR 0002).
- Re-vendor the templates on each spoke at `v0.3.0` (`bootstrap.sh` prints
  the commands): the Alloy agent gains a memory limiter, keeps only the four
  cAdvisor metrics this stack reads, and drops its own histogram buckets; the
  overlay declares the `egress` network it joins.
- Loki streams keep their old label set until they age out (30 days).
- Set `project` as well as `env` in every sender's
  `OTEL_RESOURCE_ATTRIBUTES`. A sender that omits either is now counted as
  `unknown` and raises `ProjectsUncovered` instead of arriving unattributed
  and unnoticed.

### Added

- **Per-user Grafana logins** through Cloudflare Access: `GRAFANA_JWT_AUTH`
  with `CF_ACCESS_TEAM_DOMAIN` and `CF_ACCESS_AUD`. The exposure guards
  enforce the pair, and the smoke test boots with it on.
- **Durable export queue**: the collector's send queues live on a file-backed
  `otel_queue` volume, so telemetry buffered during an outage survives a
  collector restart. A one-shot `otel-queue-init` service owns the volume for
  the collector, so a plain `docker compose up` works and `down --volumes`
  reclaims it.
- **Self-monitoring covers every service**: Prometheus scrapes Grafana, Loki
  and Tempo too. `HostDiskFilling` (full within 3 days at the current rate)
  and `PrometheusCardinalityHigh` (over 100k active series) warn ahead of the
  80% disk backstop.
- **Per-project ingest counters**: the gateway counts what arrives and emits
  `telemetry_{datapoints,logs,spans}_total` by project and environment
  (`metrics` and `spanevents` are counted once, without labels). The rules
  match `telemetry_.+_total`; `ProjectTelemetrySilent` and `ProjectsUncovered`
  key on those instead of scanning every project-labelled series, so their cost is flat in
  fleet size, and a project that sends only logs or only traces is covered at
  last: it reached no Prometheus series before. Stack Health gains an Ingest
  by Project panel.
- **`grafana_access_team_domain`** joins the OpenTofu outputs, so neither
  Access value is copied out of the dashboard by hand. Grafana builds its JWK
  set URL from the team name, and an unset one fetches signing keys from a
  claimable subdomain.
- **`infra/generate-imports.sh`** emits OpenTofu `import` blocks for the
  tunnel, DNS records and Access app built by hand, so the first plan does
  not create duplicates.
- **`just smoke` proves the stack works, not that it boots**: every dashboard
  and alert rule provisioned, uid for uid, none paused; contact points carry
  the exact URLs given; Grafana honours the JWT settings and refuses a forged
  token; every scrape target is up; a metric and a log round-trip through
  the collector into Prometheus and Loki with the `project`, `env` and
  `department` labels. With `SMOKE_ALERTS=1` (on in CI) it also stops a
  scrape target and waits for `TargetDown` to fire. `just restore-check`
  rehearses backup and restore on the smoke volumes.
- **`just check` is `lint` plus `validate`**. `lint` covers compose files,
  the rendered alert templates, YAML formatting, workflows, shell scripts,
  the demo's Python, OpenTofu formatting, dashboard JSON and the datasource
  uids it names, and git history for secrets. `validate` runs each stack
  config through the exact image the stack uses. `just hooks` installs git
  hooks via prek: gitleaks at commit, a Conventional Commits check on the
  message, `check` at push, `infra-validate` at push when `infra/` changed.
- Dependabot watches the spoke images in `templates/` and the Cloudflare
  provider in `infra/`. Patch bumps arrive grouped.

### Changed

- **Loki indexes only the identity labels** (`service.name`, `department`,
  `project`, `env`, `host.name`). Everything else is structured metadata, so
  a sender restart no longer mints a new stream.
- **Half the series are gone.** Prometheus drops the histogram buckets from
  the Grafana, Loki and Tempo self-scrapes, the hub's node-exporter runs the
  same nine-collector allowlist the spokes' Alloy does, and the agent keeps
  only the four cAdvisor metrics this stack reads and drops its own buckets.
  Measured on the hub with one spoke: 14.1k active series to 7.0k, 438
  samples/s to 206. Nothing that a dashboard, alert or runbook reads was
  dropped; `_sum` and `_count` survive, so latency is still there to explore.
  `PrometheusCardinalityHigh`'s 100k ceiling is ~14x the baseline now.
- **Dashboards are provisioned, not editable**: `dashboards/*.json` is the
  source of truth; UI saves are off.
- **Tempo stores traces and nothing else**: its metrics generator is gone.
  RED comes from the applications' own OTLP metrics (ADR 0002).
- CI runs on pull requests only and validates `infra/` on its own workflow.
  `lint` and `validate` + `smoke` run on separate jobs. `just demo-build` is
  gone, and nothing in CI builds the demo image; `just demo` is the check.
- `just smoke` and `just demo` each run under their own compose project and
  Grafana port (`compose.sandbox.yml`), so neither can touch a running stack.
- Image bumps: Grafana 13.1.4, Loki 3.7.6, Tempo 3.0.3, Prometheus 3.13.2,
  the collector 0.156.0, node-exporter 1.12.1, cloudflared 2026.8.2, and the
  demo's Python dependencies. The `relab-api` dashboard is dropped; the
  `$service` picker on Service Health covers it.

### Fixed

- **`HighErrorRate` measured the wrong thing twice**: it counted all spans,
  so child spans diluted the ratio, and it aggregated by job alone, so a
  healthy prod service masked a broken staging one. It now reads the HTTP
  server metrics, keyed on job, project and env.
- Both onboarding templates and the demo set `env` but not `project` in
  `OTEL_RESOURCE_ATTRIBUTES`, so an app that followed them shipped telemetry
  no alert or dashboard could attribute to a project.
- Trace links from the latency panel resolved to nothing: exemplars carry
  `traceID`, the datasource looked for `trace_id`.
- The Infrastructure Logs dashboard queried labels this stack never set. The
  GPU dashboard's host picker keyed on `instance`, identical on every host.
- The spoke overlay joined an `egress` network it never declared, so the
  documented `up -d` failed on a host without one. `just lint` renders both
  spoke overlays now.
- With `GRAFANA_JWT_AUTH=true` and no team domain, Grafana fetched signing
  keys from a placeholder `cloudflareaccess.com` subdomain any customer could
  claim. There is no fallback now, and the guards refuse to start.
- Checks that could pass without checking: the exposure-guard self-test
  dropped the status of its positive half; the smoke provisioning check
  accepted an empty dashboard list; `just backup` exited 0 with the stack
  still paused when the unpause failed; `bootstrap.sh` printed the hash of
  empty input for a template missing from the tag; `generate-imports.sh`
  reported a failed DNS API call as "no record". `bootstrap.sh` now reads
  its rule back from Grafana after the restart, and says so when the admin
  password is missing or rejected instead of blaming the rule.
- `TargetDown` and `HostDiskSpaceLow` could never fire on the state they
  watch: `up == 0` and a 0% free ratio both evaluate to 0, and the threshold
  node fires on value > 0. `HostDiskFilling` had the same defect from a
  negative projection. All three carry `bool` now, and the smoke alert
  round trip guards the contract.
- `just backup` lost tar's exit status behind the gzip pipe; a partial
  archive reported success. `just restore-check` no longer inherits the
  host's `COMPOSE_FILE`.
- The stack-health dashboard's host panels averaged spoke node metrics into
  the hub's CPU, memory and disk. They are scoped to the hub's `node` job.
- Grafana and the collector wait for Prometheus to report ready instead of
  racing it on a cold start. The demo load generator's error rate matches
  its advertised one in ten.

### Security

- Every service drops all capabilities, runs with `no-new-privileges`, and
  carries `mem_limit` and `pids_limit` sized from observed usage.
  node-exporter and cloudflared run read-only; the demo runs as `nobody`.
- Loki, Tempo, Prometheus and node-exporter sit on an internal `backend`
  network only Grafana and the collector join. cloudflared stays outside it,
  so an ingress edited in the Cloudflare dashboard cannot reach a backend
  with no authentication of its own.
- `GRAFANA_COOKIE_SECURE` marks the session cookie Secure with strict
  SameSite. With the tunnel overlay, `just up` refuses to start without it,
  an `https://` root URL, non-default credentials, a webhook URL, and with
  `.env` or the OpenTofu state readable by other local users.
  `just lint` runs those guards both ways.
- Hub images are digest-pinned, GitHub Actions are pinned to commit SHAs, the
  tunnel token reaches cloudflared via environment rather than argv, the
  smoke test's ingest token reaches curl through its stdin config, and
  `bootstrap.sh` prints `sha256sum -c` lines for the files a spoke vendors.

## [0.2.0] - 2026-07-05

Makes the stack operable, not just runnable: authentication, self-monitoring,
alert delivery, backups, and infrastructure as code.

### Added

- **Authenticated ingestion**: OTLP now requires a bearer token
  (`OTLP_AUTH_TOKEN`).
- **Self-monitoring**: node-exporter, a **Stack Health** dashboard, and a
  disk-space alert that backstops Loki and Tempo (neither can cap its own
  size).
- **Alert delivery**: Alertmanager posts to any webhook
  (`ALERT_WEBHOOK_URL`), and an always-firing `Watchdog` pings a dead man's
  switch (`HEARTBEAT_URL`) so even a dead host gets noticed.
- **Backup and restore**: `just backup` / `just restore`, tested by wiping
  every volume and recovering.
- **The Cloudflare edge as code**: `infra/` (OpenTofu) manages the tunnel,
  DNS, and an email-PIN Access policy in front of Grafana.
- **Operator and onboarding docs**: a runbook plus copy-paste telemetry
  templates for new projects.
- **Logs Overview dashboard** for OTLP logs, an Active Alerts table on Stack
  Health, and Stack Health as the Grafana home page.

### Changed

- Prometheus storage is now capped by size as well as time (15 GB).
- **Tempo upgraded to 3.0**, migrating off the removed ingester/compactor
  config and verified in place against live traffic.

## [0.1.0] - 2026-07-03

First tagged release: the stack is runnable, demoable, and validated in CI.

### Added

- `just demo`: a one-command demo. An auto-instrumented FastAPI service under
  constant load populates Grafana with correlated traces, metrics, and logs.
- `just check`: validation gate (compose syntax, Prometheus config + alert
  rules, collector config, YAML, workflows, dashboard JSON), all in pinned
  containers. Run by GitHub Actions on every push/PR, plus a `just smoke`
  boot test.
- Provisioned **Service Health (RED)** dashboard driven by Tempo span
  metrics: works for any service that sends traces.
- Prometheus alert rules: target down, OTel export failures, high span
  error rate.
- README: architecture diagram, demo quickstart, screenshot, design
  decisions.
- ADR 0001 recording the single-host OTLP-native architecture, and a
  commented `compose.storage-s3.yml` stub documenting the storage
  scale-out path.

### Changed

- `cloudflared` moved to an optional `compose.tunnel.yml` overlay and pinned
  (was `:latest`); the core stack no longer needs a tunnel token to run.

### Fixed

- OTLP metrics ingestion: Prometheus 3.x renamed the OTLP receiver flag,
  so the collector's metrics export 404ed and OTLP metrics were dropped.

## [0.0.1] - 2026-06-30

Initial stack: OTel Collector → Loki / Tempo / Prometheus → Grafana wired
for cross-signal correlation, exposed via Cloudflare Tunnel, with RELab
dashboards.

[Unreleased]: https://github.com/CMLPlatform/monitoring/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/CMLPlatform/monitoring/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/CMLPlatform/monitoring/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/CMLPlatform/monitoring/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/CMLPlatform/monitoring/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/CMLPlatform/monitoring/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/CMLPlatform/monitoring/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/CMLPlatform/monitoring/compare/v0.0.1...v0.1.0
[0.0.1]: https://github.com/CMLPlatform/monitoring/releases/tag/v0.0.1
