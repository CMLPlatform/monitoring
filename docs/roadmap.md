# Monitoring roadmap

Last reviewed: 2026-12-03

This roadmap makes the hub easier to operate and the spokes easier to verify. A
configured rule or a green dashboard is not proof that telemetry arrived or
that someone received an alert.

## Now

- **Start independent uptime collection.** Run the probe outside the hub's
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
