# Make the platform charts read like hand-written, learnable GitOps

Goal: someone reading `platform/` should see how a platform engineer would set this up, not a
pile of copied or generated resources and scripts. Findings come from a review of all charts,
templates and scripts on 30 Dec 2026.

Work in phases, one commit per phase. Phases 2-4 change behaviour: verify each with a full
`bootstrap.sh` on a **fresh cluster**, then `./scripts/ready.sh --wait` and both golden paths.

How to check a refactoring doesn't change what gets deployed: render every Application the way
Argo CD does (app-of-apps first, then each child chart with the `valuesObject` it receives) before
and after the change, and diff the normalized output. The phase 1 helpers (`render.sh`,
`compare.sh`) lived in `/tmp/render` and are gone; rewrite them if needed (~40 lines with helm, yq, jq).

## Phase 1: low-risk cleanup (done, `e4a389a`, `3ad921e`)

- [x] Flatten umbrella charts with always-on local subcharts: `acs`, `quay`, `keycloak`, `rhtas`
- [x] One file per task (ServiceAccount + RBAC + Job + script), e.g. `acs/templates/api-token-job.yaml`
- [x] File names `<subject>-<kind>.yaml`; Chart names match directories, real descriptions
- [x] Remove helm-create leftovers: `.helmignore`, boilerplate `_helpers.tpl`, the
      `argocd.enabled`/`argocd.syncwave` helpers (literal annotations, same waves), `nameOverride`
      plumbing, unused values
- [x] app-of-apps: `valuesObject` everywhere, no `operatorSource` helper, `sonarqubeHost` helper,
      openshift-pipelines on the shared syncPolicy (its exception had no reason)
- [x] Bugs: Vault `unseal.sh` syntax; `vault.namespace` used as pod name (Quay, GitLab); Keycloak
      stray `volumes:` key, duplicate route annotations, plugin SA derived from realm name, RHTAS
      client redirect URIs from values; TPA wait pod matching the Postgres Service; GitLab `debug`
      task printing the root token and dead repo-import playbook code; random-password fallbacks
      replaced by `required`; OAuth client secret in wave -1
- [x] Tekton tasks without the `-secured` suffix; scripts `test-db.sh` / `cleanup-db.sh`
- [x] Rolled out on the demo cluster (upgrade, not fresh): all apps Synced/Healthy, `ready.sh` READY
- [ ] Not yet verified with a fresh-cluster bootstrap. Do this first in the next session.

Notes from the rollout:
- Removing `serviceAccountName` from a running Deployment doesn't work: the deprecated
  `serviceAccount` field stays and the API server fills the old name back in. Hence the explicit
  `keycloak-db` / `tpa-postgresql` ServiceAccounts.
- On upgrades, a child app can render the new chart with the old values before app-of-apps has
  updated them. The sync retries then stay stuck with the old state; terminate the operation once.
  Fresh installs are not affected.

## Phase 2: RBAC and Vault (behaviour changes)

- [ ] `developer-hub-prereqs`: replace the `default` SA cluster-admin binding and the Ansible
      `sa-token-writer` Job. Use a dedicated `rhdh-kubernetes` ServiceAccount with a
      `kubernetes.io/service-account-token` Secret, bound to `view` (or a narrow ClusterRole), read
      directly by the Backstage CR (no Vault round trip). Remove `rhdh/kubernetes-sa-token` from Vault
      and ARCHITECTURE.md §6.
- [ ] Vault: drop the cluster-wide `edit` binding of the Vault server SA (`vault-edit-clusterrolebinding.yaml`).
      Run the setup Job as its own SA with only what it needs.
- [ ] Vault unseal: today the postStart hook, `unseal.sh` on the PVC and a CronJob that starts a pod
      **every minute** all do it. Replace them with one documented mechanism (e.g. an init/unseal
      sidecar or a single Job + postStart), clearly marked as a demo shortcut. Root token and unseal
      keys sit in plaintext on the PVC and in Secret `vault-token`; say so.
- [ ] Vault setup: rewrite `setup-job.yaml` as a short idempotent bash script (Vault HTTP API or
      `vault` CLI with `VAULT_ADDR`), no Ansible EE image and no `oc exec --tty`. Secrets come from a
      Secret, not a ConfigMap. `vault auth enable kubernetes` must tolerate re-runs.
      `rhdh/backend-secret` must not be regenerated on every run (ESO `Password` generator?).
- [ ] Decide vault's own syncPolicy (`automated: {}`, no prune/self-heal, no retry; no reason
      recorded). Use the shared one unless there's a real reason, and write the reason down if there is.
