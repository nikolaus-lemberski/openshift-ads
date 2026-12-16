# OpenShift Advanced Developer Suite Demo

An end-to-end demo of an **Internal Developer Platform** on OpenShift with the
**Red Hat Advanced Developer Suite**: Red Hat Developer Hub (RHDH) as the portal, golden-path
software templates, and a trusted software supply chain that builds, scans, signs and promotes every
change through GitOps.

Developers get two golden paths in RHDH:

| Golden path | What the developer gets | Built on |
|---|---|---|
| [**Order PostgreSQL Database**](#golden-path-1-order-postgresql-database) | A database in its own namespace ~2 min after filling in a form, with generated credentials, a GitOps repo and a catalog entry | GitLab, Argo CD, CloudNativePG |
| [**Create Quarkus REST Application**](#golden-path-2-create-quarkus-rest-application) | A new service with source and GitOps repos, a secured pipeline and dev/preprod/prod environments, promoted by Git tag and GitLab release | OpenShift Pipelines, Tekton Chains, ACS, Trusted Artifact Signer, Trusted Profile Analyzer, Conforma, SonarQube, Quay, Argo CD |

No tickets, no manual steps, no credentials in Git.

```
                 ┌──────────────── Red Hat Developer Hub ────────────────┐
 Developer ────► │ Software templates · Catalog · TechDocs · Plugin tabs │
                 └───────────┬───────────────────────────────────────────┘
                             ▼
             GitLab (source + GitOps repos) ──► Argo CD ──► OpenShift namespaces
                             │
                             ▼
      Tekton pipeline: build & test ─► SonarQube ─► ACS scan ─► SBOM → TPA
                       ─► Chains + Trusted Artifact Signer (signature, provenance)
                       ─► Conforma policy check ─► GitOps commit (preprod / prod)
```

## Platform components

| Area | Components |
|---|---|
| Developer portal | Red Hat Developer Hub, Keycloak (login for RHDH, GitLab and OpenShift) |
| Trusted software supply chain | OpenShift Pipelines with Tekton Chains, Advanced Cluster Security (scan + policy check), Trusted Artifact Signer (Sigstore: Fulcio, Rekor, TUF), Trusted Profile Analyzer (SBOMs), Conforma (Enterprise Contract), SonarQube |
| Source and artifacts | GitLab, Quay |
| Delivery | OpenShift GitOps (Argo CD; instance `rhdh-gitops` for the template apps) |
| Secrets | Vault + External Secrets Operator |
| Data services | CloudNativePG operator (certified partner operator, **not a Red Hat supported product**) |

## Two ways to run it

| | [A: On the RHDP base demo](#option-a-on-the-rhdp-base-demo-5-min) | [B: On a fresh OpenShift cluster](#option-b-on-a-fresh-openshift-cluster-3045-min) |
|---|---|---|
| Starting point | RHDP catalog item **OpenShift Advanced App Platform Demo** (Red Hat internal) | Any OpenShift 4.20+ cluster, e.g. RHDP **OpenShift Container Platform Cluster** |
| Installs | Only the CloudNativePG operator and the templates. Nothing the base demo manages changes | The whole platform from `platform/` (one script, then Argo CD installs the rest from Git) |
| Time | ~5 min | ~30-45 min |
| Extras | Base demo extras: Dev Spaces, Parasol Insurance app, Jira stub, Lightspeed, … | Trimmed to what the two golden paths need |

The [demo scripts](#golden-path-1-order-postgresql-database) and the `test-*`, `verify-db`,
`promote-app` and `cleanup*` scripts work the same on both.

### Option A: On the RHDP base demo (~5 min)

| | |
|---|---|
| **RHDP catalog item** (Red Hat internal) | OpenShift Advanced App Platform Demo |
| **Order link** | https://catalog.demo.redhat.com/catalog/babylon-catalog-prod/order/published.ocp4-adv-app-platform-demo.prod |
| **Upstream sources** | [`ocp-app-platform-demo-helm`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-helm), [`…-developer-hub-config`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-developer-hub-config), [`…-rhdh-templates`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-rhdh-templates) |

The base demo already brings OpenShift, RHDH, OpenShift GitOps, internal GitLab, Keycloak and
the Trusted Application Pipeline. This repo only **adds** objects on top of it.

```bash
oc login ...                                # as cluster-admin
./scripts/check-environment.sh              # base demo in place?
oc apply -k prerequisites/operator          # install CloudNativePG (~1-2 min)
oc get csv -n openshift-operators | grep cloudnative-pg     # wait for "Succeeded"
./scripts/publish-template.sh               # templates -> GitLab rhdh/postgres-self-service
```

The operator is a Subscription to `cloudnative-pg` (`certified-operators`, channel `stable-v1`) in
`openshift-operators`, using the demo's existing `global-operators` OperatorGroup.

Then register the templates in the catalog in one of these ways:

- **In the UI, as platform engineer (good for the demo).** Open RHDH in a **private browser
  window** and log in as `pe1`. Go to **Create → Import an existing Git repository**, paste the
  location URL printed by the script
  (`https://gitlab-gitlab.<apps-domain>/rhdh/postgres-self-service/-/blob/main/catalog-info.yaml`)
  → **Analyze → Import**. If auto-discovery was faster, the wizard offers **Refresh** instead.
  The private window keeps the `pe1` session separate from `dev1`, who uses the normal window.

  ![pe1: Import an existing Git repository](images/pe1-import-template.png)
- **By script:** `./scripts/publish-template.sh --register`
- **Do nothing:** the GitLab catalog provider finds the repo within 5 min.

Re-run `publish-template.sh` after changing a template.

### Option B: On a fresh OpenShift cluster (~30-45 min)

`platform/` installs the whole platform on a plain OpenShift cluster, the same way RHDP installs
the base demo: one bash script installs OpenShift GitOps and creates **one** root Argo CD
Application, and Argo CD installs the rest from Git.

```
bootstrap.sh ──► GitOps operator + Argo CD settings ──► Application app-of-apps (platform/charts/app-of-apps)
   wave 0  Vault, External Secrets, OpenShift Pipelines, ACS
   wave 1  GitLab, Keycloak, Quay, Argo CD instance rhdh-gitops
   wave 2  SonarQube, Trusted Artifact Signer, TPA prerequisites, Developer Hub operator
   wave 3  Developer Hub, Tekton Chains config, OpenShift OAuth (Keycloak login), TPA
   wave 4  self-service-addon: CloudNativePG operator + job that publishes templates/ to GitLab
```

**Cluster:** order [OpenShift Container Platform Cluster](https://catalog.demo.redhat.com/catalog/babylon-catalog-prod/order/published.ocp4-cluster.prod)
from the Red Hat Demo Platform catalog. It comes with ODF, a trusted `*.apps` certificate and an
SSO Keycloak, so all prerequisites below are met:

| Field | Value |
|---|---|
| Cloud Provider | `cnv` |
| OpenShift Version | `4.22` |
| Cluster size | `multinode` |
| Worker count | `3` |
| Worker CPU | `16` |
| Worker memory | `64Gi` |

Why this size, measured on a single-node test cluster (32 CPU, 128 GiB) with everything
installed except Developer Hub:

| | CPU | Memory |
|---|---|---|
| Platform, requested (what the scheduler reserves) | 16.4 | 48.6 GiB |
| Platform, actually used (idle) | 4.2 | 25.5 GiB |
| OpenShift + RHDP add-ons (ODF client, SSO Keycloak, cert-manager), requested | 13.0 | 42.5 GiB |

The biggest requesters are ACS (10.5 CPU / 20 GiB: Central DB alone 4 CPU / 8 GiB) and TPA
(16.5 GiB: server and importer 8 GiB each). Single pods must fit on one node, so workers with
8 or 16 GiB don't work, and 2 × 32 GiB is too tight once Developer Hub, the OpenShift pods on the
workers and demo workloads (Maven builds, Quarkus app in 3 environments, Postgres clusters) come
on top. Quay's Clair scanner is disabled: it isn't used (ACS scans) and its initial database load
alone took 6 CPU / 28 GiB. A single node stays under the 250 pods per node limit only barely
(~215 pods), another reason for multiple workers.

**Prerequisites** (RHDP provides them outside the demo, so they aren't part of `platform/`):

| | |
|---|---|
| OpenShift 4.20+, cluster-admin | see the cluster size above |
| ODF | default StorageClass, and the Multicloud Object Gateway (`openshift-storage.noobaa.io`, S3 route `s3-openshift-storage`) for Quay and TPA |
| Trusted certificate for `*.apps` | Argo CD clones from GitLab, Chains/cosign talk to Quay, Rekor and TUF, OIDC logins go to Keycloak, all with TLS verification. RHDP uses cert-manager with Let's Encrypt. `bootstrap.sh` stops if the certificate isn't trusted |
| This repository on a Git server | public, or private with a read-only deploy key (see below) |

```bash
git push origin main                                  # Argo CD installs what's in Git, not your working copy
oc login ...                                          # as cluster-admin
REPO_URL=https://github.com/<you>/openshift-ads.git platform/bootstrap/bootstrap.sh
oc get applications.argoproj.io -n openshift-gitops   # wait until all are Synced/Healthy (~30-45 min)
```

Private repo: create a key pair, add the public key as a read-only deploy key
(`gh repo deploy-key add <key>.pub`), and pass the SSH URL plus the private key. The script stores
it as an Argo CD repository secret and for the template publishing job:

```bash
REPO_URL=git@github.com:<you>/openshift-ads.git REPO_SSH_KEY=~/.ssh/<key> platform/bootstrap/bootstrap.sh
```

Clusters that aren't empty: the script keeps the cluster's existing identity providers (e.g. an
`htpasswd` admin or RHDP's "SSO" Keycloak) next to the demo's `developers` provider. Argo CD then
owns that list, so add providers via `openshiftOAuth.extraIdentityProviders` in the root
Application. If `sso.<apps domain>` already belongs to another Keycloak (RHDP "SSO" option), the
demo Keycloak goes to namespace `rhdh-keycloak` and `rhdh-sso.<apps domain>`.

The script prints the URLs and the generated password, which is the same for all users (`dev1`,
`dev2`, `pe1`, `pe2`) and admins (GitLab `root`, Quay `quayadmin`, ACS/SonarQube `admin`). It's
safe to re-run: the password of an existing installation is kept.

The templates are already registered: the `self-service-addon` job pushes `templates/` to GitLab
`rhdh/postgres-self-service` (plus the System `parasol-insurance` from `platform/catalog/` to
`rhdh/platform-catalog`), and RHDH discovers them within 5 min. Every new commit re-runs the job,
so `publish-template.sh` isn't needed here.

**What's in `platform/`:** the charts are forked from
[`ocp-app-platform-demo-helm`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-helm) tag
`v1.4.5` and [`…-developer-hub-config`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-developer-hub-config)
(`3c0f874`), the versions the RHDP demo runs, and trimmed down to what the two golden paths need:

- **Removed:** Dev Spaces, OpenVSX, image puller, Jira stub, Lightspeed/MCP, orchestrator,
  Serverless, AMQ Streams, Service Mesh, web terminal, the Parasol Insurance app, infra-app-of-apps,
  and the RHDH plugins that went with them (Lightspeed, MCP, orchestrator, notifications, scorecard,
  Jira, bulk import).
- **Root values:** only repo URL, revision, apps domain, API URL and one password.
  Hostnames and per-service secrets (Keycloak clients, TPA/SonarQube databases, webhook token) are
  derived from them in `app-of-apps/templates/_helpers.tpl`.
- **Smaller changes:** GitLab imports no repos and creates no Dev Spaces OAuth app. Vault no longer
  seeds orchestrator, Kafka or LiteLLM secrets but does seed the Quarkus pipelines' webhook token
  (same path as on RHDP). The OAuth chart no longer expects RHDP's `htpasswd` secret
  (`extraIdentityProviders`). Images from the internal registry (`openshift/cli`,
  `openshift/postgresql`) are replaced with their `registry.redhat.io` equivalents, also in the
  Quarkus template, because the internal registry has no storage on many fresh clusters.
- **Newer operators than the RHDP demo** (found on OCP 4.22): Trusted Artifact Signer 1.5 needs
  the `v1` Securesign and no longer runs a `cli-server`, so the cosign keygen job and the Quarkus
  pipeline use `registry.redhat.io/rhtas/cosign-rhel9:1.3.2`; ACS 5.0 serves roxctl only as
  `roxctl-linux-amd64`. ACS 5.0 also refuses to deploy a SecuredCluster while OLM lets namespace
  admins create one ([RHSB-2026-022](https://access.redhat.com/security/vulnerabilities/RHSB-2026-022)).
  `bootstrap.sh` disables OLM role aggregation (`OLMConfig`) where the OpenShift release supports
  it; otherwise the ACS chart applies Red Hat's admission policy `rhacs-require-cluster-privileges`
  (KCS 7151037) and sets the operator's `IGNORE_UNSAFE_RBAC=true`. Quay's Clair is disabled.
- **Not there on a fresh cluster:** the Quarkus component's **Open in Dev Spaces** link leads
  nowhere and it has no Jira card. Both stay in the template, so it still works on RHDP.

## Demo flow

Use two browser windows: a **private window as `pe1`** (platform engineer) and a **normal window
as `dev1`** (developer).

0. **`pe1` publishes the golden paths** (private window): register the templates
   ([Option A](#option-a-on-the-rhdp-base-demo-5-min); already done on Option B). Show the template
   repo in GitLab: the platform team owns it and versions it in Git.
1. **`dev1` orders a database** ([golden path 1](#golden-path-1-order-postgresql-database)):
   self-service with guardrails instead of tickets.
2. **`dev1` creates a new service** ([golden path 2](#golden-path-2-create-quarkus-rest-application))
   and takes it from the first commit to production through the trusted supply chain.

Before the audience arrives: open one entity's Docs tab once (the first TechDocs build briefly
loads the RHDH backend).

## Golden path 1: Order PostgreSQL Database

A developer orders a PostgreSQL database through a form. The template creates a GitOps repo in
GitLab, and Argo CD provisions the database with the CloudNativePG operator.

```
Developer ──► RHDH form ──► GitLab repo <name>-db-gitops ──► Argo CD (rhdh-gitops)
                                                                │
                      Catalog: Resource <name>-db ◄── RHDH     ▼
                                                   CloudNativePG Cluster <name> (namespace <name>-db)
                                                   └─► Secret <name>-app (generated credentials)
```

### Demo script

1. **`dev1` orders** (normal window): **Create… → Order PostgreSQL Database → Choose.** Guardrails
   (sizes, versions) instead of tickets.

   ![dev1: template card on the Create page](images/dev1-template-card.png)

2. Enter `inventory`, owner `devteam1`, system `parasol-insurance`, small, PG 17, `parasol` → **Create**.

   ![dev1: order form, page 1 of 4](images/dev1-order-form.png)

3. Task page: 4 steps (~10 s) and the **Connection details** box. No password is shown or stored in Git.

   ![dev1: order run with links and connection details](images/dev1-order-run.png)

4. **GitOps repository:** `database/cluster.yaml` is the whole database.
5. **Argo CD application:** bootstrap → child app → Cluster turns Healthy (~2 min).
6. **Open in catalog:** relations, Argo CD, Kubernetes/Topology and Docs tabs.
7. Optional day 2: raise `storage.size` in GitLab → **Refresh** in Argo CD → PVC grows online.

### Rehearse and clean up

```bash
./scripts/test-order.sh inventory medium 18 devteam1   # order via API, no UI login
./scripts/verify-db.sh inventory-db inventory          # waits for ready, then runs psql via the Secret
./scripts/cleanup.sh inventory                         # everything for that DB
./scripts/cleanup.sh --template                        # the template repo and its catalog location (both templates)
```

### The form

| Page | Fields |
|---|---|
| Database | name (max. 20 chars → namespace `<name>-db`), description, owner (Group), system (optional) |
| Configuration | PostgreSQL 16/17/18, size, database name, database user |
| Repository | GitLab group `parasol` or `devteam1` |

| Size | CPU req/limit | Memory req/limit | Storage |
|---|---|---|---|
| small | 250m / 1 | 512Mi / 1Gi | 5Gi |
| medium | 500m / 2 | 1Gi / 2Gi | 10Gi |
| large | 1 / 4 | 2Gi / 4Gi | 20Gi |

### What the template does

| Step | Action | Result |
|---|---|---|
| Render | `fetch:template` | `argocd/`, `database/cluster.yaml`, `catalog-info.yaml`, `docs/` + `mkdocs.yml`, `README.md` |
| Repo | `publish:gitlab` | public `<group>/<name>-db-gitops` |
| Argo CD | `argocd:create-resources` | AppProject + app `<name>-db-bootstrap` in `rhdh-gitops` → child app `<name>-db` |
| Catalog | `catalog:register` | `Resource <name>-db`, type `database` |

The catalog entity has owner/system relations, plus **Argo CD**, **Kubernetes/Topology** (found via
the `backstage.io/kubernetes-id` label), **Docs** (connection guide) and **GitLab** tabs.

### The GitOps repo

```
<name>-db-bootstrap (path argocd/) ──► Application <name>-db (CreateNamespace, prune + self-heal)
   ──► Namespace <name>-db ──► Cluster <name> ──► Pod, PVC, Services, Secret <name>-app
```

Changes to `database/cluster.yaml` are picked up by Argo CD polling (~3 min; press **Refresh** in
the UI to skip the wait), manual drift is reverted by self-heal. Deleting the bootstrap app removes
everything, including the PV.

### What a `Cluster` becomes

[`cluster.yaml`](templates/postgres-database/skeleton/database/cluster.yaml) specifies `instances: 1`,
image `ghcr.io/cloudnative-pg/postgresql:<version>`, `bootstrap.initdb` (database + owner), storage
and resources. It runs under the default `restricted-v2` SCC.

| Object | Name | Note |
|---|---|---|
| Pod, PVC | `<name>-1` | PVC on the default StorageClass |
| Service | `<name>-rw` | **use this one** (primary) |
| Secret | `<name>-app` | `username`, `password`, `host`, `port`, `dbname`, `uri`, `jdbc-uri`, … (password generated) |

Connect from the laptop with `oc port-forward svc/<name>-rw 5432 -n <name>-db`. In an app, pull
`jdbc-uri` (contains user and password) from the Secret:

```yaml
env:
  - name: QUARKUS_DATASOURCE_JDBC_URL      # Spring: SPRING_DATASOURCE_URL
    valueFrom: { secretKeyRef: { name: <name>-app, key: jdbc-uri } }
```

## Golden path 2: Create Quarkus REST Application

A developer creates a **new** Quarkus REST service with its own repositories, the secured Parasol
pipeline and three environments. It reuses the push pipeline of **"Onboarding features on Parasol
Insurance application"** (template `parasol-insurance-secured-dev`) and the promote pipelines of
`parasol/parasol-insurance-secured-manifests`. The difference: it creates a new app and new repos
instead of a feature branch.

```
Developer ──► RHDH form ──► GitLab <group>/<name>          (Quarkus app, catalog-info, TechDocs, devfile)
                        └─► GitLab <group>/<name>-gitops   (argocd/, build/, app/)
                        └─► Argo CD <name>-bootstrap ──► <name>-build   → namespace <name>-dev (Tekton)
                                                     ├─► <name>-dev     → namespace <name>-dev
                                                     ├─► <name>-preprod → namespace <name>-preprod
                                                     └─► <name>-prod    → namespace <name>-prod
```

### The trusted supply chain

| Git event (source repo) | Pipeline in `<name>-dev` | Result |
|---|---|---|
| push to `main` (and once right after creation) | `<name>-push`: clone, Maven build + tests, SonarQube, buildah `:latest`, ACS scan + check, SBOM → TPA, rollout restart | **dev** runs the new build |
| push tag `v1.0.0` | `<name>-tag-promote`: build `:v1.0.0`, ACS, SBOM → TPA, then starts `<name>-validate`: wait until Chains has signed the tag build, Conforma, commit tag to `app/values/values-preprod.yaml` | Argo CD rolls out **preprod** |
| GitLab release for `v1.0.0` | `<name>-release-promote`: resolve `:v1.0.0` digest and wait for the signed tag build (a release created together with a new tag waits for its build), Conforma, commit tag to `app/values/values-prod.yaml` | Argo CD rolls out **prod** (2 replicas) |

| Product | Role in the pipeline |
|---|---|
| OpenShift Pipelines + Tekton Chains | Runs the pipelines; Chains signs the images and writes SLSA provenance attestations |
| Trusted Artifact Signer | Sigstore services (Fulcio, Rekor, TUF) and the cosign key Chains signs with |
| Advanced Cluster Security | `roxctl image scan` and `image check` against the cluster's security policies |
| Trusted Profile Analyzer | Stores the SBOM of every build for supply chain visibility |
| Conforma (Enterprise Contract) | Verifies signature, attestation and policy before a promotion |
| SonarQube | Code quality gate in the push pipeline |
| Quay | Image registry, shown in the RHDH **Image Registry** tab |

Signing proves an image's integrity and origin, not that it is free of vulnerabilities.

Preprod and prod run 0 replicas until their first promotion. Promotions are commits to the GitOps
repo. Its webhook to Argo CD makes them sync right away instead of after the ~3 min polling interval.
Images go to `quay.<apps-domain>/parasol/<name>`; push-to-create makes them public, so the
**Image Registry** tab shows them.

The catalog Component `<name>` has the same tabs as the onboarding template's component: Argo CD
(all four apps via `argocd/app-selector`), Kubernetes/Topology (dev, preprod and prod via the
`backstage.io/kubernetes-id` label), CI (Tekton runs incl. ACS/Conforma/SBOM results), Image
Registry (Quay), SonarQube, GitLab, Jira (`PARASOL`, stub), Docs, plus links to Dev Spaces, the
GitOps repo and the three app URLs (`https://<name>-<env>.<apps-domain>`).

### Demo script

1. `dev1`: **Create… → Create Quarkus REST Application**, name `claims-api`, owner `devteam1`,
   system `parasol-insurance`, group `parasol` → **Create** (~10 s).
2. **Open in catalog → CI**: the first push pipeline is already running (~5-8 min). Meanwhile:
   **Argo CD** tab (4 apps), source and GitOps repos in GitLab.
3. Dev is up: open **App (dev)** from the links (environment `dev`, version `latest`).
   **Image Registry** tab shows `latest`.
4. Promote to preprod: in GitLab **Code → Tags → New tag** `v1.0.0` (or `git tag` + push).
   CI shows `tag-promote`, then `validate`. The GitOps repo gets a commit "Promote v1.0.0 to
   preprod" and **App (preprod)** shows `v1.0.0` (~8 min in total).
5. Promote to prod: **Deploy → Releases → New release** for tag `v1.0.0`. `release-promote` (~2 min)
   → **App (prod)** shows `v1.0.0`.

### Rehearse and clean up

```bash
./scripts/test-app.sh claims-api                      # create via API, no UI login
./scripts/promote-app.sh claims-api v1.0.0            # tag     -> preprod
./scripts/promote-app.sh claims-api v1.0.0 --release  # release -> prod
./scripts/cleanup-app.sh claims-api                   # apps, namespaces, repos, catalog entry
```

## Repository layout

| Path | Content |
|---|---|
| `templates/` | Catalog Location plus the RHDH templates `postgres-database` (skeleton = the GitOps repo of each DB) and `quarkus-app` (`source/` = app repo, `gitops/` = GitOps repo with pipelines) |
| `scripts/` | `check-environment`, `publish-template`, `test-order`, `verify-db`, `cleanup`; for the Quarkus app `test-app`, `promote-app`, `cleanup-app`; shared `lib.sh` |
| `prerequisites/operator/` | Option A: CloudNativePG Subscription |
| `platform/bootstrap/` | Option B: GitOps operator, Argo CD settings, root Application, `bootstrap.sh` |
| `platform/charts/` | Option B: root chart `app-of-apps` and one chart per component, incl. `self-service-addon` (CloudNativePG + template publishing) |
| `platform/catalog/` | Option B: System `parasol-insurance` (on RHDP it comes from the demo's templates repo) |
| `images/` | Screenshots used in this README |

## Design decisions

- **Golden paths, owned by the platform team.** Both templates live in one Git repo the platform
  team versions; RHDH discovers them from GitLab. Developers get guardrails (sizes, versions,
  pipelines, environments) instead of tickets.
- **GitOps for everything.** The platform (Option B), every database and every app are Argo CD
  Applications synced from Git with self-heal. Promotions are Git commits.
- **CloudNativePG**: one simple `Cluster` resource, generates a Secret with `uri`/`jdbc-uri`, no
  license, built-in Argo CD health check. A certified partner operator, **not a Red Hat supported
  product**. Say so in customer demos.
- **Single-instance databases, own namespace `<name>-db`, no approval.** The demo is about the
  portal, not HA. A database is ready ~2 min after ordering.
- **One public GitLab repo per database**, synced by the `rhdh-gitops` Argo CD instance (bootstrap app →
  child app). Same pattern as the demo's `quarkus-rest-api` template; public because `rhdh-gitops`
  has no GitLab credentials.
- **Quarkus template: pipelines live in the dev namespace**, as in the onboarding template, so
  exactly three namespaces exist per app. Promotions are commits to the GitOps repo (no merge
  request): the tag or release is the approval. The promote pipelines don't rebuild for prod: the
  release promotes the image the tag build pushed and Chains signed.
- **Additive on RHDP (Option A).** The base demo is GitOps-managed with self-heal, so nothing it owns
  (RHDH config, ArgoCD CRs) is changed. The templates are registered from their own GitLab repo.
- **Same versions as RHDP (Option B).** `platform/` is forked from the base demo's charts, so both
  options behave the same and upstream fixes can be carried over.

## Good to know

- **No hard-coded cluster values.** The scripts detect the apps domain and GitLab host at run time.
- **Credentials:** no tokens are created or stored. The scripts read the demo's own GitLab root token
  (`gitlab/root-user-personal-token`) and RHDH API token (`rhdh/backend-secret`) at run time.
  Override them with `GITLAB_TOKEN` / `RHDH_TOKEN`.
- **Don't reuse a name you just deleted.** Deleting a database removes its data, but the namespace
  stays `Terminating` for 15+ min (OLM and the Pipelines operator keep copying objects into it).
- **Maintaining the templates:** cluster-specific values use the `{{ gitlab_host }}`,
  `{{ rhdh_gitops_namespace }}` and `{{ cluster_subdomain }}` placeholders **only in `template.yaml`**
  and are passed into the skeleton as `values.*`; `publish-template.sh` fails if any are left
  unreplaced. `publish:gitlab` in RHDH 1.9 rejects a `description` input. After changing the
  skeleton's Nunjucks logic, re-publish and run `test-order.sh` with different sizes/options.
- **Quarkus template, Conforma timing:** Tekton Chains attests every TaskRun right away, but the
  PipelineRun only after it finishes, and Conforma needs the PipelineRun attestation. The task
  `wait-for-signed-build` therefore waits for `chains.tekton.dev/signed=true` on the tag-promote run
  before validating. Waiting for "an attestation" alone lost the race when a release created its tag.
- **Quarkus template, shared secrets:** the pipelines use the same Vault entries as Parasol Insurance
  secured (GitLab root token, Quay robot, ACS, SonarQube admin, TPA client, cosign key, webhook
  secret). `cleanup-app.sh` leaves the Quay repo `parasol/<name>` and the SonarQube project behind;
  a re-created app with the same name just pushes new tags.
