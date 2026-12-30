# TODO

Plan from the Red Hat component and version review of 28 Dec 2026. Demo cluster target is OpenShift 4.22, which is still a supported generation. Do not move `ose-cli` / `ose-tools` ahead of that cluster.

Work through the steps in order. After each step: fresh bootstrap on a new cluster, then a full golden-path pipeline run (build, sign, SBOM, ACS, Conforma, TPA upload, deploy) before starting the next step.

## Step 1: Quick wins (done 29 Dec 2026, verified: push, tag-promote, validate, release-promote all green)

- [x] **Pin the Pipelines channel.** `platform/charts/openshift-pipelines/values.yaml` sets `channel: ""`, and the subscription template always renders it. Set `latest` so Pipelines tracks 1.25 the same way GitOps uses `latest`.

- [x] **Quarkus golden path → Red Hat build of Quarkus.** `templates/quarkus-app/source/pom.xml` uses community `io.quarkus.platform:quarkus-bom:3.27.6` (community LTS ended 24 Sep 2026). Switch to `com.redhat.quarkus.platform:quarkus-bom:3.40.1.SP1`. Build and runtime images are already `ubi9/openjdk-21`; switch the BOM, not the base image. Check whether the build needs the Red Hat Maven repository (`maven.repository.redhat.com/ga`) added.

- [x] **Align cosign with Trusted Artifact Signer 1.5.** Tasks pin `registry.redhat.io/rhtas/cosign-rhel9:1.3.2` (`task-generate-sbom.yaml`, `task-wait-for-attestation.yaml`) because that image is cosign v2; the 1.5 operator (channel `stable`, 1.5.3) dropped the CLI server. gitsign is already `1.5.2`. Done with `cosign-rhel9:1.5.2` (no 1.5.3 image exists; same as gitsign). It is cosign v3: `--new-bundle-format=false` (and `--use-signing-config=false` on attest) keep the legacy `.att` format that Chains writes and Conforma reads.

- [x] **Stop using `:latest` on UBI.** Pipeline tasks and setup jobs use `ubi9-minimal:latest`, `ubi9:latest`, and `ubi9/ubi-minimal:latest`. Pinned `ubi9/ubi-minimal:9.9-1798010985`; the three Python steps use `ubi9/ubi:9.9-1798025677` (ubi-minimal has no Python).

- [x] **Pin or replace `quay.io/agnosticd/ee-multicloud:latest`.** Ansible setup jobs for Vault, GitLab, Quay, and the Developer Hub token. Floating, not a product image. Pinned to the manifest-list digest (all five jobs run Ansible playbooks; `ose-tools` would mean rewriting them).

## Step 2: Keycloak 26.6 + PostgreSQL 16 (done 29 Dec 2026, verified: dev1 login to OpenShift and Developer Hub, golden path all green)

Keycloak goes first among the big upgrades because OpenShift OAuth, Developer Hub, TPA, RHTAS and Vault all log in through it.

- [x] **Keycloak operator → `stable-v26` (26.6).** Channel is `stable-v24` (`platform/charts/keycloak/keycloak-operator/values.yaml`); 24 ended support 13 May 2025. Custom resource is already `k8s.keycloak.org/v2alpha1`; Done: `stable-v26` (26.6.10), hostname v2 (`hostname: https://<host>`, no `adminUrl`/`strict`), `proxy.headers: xforwarded`.

- [x] **Keycloak database → `registry.redhat.io/rhel9/postgresql-16`.** `platform/charts/keycloak/keycloak-db/values.yaml` uses `rhel8/postgresql-12:1` (upstream EOL). Fresh install, no data migration needed. Follow how Trusted Profile Analyzer already uses PostgreSQL 16. Done: `rhel9/postgresql-16:9.9-1798090327`; the password is derived from `common.password` in app-of-apps.

- [x] Verify all Keycloak consumers: OpenShift console login and logout (`openshift-oauth`), Developer Hub login, TPA (`wait-for-keycloak`), RHTAS OIDC, Vault.

Note: not an in-place upgrade. PostgreSQL 16 cannot start on the PG12 data directory, so an existing cluster needs the `rhdh-keycloak` namespace deleted (Argo CD recreates it; client secrets and realm object ids are deterministic, so consumers keep working). After that, restart the TPA `server` deployment: it caches the old realm's signing keys and answers uploads with 401. A fresh bootstrap needs none of this.

Found during Step 3: Keycloak 26.6 only accepts admin API tokens whose audience is the admin endpoint (built-in client scope `kc-admin-api`). The Developer Hub Keycloak org provider got HTTP 401 and synced no users. Fixed by defining `kc-admin-api` in the realm import's `clientScopes` and adding it to the `backstage-plugin` client (Keycloak creates built-in scopes only after importing the clients, so a bare reference is dropped; verified with a fresh realm re-import).

## Step 3: Developer Hub 2.1 (done 29 Dec 2026, verified: dev1 login, Keycloak user/group sync, all plugin backends, both golden paths green)