- [ ] One way to write generated credentials into Vault. Today the ACS, Quay, GitLab and SonarQube
      Jobs `oc exec` into `vault-0`, which needs cluster-wide `pods/exec` + secrets. Use the Vault API
      with a scoped token, or ESO `PushSecret`. Then narrow the ClusterRoles to namespaced Roles.
- [ ] ACS `quay-integration-job.yaml`: replace with an ExternalSecret with a `dockerconfigjson` template.
- [ ] ACS: pull the shared "wait for Central" shell into one place. Note that `copy-ingress-cert`
      copies the router cert once (doesn't follow rotation), or use reencrypt.
- [ ] Quay `config-job.yaml`: make it idempotent (`user/initialize`, org creation fail on re-run with
      `backoffLimit: 100`). Drop the direct Postgres token update and the magic
      `observedGeneration == 2`. Passwords from a Secret. Nothing reads `quay-admin-token`; remove it.
- [ ] Move NooBaa BackingStore sizing out of the Quay chart (`noobaa-status-job.yaml`) to `odf` /
      the platform. Then drop section 3 of `scripts/check.sh`.
- [ ] SonarQube: one PostSync Job instead of three repeated wait/auth loops. Don't revoke and
      regenerate the RHDH token on every sync. Narrow `vault-token` RBAC to the vault namespace.
- [ ] GitLab: the in-container `sed` on `doorkeeper.rb` is lost on restart (use config instead), a new
      PAT is minted on every Job run, the SA gets both anyuid and privileged, gitlab and postgres
      run `privileged: true`. Check what is really needed.
- [ ] GitLab PAT of `root` in every app namespace (`templates/quarkus-app/gitops/build/externalsecrets.yaml`):
      use a group/project token or document it as a demo shortcut.
- [ ] External Secrets `vault-clustersecretstore.yaml`: pick `serviceAccountRef` *or* the legacy
      token `secretRef`, and move the auth SA out of `default`.
- [ ] Developer Hub: test without `NODE_TLS_REJECT_UNAUTHORIZED=0` (the Kubernetes plugin already
      has `skipTLSVerify`). Remove it if everything works.
- [ ] `rhdh-gitops`: `common.password` is plaintext in the Application spec; use a derived secret.
- [ ] Standardize setup Jobs on bash + `ose-cli` (no Ansible EE images). Use either hooks with
      `BeforeHookCreation` or plain Jobs, and say why in each Job's header comment.

## Phase 3: Keycloak realm and TPA

- [ ] Rewrite `keycloak/templates/realm-import.yaml` (2,200-line export with all built-in clients,
      flows, roles, `keycloakVersion: 24.0.8`) by hand. Keep only realm settings, groups, users, the
      six real clients and their mappers (~300 lines). Then the ID helper in `_helpers.tpl` can go.
- [ ] TPA: move the ~90 lines of inline values from `app-of-apps/templates/tpa.yaml` into a
      `platform/charts/tpa` wrapper chart (TPA chart as dependency) next to its prerequisites. Drop the
      odd `trusted-profile-analyzer/charts/tpa-prerequisites` path.
- [ ] TPA prerequisites: the PreSync `wait-for-keycloak` blocks Postgres and the bucket claim,
      although only the TPA app needs Keycloak. Move the wait to where it's needed.

## Phase 4: one pattern each

- [ ] One way to run Postgres. Today gitlab (GPTE image, privileged), keycloak-db and tpa-postgresql
      (rhel9 pg16) and sonarqube (rhel8 pg15, no tag) differ. Pick one (keycloak-db style or CloudNativePG,
      which the platform installs anyway).
- [ ] SonarQube image: personal `quay.io/kenmoini/sonarqube` with `pullPolicy: Always`. Use an official
      image. Remove the duplicate `JDBC_*` env and the empty LDAP vars.
- [ ] Quarkus template: ship the 13 generic Tasks once from the platform (e.g. in the
      openshift-pipelines chart, cluster resolver). App GitOps repos keep only Pipelines, triggers,
      RBAC and secrets ("the platform owns the supply-chain tasks, teams own their pipelines"). Then
      fold push/tag-promote and validate/release-promote duplication, and drop section 2 of `check.sh`.
- [ ] Quarkus template: add `managedNamespaceMetadata` like the postgres template, and mention
      ApplicationSet as the next step for the four per-env Applications in the docs.
- [ ] template-publisher: the CloudNativePG Subscription doesn't belong there; give it its own small
      chart (or put it next to the database template docs).
