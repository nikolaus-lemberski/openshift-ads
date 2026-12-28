# OpenShift Advanced Developer Suite Demo

An end-to-end demo of an **Internal Developer Platform** on OpenShift with the
**Red Hat Advanced Developer Suite**: Red Hat Developer Hub (RHDH) as the portal, golden-path
software templates, and a trusted software supply chain that builds, scans, signs and promotes every
change through GitOps. No tickets, no manual steps, no credentials in Git.

| Golden path | What the developer gets | Built on |
|---|---|---|
| [**Order PostgreSQL Database**](#golden-path-1-order-postgresql-database) | A database in its own namespace ~2 min after filling in a form, with generated credentials, a GitOps repo and a catalog entry | GitLab, Argo CD, CloudNativePG |
| [**Create Quarkus REST Application**](#golden-path-2-create-quarkus-rest-application) | A new service with source and GitOps repos, a secured pipeline and dev/preprod/prod environments, promoted by Git tag and GitLab release | OpenShift Pipelines, Tekton Chains, ACS, Trusted Artifact Signer, Trusted Profile Analyzer, Conforma, SonarQube, Quay, Argo CD |

```
                 ┌──────────────── Red Hat Developer Hub ────────────────┐
 Developer ────► │ Software templates · Catalog · TechDocs · Plugin tabs │
                 └───────────┬───────────────────────────────────────────┘
                             ▼
             GitLab (source + GitOps repos) ──► Argo CD ──► OpenShift namespaces
                             │
                             ▼
      push      build & test ─► SonarQube ─► ACS scan + checks ─► SBOM → Quay + TPA ─► dev
      tag       build ─► ACS ─► SBOM ─► Chains signs ─► Conforma ─► preprod
      release   signed tag image ─► Conforma ─► prod
```

How it works (workflows, pipelines step by step, signing and verification, components and their
configuration, design decisions): [ARCHITECTURE.md](ARCHITECTURE.md).

| Area | Components |
|---|---|
| Developer portal | Red Hat Developer Hub, Keycloak (login for RHDH, OpenShift, TPA and gitsign) |
| Trusted software supply chain | OpenShift Pipelines with Tekton Chains, Advanced Cluster Security, Trusted Artifact Signer, Trusted Profile Analyzer, Conforma, SonarQube |
| Source and artifacts | GitLab, Quay |
| Delivery | OpenShift GitOps (Argo CD) |
| Secrets | Vault + External Secrets Operator |
| Data services | CloudNativePG operator (certified partner operator, **not a Red Hat supported product**) |

## Set up (~30-45 min)

One bash script installs OpenShift GitOps and a root Argo CD Application; Argo CD installs
everything else from `platform/` in this Git repo.

> [!NOTE]
> **Cluster for Red Hat associates:** order [OpenShift Container Platform Cluster](https://catalog.demo.redhat.com/catalog/babylon-catalog-prod/order/published.ocp4-cluster.prod)
> from the Red Hat Demo Platform catalog (Red Hat internal), OpenShift `4.22`. Both cloud providers
> meet all prerequisites:
> - Cloud Provider `cnv` (includes ODF): Cluster size `multinode`, 3 workers with `16` CPU / `64Gi`
>   memory.
> - Cloud Provider `aws` (no ODF, `bootstrap.sh` installs the standalone Multicloud Object Gateway):
>   worker instance type and count from this table (tested: 3 × `m5a.4xlarge`):
>
>   | Worker instance type | vCPU / memory | Workers |
>   |---|---|---|
>   | `m5a.4xlarge` (recommended) | 16 / 64 GiB | 3 |
>   | `m5a.2xlarge` | 8 / 32 GiB | 6 |
>   | `m5a.8xlarge` | 32 / 128 GiB | 2 |
>
> **Everyone else:** an OpenShift 4.22 cluster (the tested version; 4.20+ works) of the same size,
> with cluster-admin and:
> - a default StorageClass (any, all volumes are ReadWriteOnce)
> - the ODF Multicloud Object Gateway for Quay and TPA: if the cluster has no ODF, `bootstrap.sh`
>   detects it and Argo CD installs the ODF operator with a standalone Multicloud Object Gateway
>   (NooBaa on the default StorageClass, no Ceph; needs an ODF entitlement)
> - a trusted certificate for `*.apps` (all components verify TLS; `bootstrap.sh` stops otherwise)

Why that size: everything that runs on workers requests ~29 CPU / 73 GiB (platform, Multicloud
Object Gateway, OpenShift's own workloads, demo apps; ACS and TPA are the largest), plus ~0.4 CPU /
3 GiB of per-node agents on every worker. CPU requests are the limit: the counts above keep them
at about two thirds of the workers' capacity, even when the control plane takes nothing, leaving room for
pipeline builds, Quay's Clair database load and extra demo apps. Single pods need up to 8 GiB.
Details: [ARCHITECTURE.md](ARCHITECTURE.md#7-maintaining-the-platform).

```bash
git push origin main                                  # Argo CD installs what's in Git, not your working copy
oc login ...                                          # as cluster-admin
platform/bootstrap/bootstrap.sh                       # asks for the repo URL and a password
oc get applications.argoproj.io -n openshift-gitops   # wait until all are Synced/Healthy
```

- **Repository:** the script asks for the Git URL Argo CD installs from; Enter takes this repo,
  `https://github.com/nikolaus-lemberski/openshift-ads.git`. Using a fork? Enter its https URL, or
  skip the prompt with `REPO_URL=https://github.com/<you>/openshift-ads.git`.
- **Password:** the script asks for one password for all users (`dev1`, `dev2`, `pe1`, `pe2`) and
  admins (GitLab `root`, Quay `quayadmin`, ACS/SonarQube `admin`): at least 8 characters from
  `A-Z a-z 0-9 . _ ~ @ % + -`, starting with a letter. Empty = generated; `ADMIN_PASSWORD=<password>`
  skips the prompt. It prints URLs and password at the end, and keeps the password on re-runs.
  Forgot it? `oc exec -n vault vault-0 -- vault kv get -field=value kv/secrets/common/password`
- **Private repo:** add a read-only deploy key (`gh repo deploy-key add <key>.pub`) and run with
  `REPO_URL=git@github.com:<you>/openshift-ads.git REPO_SSH_KEY=~/.ssh/<key>`.
- **Clusters that aren't empty:** existing identity providers are kept; add more via
  `openshiftOAuth.extraIdentityProviders` in the root Application. If `sso.<apps domain>` is taken,
  the demo Keycloak moves to `rhdh-sso.<apps domain>`.
- **ACS needs ~45 min more:** after all apps are Synced/Healthy, the ACS Scanner V4 still loads its
  vulnerability database (about 45 minutes after `bootstrap.sh` on a fresh cluster). Until then,
  the `acs-image-scan` / `acs-image-check` pipeline tasks fail with `the matcher is not initialized:
  initial load for the vulnerability store is in progress`. Bootstrap well ahead of the demo; to
  check: `oc logs -n stackrox deploy/scanner-v4-matcher | grep -c '"completed bundle update"'`
  matches the count of `"starting bundle update"`. A build that failed this way just needs a re-run
  (e.g. **Rerun** on the PipelineRun in the console).
- **Templates** are published automatically: on every commit, the `template-publisher` job pushes
  `templates/` to GitLab `rhdh/golden-path-templates`, and RHDH picks them up within 5 min.

## Demo flow

Use two browser windows: a **private window as `pe1`** (platform engineer) and a **normal window
as `dev1`** (developer). Before the audience arrives, open one entity's Docs tab once (the first
TechDocs build briefly loads the RHDH backend). On a fresh cluster, give ACS about 45 minutes
after bootstrap before the first build ([why](#set-up-30-45-min)).

0. **`pe1` shows the golden paths:** the template repo `rhdh/golden-path-templates` in GitLab,
   owned and versioned by the platform team. To show how a template gets into the portal:
   **Create → Import an existing Git repository**, paste
   `https://gitlab-gitlab.<apps-domain>/rhdh/golden-path-templates/-/blob/main/catalog-info.yaml`
   → **Analyze**. The templates are already registered, so the wizard offers **Refresh**.

   ![pe1: Import an existing Git repository](images/pe1-import-template.png)
1. **`dev1` orders a database** ([golden path 1](#golden-path-1-order-postgresql-database)).
2. **`dev1` creates a new service** ([golden path 2](#golden-path-2-create-quarkus-rest-application))
   and takes it from the first commit to production.

## Golden path 1: Order PostgreSQL Database

The template creates a GitOps repo `<group>/<name>-db-gitops` in GitLab, Argo CD provisions a
CloudNativePG `Cluster` in namespace `<name>-db`, and RHDH registers a `Resource <name>-db`.

### Demo script

1. **`dev1`:** **Create… → Order PostgreSQL Database → Choose.** Guardrails (sizes, versions)
   instead of tickets.

   ![dev1: template card on the Create page](images/dev1-template-card.png)

2. Enter `inventory`, owner `devteam1`, system `parasol-insurance`, small, PG 17, `parasol` → **Create**.

   ![dev1: order form, page 1 of 4](images/dev1-order-form.png)

3. Task page: 4 steps (~10 s) and the **Connection details** box. No password is shown or stored in Git.

   ![dev1: order run with links and connection details](images/dev1-order-run.png)

4. **GitOps repository:** `database/cluster.yaml` is the whole database.
5. **Argo CD application:** bootstrap → child app → Cluster turns Healthy (~2 min).
6. **Open in catalog:** relations, Argo CD, Kubernetes/Topology and Docs tabs.
7. Optional day 2: raise `storage.size` in GitLab → **Refresh** in Argo CD → PVC grows online.

| Size | CPU req/limit | Memory req/limit | Storage |
|---|---|---|---|
| small | 250m / 1 | 512Mi / 1Gi | 5Gi |
| medium | 500m / 2 | 1Gi / 2Gi | 10Gi |
| large | 1 / 4 | 2Gi / 4Gi | 20Gi |

Apps connect via Service `<name>-rw` and Secret `<name>-app` (`username`, `password`, `uri`,
`jdbc-uri`, …):

```yaml
env:
  - name: QUARKUS_DATASOURCE_JDBC_URL      # Spring: SPRING_DATASOURCE_URL
    valueFrom: { secretKeyRef: { name: <name>-app, key: jdbc-uri } }
```

### Rehearse and clean up

```bash
./scripts/test-order.sh inventory medium 18 devteam1   # order via API, no UI login
./scripts/verify-db.sh inventory-db inventory          # waits for ready, then runs psql via the Secret
./scripts/cleanup.sh inventory                         # everything for that DB
./scripts/cleanup.sh --template                        # the template repo and its catalog location (both templates)
```

## Golden path 2: Create Quarkus REST Application

The template creates a Quarkus REST service with a source repo `<group>/<name>`, a GitOps repo
`<group>/<name>-gitops` (pipelines and environments, owned by the platform team) and the
namespaces `<name>-dev`, `-preprod` and `-prod`. The pipelines are derived from the upstream
[Parasol Insurance secured pipelines](https://github.com/redhat-ads-tech/ocp-app-platform-demo-rhdh-templates).

| Git event (source repo) | Pipeline | Result |
|---|---|---|
| push to `main` (and once after creation) | `<name>-push`: build + tests, SonarQube, image `:latest`, ACS checks, signed SBOM → Quay + TPA | **dev** |
| tag `v1.0.0` | `<name>-tag-promote` (build `:v1.0.0`, ACS, SBOM), then `<name>-validate`: wait for the Chains signature, Conforma | **preprod** |
| GitLab release `v1.0.0` | `<name>-release-promote`: same image (no rebuild), Conforma | **prod** (2 replicas) |

Every deployment is a commit of the image **digest** to the GitOps repo, so each environment runs
exactly the image that was scanned (and for preprod/prod: signed and verified). Environments run 0
replicas until their first deployment. The catalog Component has Argo CD, Kubernetes/Topology, CI,
Image Registry, SonarQube, GitLab, Docs and API tabs, plus links to both repos and the three app
URLs (`https://<name>-<env>.<apps-domain>`). The API tab reads the OpenAPI definition from the
dev app, so it shows a processing error until the first dev deployment.

### Demo script

1. `dev1`: **Create… → Create Quarkus REST Application**, name `claims-api`, owner `devteam1`,
   system `parasol-insurance`, group `parasol` → **Create** (~10 s).
2. **Open in catalog → CI**: the first push pipeline is already running (~5-8 min). Meanwhile:
   **Argo CD** tab (4 apps), source and GitOps repos in GitLab.
3. Dev is up: the GitOps repo gets the commit "Deploy latest to dev". Open **App (dev)** from the
   links. **Image Registry** shows `latest` with its signature and attestations
   (`sha256-….sig` / `.att`: Chains provenance and the signed SBOM).
4. Promote to preprod: in the **source** repo `<group>/<name>` (only it has the webhook), GitLab
   **Code → Tags → New tag** `v1.0.0`. CI shows `tag-promote`, then `validate`; **App (preprod)**
   shows `v1.0.0` (~8 min).
5. Promote to prod: same repo, **Deploy → Releases → New release** for `v1.0.0`.
   `release-promote` (~2 min) → **App (prod)** shows `v1.0.0`.

### Optional: commit signing (gitsign)

The template checkbox **Verify commit signatures** (default off) makes the push and tag pipelines
reject commits that aren't signed by their author via gitsign (Keycloak login, our Sigstore; see
[ARCHITECTURE.md 4.4](ARCHITECTURE.md#44-commit-signing-optional)). The scaffolder's initial commit
is unsigned, so dev stays at 0 replicas until the first signed push.

Laptop setup for `dev1` (also in the Docs tab of every app created with the option):

```bash
# gitsign: OpenShift console -> ? -> Command line tools -> Red Hat Trusted Artifact Signer
gitsign initialize --mirror=https://tuf-trusted-artifact-signer.<apps-domain> \
  --root=https://tuf-trusted-artifact-signer.<apps-domain>/root.json
git config user.email dev1@rhdemo.com     # in the clone; must match the Keycloak email
git config commit.gpgsign true
git config gpg.format x509
git config gpg.x509.program gitsign
git config gitsign.clientID trusted-artifact-signer
```

Demo: push an unsigned commit (`git -c commit.gpgsign=false commit …`) → `verify-commit` fails with
"commit has no gpgsig". Push a signed one (log in as `dev1` in the browser) → "Good signature from
dev1@rhdemo.com", the build continues and deploys dev.

### Rehearse and clean up

```bash
./scripts/test-app.sh claims-api                      # create via API, no UI login
./scripts/promote-app.sh claims-api v1.0.0            # tag     -> preprod
./scripts/promote-app.sh claims-api v1.0.0 --release  # release -> prod
./scripts/cleanup-app.sh claims-api                   # apps, namespaces, repos, catalog entry
VERIFY_COMMITS=true ./scripts/test-app.sh claims-api  # with "Verify commit signatures" (no first build)
```

`cleanup-app.sh` leaves the Quay repo and the SonarQube project behind; a re-created app with the
same name just pushes new tags.

## Repository layout

| Path | Content |
|---|---|
| `templates/` | The RHDH templates `postgres-database` and `quarkus-app` (`source/` = app repo, `gitops/` = GitOps repo with pipelines) |
| `scripts/` | Rehearse/cleanup scripts above, `publish-template` for trying template changes, shared `lib.sh` |
| `platform/` | `bootstrap/` (script, GitOps operator, root Application), `charts/` (app-of-apps and one chart per component), `catalog/` (System `parasol-insurance`) |
| `images/` | Screenshots used in this README |

## Good to know

- **No hard-coded cluster values, no stored tokens.** The scripts detect the apps domain and GitLab
  host and read the GitLab root token and RHDH API token from the cluster at run time (override
  with `GITLAB_TOKEN` / `RHDH_TOKEN`).
- **Don't reuse a name you just deleted.** The old namespace stays `Terminating` for 15+ min.
- **Changing templates:** cluster-specific values use placeholders (`{{ gitlab_host }}`,
  `{{ cluster_subdomain }}`, `{{ keycloak_host }}`, `{{ rhdh_host }}`, `{{ rhdh_gitops_namespace }}`)
  **only in `template.yaml`**, passed to the skeleton as `values.*`. `scripts/publish-template.sh`
  publishes your working copy without a commit (the next job run overwrites it). `publish:gitlab`
  in RHDH 1.9 rejects a `description` input.
- **Maintaining `platform/`:** forked from upstream charts; what was changed and why is in
  [ARCHITECTURE.md 7](ARCHITECTURE.md#7-maintaining-the-platform).
