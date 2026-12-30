# Improve ACS readiness time

On a fresh cluster, ACS Scanner V4 needs ~45 min after `bootstrap.sh` before it can scan
(measured 29 Dec 2026: bootstrap 08:59, all Argo CD apps Healthy 09:17, matchers ready 09:59).
Until then `acs-image-scan` / `acs-image-check` fail with `the matcher is not initialized:
initial load for the vulnerability store is in progress`. The demo only needs to show that
scanning happens, not complete scan results.

Measured on a fresh cluster on 30 Dec 2026 (details in ARCHITECTURE.md §7): **58 min** from
`bootstrap.sh` to ready matchers, so no faster than before (60 min). The pipeline now waits instead
of failing, which is the part that helps the demo. Where the time goes: ~10 min until Central has
vulnerability data to serve (matchers get 404, retry every 5 min), then ~42 min importing the
`rhel-vex` bundle row by row on one matcher. Neither CPU nor disk is the limit.

## Do

- [x] **Start ACS first.** Nothing to change: the `acs` Application is already in wave 0, and the
  root app doesn't wait for child apps to be healthy anyway (OpenShift GitOps has no health check
  for `Application` resources, none is configured in `gitops-config/argocd.yaml`), so all child apps
  start at once. Inside the `acs` app only the operator Subscription (wave -2, waits for the CSV)
  and the cert copy job (wave 1) come before the Central (wave 2); it has no dependency on Quay,
  Vault, ODF or OAuth (the Quay integration and token jobs are wave 3, after the Central).
  - [x] Measured: Central created 3 min after `bootstrap.sh` start (08:03:37 / 08:06:42).

- [x] **Give the scanner more resources.** Central CR now has `spec.scannerV4` (values in
  `acs-instance/values.yaml`). ACS 5.0 defaults (stackrox `release-5.0` Helm defaults): matcher
  500m/1.5Gi requests, **1 CPU**/3Gi limits; DB 1 CPU/4Gi requests, 4 CPU/8Gi limits. Raised the
  matcher limit to 4 CPU / 6 GiB (requests unchanged, so no change to the sizing). Optional AWS gp3
  StorageClass with 6000 IOPS / 500 MiB/s for `scanner-v4-db` behind
  `scannerV4.db.fastStorage.enabled` (off: unmeasured, AWS-only).
  - Also removed dead config from the Central CR: `spec.scanner` (legacy scanner, "removed, field
    ignored" in 5.0) and `spec.central.persistence` (unused since 4.6).
  - [x] Measured: matchers ready 55 min after Central creation (58 after bootstrap; 29 Dec: ~57 /
    60, the "42 min" counted from all-apps-Healthy). Matchers use ~0.3 CPU, `scanner-v4-db`
    ~0.8-1.5 CPU (limit 4), the DB runs one `INSERT ... uo_vuln` at a time without waiting on I/O:
    the import is round-trip-bound. The higher limits are harmless but don't help.
  - [x] Storage A/B: `fastStorage` on, PVC deleted, load restarted (Central already had the data):
    `rhel-vex` 42.4 min vs. ~42 min on default gp3. No effect, `fastStorage` stays off.
  - [x] Recorded in ARCHITECTURE.md §7.

- [x] **Make the pipeline wait instead of fail.** `acs-image-scan` and `acs-image-check` run
  roxctl in a loop: while the error contains "matcher is not initialized" they retry every 30 s,
  up to `SCANNER_WAIT_MINUTES` (default 60); other errors and policy violations go through
  unchanged (tested locally with a fake roxctl). roxctl's own retries lowered from 60×20 s to
  3×10 s (only for short hiccups; the old 20 min retry didn't prevent the failure). The three
  PipelineRuns in `triggers.yaml` get `timeouts.pipeline: 2h` (default 1 h). README updated.
  `acs-deployment-check` runs after the scan, so it needs no wait.
  - [x] Verified: `claims-early` built 26 min after bootstrap; both ACS tasks logged "still loading,
    retrying in 30s" for 29 min, then passed; the whole PipelineRun succeeded.

- [x] **Readiness check in docs/scripts.** `scripts/wait-for-acs.sh [timeout-min]` waits until
  every `scanner-v4-matcher` pod logged "all vulnerability bundles were updated at least once:
  setting to initialized" (the matcher's own readiness flag, stackrox
  `scanner/matcher/updater/vuln/updater.go`), shows bundles completed per pod and the minutes
  since Central creation. README references it instead of the inline log command.
  - [x] Verified: label and message match, returned 0 when both matchers were ready. A matcher
    whose bundles were all imported by the other one only flags itself ready on its next 5-min run.

- [x] **Import only the bundles the demo needs.** ACS 5.0.0+ matcher setting
  `vuln_bundle_allowlist` (env `SCANNER_V4_MATCHER_VULN_BUNDLE_ALLOWLIST`, comma-separated; stackrox
  `scanner/config/config.go`), logged as "do not use in production". Enabled via
  `scannerV4.matcher.bundleAllowlist` in `acs-instance/values.yaml` (`spec.customize.envVars`):
  `rhel-vex, osv, nvd, epss, cisa-kev, stackrox-rhel-csaf, manual` (skips alpine, aws, debian,
  oracle, photon, suse, ubuntu). Documented in README "Good to know", ARCHITECTURE 4.9 and 8.
  - [x] Verified: both log lines appear, 7 bundles imported. Scan of `claims-early`: 606 RHEL CVEs;
    131 Java components recognised, none with CVEs (current Red Hat Quarkus 3.40 builds; `osv/maven`
    data was imported).
  - [x] Load time: **no gain**. `rhel-vex` is the critical path and the other OS bundles were
    imported in parallel by the second matcher anyway (29 Dec without allowlist: 60 min, now 58).
  - [x] Removed again (30 Dec 2026): no time saved, "do not use in production", hides OS CVEs of
    non-RHEL images. Chart values, Central CR `customize.envVars` and docs reverted.

## Only if the above isn't enough

- [ ] **Pre-loaded scanner DB dump.** `pg_dump` a fully loaded `scanner-v4-db` and restore it
  on a fresh cluster before the matcher starts; the matcher would then apply only a small
  delta update. Unsupported, tied to the exact ACS version and bundle schema (breaks silently on
  ACS upgrades), and adds a large artifact plus a restore job to maintain.

## Ruled out / unclear

- Offline bundle upload (`roxctl scanner upload-db`): skips the download, not the import, which
  is the slow part.
- Switching back to the legacy StackRox Scanner: removed in ACS 5.0.
