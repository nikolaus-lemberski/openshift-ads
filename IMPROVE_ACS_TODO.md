# Improve ACS readiness time

On a fresh cluster, ACS Scanner V4 needs ~45 min after `bootstrap.sh` before it can scan
(measured 29 Dec 2026: bootstrap 08:59, all Argo CD apps Healthy 09:17, matchers ready 09:59).
Until then `acs-image-scan` / `acs-image-check` fail with `the matcher is not initialized:
initial load for the vulnerability store is in progress`. The demo only needs to show that
scanning happens, not complete scan results.

Changes are in (30 Dec 2026, checked against the repo and the ACS 5.0 sources); measurements on a
fresh cluster are still open.

## Do

- [x] **Start ACS first.** Nothing to change: the `acs` Application is already in wave 0, and the
  root app doesn't wait for child apps to be healthy anyway (OpenShift GitOps has no health check
  for `Application` resources, none is configured in `gitops-config/argocd.yaml`), so all child apps
  start at once. Inside the `acs` app only the operator Subscription (wave -2, waits for the CSV)
  and the cert copy job (wave 1) come before the Central (wave 2); it has no dependency on Quay,
  Vault, ODF or OAuth (the Quay integration and token jobs are wave 3, after the Central).
  - [ ] Measure: Central `creationTimestamp` relative to `bootstrap.sh` start (expect a few min).

- [x] **Give the scanner more resources.** Central CR now has `spec.scannerV4` (values in
  `acs-instance/values.yaml`). ACS 5.0 defaults (stackrox `release-5.0` Helm defaults): matcher
  500m/1.5Gi requests, **1 CPU**/3Gi limits; DB 1 CPU/4Gi requests, 4 CPU/8Gi limits. Raised the
  matcher limit to 4 CPU / 6 GiB (requests unchanged, so no change to the sizing). Optional AWS gp3
  StorageClass with 6000 IOPS / 500 MiB/s for `scanner-v4-db` behind
  `scannerV4.db.fastStorage.enabled` (off: unmeasured, AWS-only).
  - Also removed dead config from the Central CR: `spec.scanner` (legacy scanner, "removed, field
    ignored" in 5.0) and `spec.central.persistence` (unused since 4.6).
  - [ ] Measure on the fresh cluster: `./scripts/wait-for-acs.sh` prints the minutes since Central
    creation; compare with the ~42 min of 29 Dec. Watch `oc adm top pod -n stackrox` during the
    load to see whether the matcher or the DB is the bottleneck.
  - [ ] Storage A/B on the same cluster if the DB is the bottleneck: enable `fastStorage`, delete
    the `scanner-v4-db` PVC + pod (the operator recreates them, the load starts over) and time again.
  - [ ] Record the result in the sizing section (ARCHITECTURE.md §7).

- [x] **Make the pipeline wait instead of fail.** `acs-image-scan` and `acs-image-check` run
  roxctl in a loop: while the error contains "matcher is not initialized" they retry every 30 s,
  up to `SCANNER_WAIT_MINUTES` (default 60); other errors and policy violations go through
  unchanged (tested locally with a fake roxctl). roxctl's own retries lowered from 60×20 s to
  3×10 s (only for short hiccups; the old 20 min retry didn't prevent the failure). The three
  PipelineRuns in `triggers.yaml` get `timeouts.pipeline: 2h` (default 1 h). README updated.
  `acs-deployment-check` runs after the scan, so it needs no wait.
  - [ ] Verify on the fresh cluster: start a build right after bootstrap, it should wait and pass.

- [x] **Readiness check in docs/scripts.** `scripts/wait-for-acs.sh [timeout-min]` waits until
  every `scanner-v4-matcher` pod logged "all vulnerability bundles were updated at least once:
  setting to initialized" (the matcher's own readiness flag, stackrox
  `scanner/matcher/updater/vuln/updater.go`), shows bundles completed per pod and the minutes
  since Central creation. README references it instead of the inline log command.
  - [ ] Verify on the fresh cluster (pod label `app=scanner-v4-matcher`, message text).

- [x] **Import only the bundles the demo needs.** ACS 5.0.0+ matcher setting
  `vuln_bundle_allowlist` (env `SCANNER_V4_MATCHER_VULN_BUNDLE_ALLOWLIST`, comma-separated; stackrox
  `scanner/config/config.go`), logged as "do not use in production". Enabled via
  `scannerV4.matcher.bundleAllowlist` in `acs-instance/values.yaml` (`spec.customize.envVars`):
  `rhel-vex, osv, nvd, epss, cisa-kev, stackrox-rhel-csaf, manual` (skips alpine, aws, debian,
  oracle, photon, suse, ubuntu). Documented in README "Good to know", ARCHITECTURE 4.9 and 8.
  - [ ] Verify on the fresh cluster: matcher logs "vulnerability bundle allowlist is active" and
    "skipping bundle (not in allowlist)"; a golden-path build shows CVEs (RHEL + Java); measure the
    load time.

## Only if the above isn't enough

- [ ] **Pre-loaded scanner DB dump.** `pg_dump` a fully loaded `scanner-v4-db` and restore it
  on a fresh cluster before the matcher starts; the matcher would then apply only a small
  delta update. Unsupported, tied to the exact ACS version and bundle schema (breaks silently on
  ACS upgrades), and adds a large artifact plus a restore job to maintain.

## Ruled out / unclear

- Offline bundle upload (`roxctl scanner upload-db`): skips the download, not the import, which
  is the slow part.
- Switching back to the legacy StackRox Scanner: removed in ACS 5.0.
