# Monitoring roadmap

Last reviewed: 2026-12-03

We’re making the hub easier to operate and the spokes easier to verify. A
configured rule or a green dashboard is not proof that telemetry arrived or
that someone received an alert.

## Now

- **Publish v0.6.0.** The versioned spoke overlays and hub template update
  are merged. Publish the signed release tag before the shared-host pilot.
  [Release PR #96](https://github.com/CMLPlatform/monitoring/pull/96)
- **Start independent uptime collection.** Run the probe outside the hub’s
  failure domain and back up its evidence directory separately. Count failed
  observations and unknown intervals separately from successful probes.
  See [uptime evidence](UPTIME-EVIDENCE.md).
- **Verify the CML Gallery probe first.** Confirm the outside-in probe reports
  from the hub. Enable browser telemetry separately, after the maintainers
  agree on collection and a restricted HTTPS proxy is ready.

## Next

- **Pilot the spoke overlay on one shared host.** Verify that two projects
  report under their own identities and that a normal redeploy leaves one
  Alloy agent. Use **Spoke Doctor**, a planned read-only check, to show metrics,
  logs, traces and probes as fresh, stale, missing or not expected.
  See the [spoke migration guide](../templates/README.md#migrate-hand-vendored-agents).
- **Finish the recovery drills.** Check collector interruption, project
  silence, loss of the hub and a backup restore. Record what the operator
  sees and how long recovery takes. Then review the Grafana incident workflow
  using those results.
- **Move the hub to its own domain.** Keep existing telemetry senders reporting
  through the migration. [Issue #50](https://github.com/CMLPlatform/monitoring/issues/50)

## Planned features

- **Deploy markers.** Start with one staging service. Show its deploys and
  rollbacks on Service Health with the environment and commit, then check
  whether the markers help during an incident drill.
- **Monthly uptime receipt.** Generate a static report from the daily JSON
  once a full month is available. Include the measurement window, successful
  and failed observations, and unknown slots. The report should be readable
  without a Grafana login.

## Longer term

- Bring three distinct projects onto the hub. Revisit RaMa-Scene after its
  rebuild and retain six months of measured R9lab uptime.
- Try Kubernetes as a spoke running one real workload. The hub stays on
  Docker Compose.