- [x] **Developer Hub → 2.1.** `platform/charts/developer-hub-prereqs/values.yaml` pins `fast-1.9` and `startingCSV: rhdh-operator.v1.9.3`; 1.9 ended support 9 Nov 2026. 2.1 is GA 10 Nov 2026 (OpenShift 4.22 and 5.0). Migrate the channel, the Backstage custom resource, and the dynamic-plugin overlays pinned to Backstage `1.45.3` in `platform/charts/developer-hub/templates/configmap-dynamic-plugins.yaml`.

What 2.1 changed (all in `platform/charts/developer-hub*`):
- `fast-2.1` / `rhdh-operator.v2.1.1`. Backstage CR stays `rhdh.redhat.com/v1alpha5`. Hub image is RHEL 10, local database PostgreSQL 18 (15 before): no in-place upgrade, delete the `rhdh` namespace on an existing cluster (the catalog is rebuilt from GitLab and Keycloak).
- No plugins in the hub image any more (`./dynamic-plugins/dist/...` is gone). Red Hat plugins: `oci://registry.access.redhat.com/rhdh/<name>:{{inherit}}` (digest from the operator's catalog index; escaped for Helm). Community plugins: `rhdh-plugin-export-overlays` builds for Backstage 1.54.9 (immobiliarelabs GitLab only has `bs_1.49.4__7.0.1`).
- Sign-in: the OIDC provider is a dynamic plugin now (`backstage-plugin-auth-backend-module-oidc-provider`), and `preferredUsernameMatchingUserEntityName` no longer exists: resolver `emailMatchingUserEntityProfileEmail`.
- Default entries ship their own `pluginConfig` with unset variables (`${GITLAB_HOST}`, `${OIDC_*}`), which fail backend startup. Our provider config moved into the plugin entries' `pluginConfig` (GitLab discovery provider renamed `default`).
- Argo CD: community `argocd-backend` (API under `/api/backstage-community-argocd`) replaces the Roadie backend; Roadie scaffolder module kept for `argocd:create-resources`. Tekton 4.x: `module: Legacy` on the mount point.
- The operator now creates default-deny NetworkPolicies in `rhdh` (egress 443/6443/DNS/DB only). Fine today because every integration goes through routes.
- New default: Lightspeed (`intelligent-assistant`) plugins and a `lightspeed-core` sidecar are enabled. Unused in the demo; disable if pod resources matter.

- [ ] Check in a browser: entity page tabs for a Quarkus app (Topology, CI/Tekton, CD/Argo CD, Image Registry/Quay, SonarQube card, GitLab), global header and application launcher. The SonarQube 1.3 frontend only ships a new-frontend-system plugin; its card could not be verified via API.

## Step 4: Quay 5.0

- [x] **Quay → `stable-5.0` (5.0.1).** Channel is named `stable-5.0` (not `stable-5`). Config bundle needed no changes; the one CR change is the new `cache` component, which the operator autofills (following `redis`), so it is listed in `quay-registry.yaml` to keep Argo CD in sync. 5.0 also creates NetworkPolicies for every managed component (default-deny in `quay-registry`); config job, NooBaa storage, pipeline push, RHDH proxy and the ACS integration all work with them.
  - Upgrade path: the 5.0.1 CSV has `olm.skipRange: >=3.18.0 <5.0.1`, so a running 3.13 cannot switch channel in place. Tested by deleting the `quay` Argo app, the 3.13 CSV and namespace `quay-registry`; the root app reinstalled it. The config job writes a new admin token to Vault (`quay/token`), RHDH picked it up without a restart; push secrets and ACS use user/password (unchanged). Images of apps built before the reinstall are gone.
  - Verified: `step4` golden path (push 10/10 tasks, tag-promote, validate, release-promote, all 4 environments Healthy).

## Step 5: Trusted Profile Analyzer 3.1.3

- [x] **TPA chart 1.2.6 → 3.1.3.** `tpa.chartVersion: "3.1.3"` (TPA 3.1, image `rhtpa/rhtpa-rhel10`, built from Trustify 0.6.z). Chart values carried over unchanged; the DB/importer init jobs now run `trustd db provision` instead of psql (default `initialization.mode: trustd`). Helm schema validation stays skipped (3.x uses `urn:` refs, which Helm 4.3 tolerates with warnings).
  - API break: in 3.x `POST /api/v2/sbom` is the deprecated *analyze* endpoint; upload moved to `POST /api/v3/sbom` (`task-upload-sbom-to-tpa.yaml`). Response and UI link `/sboms/<urn:uuid:…>` unchanged; labels stored. Importer API is under `/api/v3/importer`.
  - In-place upgrade of a populated instance works but is slow: `migrate-db` re-processes all imported documents (~240k after a few hours of CSAF/CVE/OSV import; ~100/s and falling with the 250m CPU limit on `tpa-postgresql`, ETA > 30 min). Tested instead by deleting both TPA apps and the namespace. Gotcha: deleting the app while an Argo hook Job runs leaves `argocd.argoproj.io/hook-finalizer` on the Job and the namespace stuck in Terminating; remove the finalizer.
  - Verified: `step5` golden path (push 10/10 incl. upload HTTP 201, tag-promote, validate, release-promote, all 4 environments Healthy).

## Step 6: Vault chart

- [x] **Vault off the 2022 manifest.** The frozen `vault-0.23.0` render (`vault:1.12.3-ubi`, `vault-k8s:1.1.0-ubi`) is replaced by the HashiCorp chart `vault` 0.35.0 as a dependency (alias `hashicorp`, `fullnameOverride`/`nameOverride: vault`): OpenShift mode, standalone, file storage, `vault:2.2.3-ubi` (newer than the 1.21 planned; certified tag on registry.connect.redhat.com). The agent injector is dropped (nothing used it; secrets come through External Secrets). Own templates keep the route (the chart's needs a fixed host), the auth ServiceAccount, the auto-unseal CronJob and the setup Job.
  - Vault 2.x changes checked: the new token requirement covers only `sys/rekey`, `sys/generate-root` and a DR endpoint (not `sys/unseal`); the IPC_LOCK requirement of 2.0.1 was dropped again in 2.0.2 (we run `disable_mlock`). `operator init -format=yaml` output is unchanged, so `unseal.sh` and the setup Job parse it as before (tested on a scratch 2.2.3 instance).
  - In-place upgrade (keeps the PVC; a reinstall would lose the tokens other jobs wrote to Vault): the immutable StatefulSet fields match only with `nameOverride: vault` (the alias otherwise changes the selector label). The old `vault-internal` Service is not headless and must be deleted once (immutable `clusterIP`). The app does not prune, so delete the old injector resources (Deployment, Service, ServiceAccount, NetworkPolicy, ClusterRole/Binding, MutatingWebhookConfiguration) by hand. `updateStrategy: OnDelete`: delete `vault-0` to roll; postStart unsealed it, data intact.
  - Verified: all 44 ExternalSecrets synced, auto-unseal CronJob healthy, `step6` golden path (push, tag-promote, validate, release-promote, all 4 environments Healthy).

## Final check

- [x] **Fresh bootstrap of the whole platform.** Steps 2–6 were verified in place on one cluster (reinstalling Keycloak, RHDH, Quay and TPA namespaces; upgrading Vault). Run `bootstrap.sh` on a new cluster and one golden path (`test-app.sh`, `test-order.sh`) to confirm the combined state.
  Done 30 Dec 2026: all 18 apps Synced/Healthy 18 min after `bootstrap.sh` (cluster with an existing
  `rhbk` identity provider and `sso.` host, both handled); `test-app.sh claims-early` built,
  scanned and deployed to dev; `test-order.sh claims-db` + `verify-db.sh` OK (PostgreSQL 17).

## Deferred

- [ ] **Drop `NODE_TLS_REJECT_UNAUTHORIZED=0`** on the Developer Hub pod (`platform/charts/developer-hub/templates/backstage-cr.yaml`). It turns off TLS verification for the whole hub. Try it as its own experiment after Step 3; plugins calling internal services over service-CA certificates may break.

- [ ] **Recheck the syft tag before each demo.** `registry.redhat.io/rh-syft-tech-preview/syft-rhel9:1.29.0` is the right registry and still Technology Preview. Do not swap in upstream syft.

- [ ] **GitLab images.** `quay.io/redhat-gpte/gitlab:17.4.1` and `quay.io/redhat-gpte/gitlab-postgresql:14` (`platform/charts/gitlab/`). Training images; PostgreSQL 14 is upstream EOL. Bump the GPTE images or move the database to `rhel9/postgresql-16`. Database password `passw0rd` is in Git.

- [ ] **SonarQube image and database.** `quay.io/kenmoini/sonarqube:34b8fd8` (personal image, no version) on untagged `rhel8/postgresql-15` (`platform/charts/sonarqube/values.yaml`). Move the database to `rhel9/postgresql-16:1` and pin a SonarQube LTS release on UBI.

## Leave as-is

- OpenShift GitOps operator channel `latest`, task image `openshift-gitops-1/argocd-rhel9:v1.23.0`.
- `ose-cli-rhel9:v4.22` and `ose-tools-rhel9:v4.22`. Match the 4.22 demo cluster.
- `pipelines-git-init-rhel9:v1.25.0`.
- OpenShift Data Foundation: empty channel means the catalog default.
- External Secrets Operator: `redhat-operators`, `stable-v1`.
- Advanced Cluster Security: channel `stable` (floats to 5.0, current full support).
- Trusted Artifact Signer operator: channel `stable`.
- `rhel9/redis-7:9.9-1797956864`.
- CloudNativePG on `certified-operators`, images `ghcr.io/cloudnative-pg/postgresql` 16/17/18. Documented exception. No Red Hat PostgreSQL operator. Crunchy is also only certified and would be a rewrite.
