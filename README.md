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

How it works (workflows, pipelines step by step, signing and verification, components and their
key configuration): [ARCHITECTURE.md](ARCHITECTURE.md).

```
                 ┌──────────────── Red Hat Developer Hub ────────────────┐
 Developer ────► │ Software templates · Catalog · TechDocs · Plugin tabs │
                 └───────────┬───────────────────────────────────────────┘
                             ▼
             GitLab (source + GitOps repos) ──► Argo CD ──► OpenShift namespaces
                             │
                             ▼
      push      build & test ─► SonarQube ─► ACS scan + checks ─► SBOM → Quay + TPA
                ─► GitOps commit of the image digest ─► dev
      tag       build ─► ACS ─► SBOM ─► Chains + Trusted Artifact Signer (signature, provenance)
                ─► Conforma policy check ─► GitOps commit of the image digest ─► preprod
      release   signed tag image ─► Conforma policy check ─► GitOps commit of the digest ─► prod
```

## Platform components

| Area | Components |
|---|---|
| Developer portal | Red Hat Developer Hub, Keycloak (login for RHDH, OpenShift, TPA and gitsign; GitLab has local users with the same password) |
| Trusted software supply chain | OpenShift Pipelines with Tekton Chains, Advanced Cluster Security (scan + policy check), Trusted Artifact Signer (Sigstore: Fulcio, Rekor, TUF), Trusted Profile Analyzer (SBOMs), Conforma (Enterprise Contract), SonarQube |
| Source and artifacts | GitLab, Quay |
| Delivery | OpenShift GitOps (Argo CD; instance `rhdh-gitops` for the template apps) |
| Secrets | Vault + External Secrets Operator for Red Hat OpenShift |
| Data services | CloudNativePG operator (certified partner operator, **not a Red Hat supported product**) |

## Set up (~30-45 min)

`platform/` installs the whole platform on a plain OpenShift cluster: one bash script installs
OpenShift GitOps and creates **one** root Argo CD Application, and Argo CD installs the rest from
Git.

```
bootstrap.sh ──► GitOps operator + Argo CD settings ──► Application app-of-apps (platform/charts/app-of-apps)
   wave 0  Vault, External Secrets, OpenShift Pipelines, ACS
   wave 1  GitLab, Keycloak, Quay, Argo CD instance rhdh-gitops
   wave 2  SonarQube, Trusted Artifact Signer, TPA prerequisites, Developer Hub operator
   wave 3  Developer Hub, OpenShift OAuth (Keycloak login), TPA
   wave 4  template-publisher: CloudNativePG operator + job that publishes templates/ to GitLab
```

> [!NOTE]
> **Cluster for Red Hat associates:** order [OpenShift Container Platform Cluster](https://catalog.demo.redhat.com/catalog/babylon-catalog-prod/order/published.ocp4-cluster.prod)
> from the Red Hat Demo Platform catalog (Red Hat internal). It comes with ODF, a trusted `*.apps`
> certificate and an SSO Keycloak, so all prerequisites below are met:
>
> | Field | Value |
> |---|---|
> | Cloud Provider | `cnv` |
> | OpenShift Version | `4.22` |
> | Cluster size | `multinode` |
> | Worker count | `3` |
> | Worker CPU | `16` |
> | Worker memory | `64Gi` |
>
> **Everyone else:** set up an OpenShift 4.22 cluster (the tested version) with ODF (including the Multicloud Object
> Gateway) and the same size (3 workers with 16 CPU / 64 GiB), and meet the prerequisites below.

Why this size (measured with everything installed except Developer Hub):

| | CPU | Memory |
|---|---|---|
| Platform, requested (what the scheduler reserves) | 16.4 | 48.6 GiB |
| Platform, actually used (idle) | 4.2 | 25.5 GiB |
| OpenShift + RHDP add-ons (ODF client, SSO Keycloak, cert-manager), requested | 13.0 | 42.5 GiB |

The biggest requesters are ACS (10.5 CPU / 20 GiB: Central DB alone 4 CPU / 8 GiB) and TPA
(16.5 GiB: server and importer 8 GiB each). Single pods must fit on one node, so workers with
8 or 16 GiB don't work, and 2 × 32 GiB is too tight once Developer Hub, the OpenShift pods on the
workers and demo workloads (Maven builds, Quarkus app in 3 environments, Postgres clusters) come
on top. Quay's Clair (not in the measurement above) adds 4.5 CPU / 6 GiB requested; its initial
vulnerability database load peaked at ~5 CPU / 11 GiB. With ~215 pods, a single node would also be close to the 250 pods per
node limit.

**Prerequisites** (the RHDP cluster above provides them, so they aren't part of `platform/`):

| | |
|---|---|
| OpenShift 4.20+, cluster-admin | see the cluster size above |
| ODF | default StorageClass, and the Multicloud Object Gateway (`openshift-storage.noobaa.io`, S3 route `s3-openshift-storage`) for Quay and TPA |
| Trusted certificate for `*.apps` | Argo CD clones from GitLab, Chains talks to Quay, the pipeline tasks (cosign, Conforma, gitsign) to Quay, Fulcio, Rekor and TUF, OIDC logins go to Keycloak, all with TLS verification. RHDP uses cert-manager with Let's Encrypt. `bootstrap.sh` stops if the certificate isn't trusted |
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

At the start the script asks for one password for all users (`dev1`, `dev2`, `pe1`, `pe2`) and
admins (GitLab `root`, Quay `quayadmin`, ACS/SonarQube `admin`), e.g. the cluster admin's
password: at least 8 characters from `A-Z a-z 0-9 . _ ~ @ % + -`, starting with a letter. Leave it
empty to get a generated one; without a terminal (or with `ADMIN_PASSWORD=<password>`) it doesn't
ask. At the end it prints the URLs and the password. It's safe to re-run: the password of an
existing installation is kept.

Forgot the password? It's stored in Vault:

```bash
oc exec -n vault vault-0 -- vault kv get -field=value kv/secrets/common/password
```

The templates are already registered: the `template-publisher` job pushes `templates/` to GitLab
`rhdh/golden-path-templates` (plus the System `parasol-insurance` from `platform/catalog/` to
`rhdh/platform-catalog`), and RHDH discovers them within 5 min. Every new commit re-runs the job,
so template changes reach RHDH with the next `git push`.

**What's in `platform/`:** the charts are forked from
[`ocp-app-platform-demo-helm`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-helm) tag
`v1.4.5` and [`…-developer-hub-config`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-developer-hub-config)
(`3c0f874`), so upstream fixes can be carried over, and trimmed down to what the two golden paths
need (no Dev Spaces, Jira, Lightspeed/MCP, orchestrator, Serverless, AMQ Streams, Service Mesh or
Parasol Insurance app):

- **Root values:** only repo URL, revision, apps domain, API URL and one password.
  Hostnames and per-service secrets (Keycloak clients, TPA/SonarQube databases, webhook token) are
  derived from them in `app-of-apps/templates/_helpers.tpl`.
- **No internal registry images:** `openshift/cli` and `openshift/postgresql` are replaced with
  their `registry.redhat.io` equivalents, because the internal registry has no storage on many
  fresh clusters.
- **Red Hat products and images wherever there is one:** all operators come from `redhat-operators`
  (External Secrets: the Red Hat operator instead of the upstream Helm chart), jobs and pipeline
  steps use `ose-cli`, `ose-tools` (git, curl, jq, python3), the OpenShift GitOps image (helm) or
  UBI, GitLab's Redis is `rhel9/redis-7`, and Developer Hub uses its bundled Tekton and Argo CD
  plugins. Exceptions, because Red Hat has no such product: GitLab and its Postgres
  (`quay.io/redhat-gpte`), SonarQube, CloudNativePG with its Postgres images (`ghcr.io`), the
  community Sonar/GitLab/Argo CD frontend plugins for Developer Hub (`ghcr.io/redhat-developer`,
  as in Developer Hub's own defaults), and the Ansible setup jobs (`quay.io/agnosticd/ee-multicloud`).
- **External Secrets** runs behind the operator's deny-all NetworkPolicies; `ExternalSecretsConfig`
  opens egress to Vault (port 8200). ExternalSecrets use API `external-secrets.io/v1`.
- **Newer operators than upstream** (OCP 4.22): Trusted Artifact Signer 1.5 needs
  the `v1` Securesign and no longer runs a `cli-server`, so the Quarkus
  pipeline uses `registry.redhat.io/rhtas/cosign-rhel9:1.3.2` (Conforma: `rhtas/ec-rhel9:0.9`, SBOMs:
  `rh-syft-tech-preview/syft-rhel9:1.29.0`, a **Technology Preview** image); ACS 5.0 no longer serves
  `roxctl-linux`, only `roxctl-linux-<arch>`; the ACS tasks pick it with `uname -m`. ACS 5.0 also refuses to deploy a SecuredCluster while OLM lets namespace
  admins create one ([RHSB-2026-022](https://access.redhat.com/security/vulnerabilities/RHSB-2026-022)).
  `bootstrap.sh` disables OLM role aggregation (`OLMConfig`) where the OpenShift release supports
  it (so `edit` no longer covers operator CRDs: the Quay setup jobs get their own Roles for
  `QuayRegistry` and NooBaa); otherwise the ACS chart applies Red Hat's admission policy `rhacs-require-cluster-privileges`
  (KCS 7151037) and sets the operator's `IGNORE_UNSAFE_RBAC=true`.
  OpenShift GitOps 1.23 ships Helm 4, which rejects the TPA chart's external schema `$ref`, so
  the TPA Application sets `helm.skipSchemaValidation`.
  Tekton Chains in OpenShift Pipelines 1.25 only reads registry credentials from a ServiceAccount's
  `secrets`, not its `imagePullSecrets`, so the Quarkus template links `quay-push-secret` in both
  (otherwise attestation uploads to Quay fail with `UNAUTHORIZED` and Conforma times out).

## Demo flow

Use two browser windows: a **private window as `pe1`** (platform engineer) and a **normal window
as `dev1`** (developer).

0. **`pe1` shows the golden paths** (private window): the template repo
   `rhdh/golden-path-templates` in GitLab, owned and versioned by the platform team. To show how a
   template gets into the portal: **Create → Import an existing Git repository**, paste
   `https://gitlab-gitlab.<apps-domain>/rhdh/golden-path-templates/-/blob/main/catalog-info.yaml`
   → **Analyze**. The templates are already registered, so the wizard offers **Refresh**.

   ![pe1: Import an existing Git repository](images/pe1-import-template.png)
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
pipeline and three environments. The pipelines are derived from the upstream Parasol Insurance
secured pipelines ([`…-rhdh-templates`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-rhdh-templates)):
the push pipeline of "Onboarding features on Parasol Insurance application" and the promote
pipelines of `parasol-insurance-secured-manifests`. The difference: this template creates a new app
and new repos instead of a feature branch.

```
Developer ──► RHDH form ──► GitLab <group>/<name>          (Quarkus app, catalog-info, TechDocs)
                        └─► GitLab <group>/<name>-gitops   (argocd/, build/, app/)
                        └─► Argo CD <name>-bootstrap ──► <name>-build   → namespace <name>-dev (Tekton)
                                                     ├─► <name>-dev     → namespace <name>-dev
                                                     ├─► <name>-preprod → namespace <name>-preprod
                                                     └─► <name>-prod    → namespace <name>-prod
```

### The trusted supply chain

| Git event (source repo) | Pipeline in `<name>-dev` | Result |
|---|---|---|
| push to `main` (and once right after creation) | `<name>-push`: clone, (optional: verify the commit signature,) Maven build + tests, SonarQube, buildah `:latest`, ACS image scan + image check + deployment check, SBOM → Quay + TPA, commit the digest to `app/values/values-dev.yaml` | Argo CD rolls out **dev** |
| push tag `v1.0.0` | `<name>-tag-promote`: build `:v1.0.0`, ACS, SBOM → Quay + TPA, then starts `<name>-validate`: wait until Chains has signed the tag build, Conforma, commit tag and digest to `app/values/values-preprod.yaml` | Argo CD rolls out **preprod** |
| GitLab release for `v1.0.0` | `<name>-release-promote`: resolve `:v1.0.0` digest and wait for the signed tag build (a release created together with a new tag waits for its build), Conforma, commit tag and digest to `app/values/values-prod.yaml` | Argo CD rolls out **prod** (2 replicas) |

| Product | Role in the pipeline |
|---|---|
| OpenShift Pipelines + Tekton Chains | Runs the pipelines; Chains signs the images and writes SLSA provenance attestations, keyless: a Fulcio certificate for its ServiceAccount (`https://kubernetes.io/namespaces/openshift-pipelines/serviceaccounts/tekton-chains-controller`, issuer `https://kubernetes.default.svc`), logged in Rekor. No signing key to generate, store or rotate |
| Trusted Artifact Signer | Sigstore services (Fulcio, Rekor, TUF) for keyless signing: Chains and the SBOM attestation get short-lived Fulcio certificates for their ServiceAccount tokens; with the template option "Verify commit signatures" also keyless gitsign commit signatures (Fulcio certificate for the Keycloak login) |
| Advanced Cluster Security | `roxctl image scan` and `image check` against the cluster's security policies; `deployment check` of the Deployment Argo CD will roll out (rendered from the GitOps repo) against the deploy-time policies |
| Trusted Profile Analyzer | Stores the SBOM of every build for supply chain visibility. The SBOM (syft, CycloneDX) is also stored with the image in Quay as a signed attestation: keyless, Fulcio certificate for the pipeline ServiceAccount (`https://kubernetes.io/namespaces/<name>-dev/serviceaccounts/pipeline`, issuer `https://kubernetes.default.svc`), logged in Rekor |
| Conforma (Enterprise Contract) | Verifies signature, attestation and policy before a promotion; it trusts only the Chains identity (`--certificate-identity`/`--certificate-oidc-issuer` instead of a public key) |
| SonarQube | Code quality gate in the push pipeline |
| Quay | Image registry, shown in the RHDH **Image Registry** tab |

Signing proves an image's integrity and origin, not that it is free of vulnerabilities.

All environments run the image **by digest** (`image@sha256:…`), even if a tag is moved later:
dev runs exactly the image that was scanned, preprod and prod the image that was scanned, signed
and validated by Conforma. The tag is only the version the app
shows. Every environment runs 0 replicas until its first deployment (dev: the first push
pipeline). Deployments and promotions are commits to the GitOps repo. Its webhook to Argo CD makes them sync right away instead of after the ~3 min polling interval.
Images go to `quay.<apps-domain>/parasol/<name>`; push-to-create makes them public, so the
**Image Registry** tab shows them.

The catalog Component `<name>` has these tabs: Argo CD
(all four apps via `argocd/app-selector`), Kubernetes/Topology (dev, preprod and prod via the
`backstage.io/kubernetes-id` label), CI (Tekton runs incl. ACS/Conforma/SBOM results), Image
Registry (Quay), SonarQube, GitLab, Docs, API (the API entity `<name>-api`, whose OpenAPI definition RHDH reads from
the dev app's `/q/openapi`, so it matches the deployed code; until the first dev deployment the entity
shows a processing error), plus links to the source repo (listed first: tags and releases go there), the GitOps repo and the three app URLs (`https://<name>-<env>.<apps-domain>`).

### Demo script

1. `dev1`: **Create… → Create Quarkus REST Application**, name `claims-api`, owner `devteam1`,
   system `parasol-insurance`, group `parasol` → **Create** (~10 s).
2. **Open in catalog → CI**: the first push pipeline is already running (~5-8 min). Meanwhile:
   **Argo CD** tab (4 apps), source and GitOps repos in GitLab.
3. Dev is up: the push pipeline ends with a GitOps commit "Deploy latest to dev" that pins the new
   image digest. Open **App (dev)** from the links (environment `dev`, version `latest`).
   **Image Registry** tab shows `latest` with its signature and attestations (`sha256-….sig` / `.att`; the `.att` holds the Chains provenance and the signed SBOM).
4. Promote to preprod: in the **source** repo `<group>/<name>` (not `<name>-gitops`: only the
   source repo has the webhook), GitLab **Code → Tags → New tag** `v1.0.0` (or `git tag` + push).
   CI shows `tag-promote`, then `validate`. The GitOps repo gets a commit "Deploy v1.0.0 to
   preprod" and **App (preprod)** shows `v1.0.0` (~8 min in total).
5. Promote to prod: in the same source repo, **Deploy → Releases → New release** for tag `v1.0.0`. `release-promote` (~2 min)
   → **App (prod)** shows `v1.0.0`.

### Optional: commit signing (gitsign)

The template checkbox **Verify commit signatures** (default off) adds `verify-commit` right after
the clone in the push and tag pipelines. It runs `gitsign verify` against our TUF root: the commit
must be signed with a Fulcio certificate for **the commit author's email**, issued for a login at
the demo Keycloak (realm `backstage`, client `trusted-artifact-signer`), and be logged in Rekor.
Unsigned commits and commits signed by someone other than their author fail the pipeline. It
checks the commit that gets built (`HEAD` of the push, the tagged commit), not every commit of a
push. The scaffolder's initial commit is unsigned, so there is no automatic first build: dev stays
at 0 replicas until the first signed push.

Laptop setup for `dev1` (also in the Docs tab of every app created with the option):

```bash
# gitsign: OpenShift console -> ? -> Command line tools -> Red Hat Trusted Artifact Signer
gitsign initialize --mirror=https://tuf-trusted-artifact-signer.<apps-domain> \
  --root=https://tuf-trusted-artifact-signer.<apps-domain>/root.json   # trust root + Fulcio/Rekor/Keycloak URLs
git config user.email dev1@rhdemo.com     # in the clone; must match the Keycloak email
git config commit.gpgsign true
git config gpg.format x509
git config gpg.x509.program gitsign
git config gitsign.clientID trusted-artifact-signer
```

Demo: create `claims-api` with the checkbox on; push an unsigned commit (`git -c commit.gpgsign=false
commit …`) → `verify-commit` fails with "commit has no gpgsig". Push a signed one (browser opens the
Keycloak login, log in as `dev1`) → `verify-commit` shows "Good signature from dev1@rhdemo.com" and
the Rekor log index, the build continues and deploys dev.

### Rehearse and clean up

```bash
./scripts/test-app.sh claims-api                      # create via API, no UI login
./scripts/promote-app.sh claims-api v1.0.0            # tag     -> preprod
./scripts/promote-app.sh claims-api v1.0.0 --release  # release -> prod
./scripts/cleanup-app.sh claims-api                   # apps, namespaces, repos, catalog entry
VERIFY_COMMITS=true ./scripts/test-app.sh claims-api  # with "Verify commit signatures" (no first build)
```

## Repository layout

| Path | Content |
|---|---|
| `templates/` | Catalog Location plus the RHDH templates `postgres-database` (skeleton = the GitOps repo of each DB) and `quarkus-app` (`source/` = app repo, `gitops/` = GitOps repo with pipelines) |
| `scripts/` | `test-order`, `verify-db`, `cleanup`; for the Quarkus app `test-app`, `promote-app`, `cleanup-app`; `publish-template` for trying template changes; shared `lib.sh` |
| `platform/bootstrap/` | GitOps operator, Argo CD settings, root Application, `bootstrap.sh` |
| `platform/charts/` | Root chart `app-of-apps` and one chart per component, incl. `template-publisher` (CloudNativePG + template publishing) |
| `platform/catalog/` | System `parasol-insurance` used in the demo scripts |
| `images/` | Screenshots used in this README |

## Design decisions

- **Golden paths, owned by the platform team.** Both templates live in one Git repo the platform
  team versions; RHDH discovers them from GitLab. Developers get guardrails (sizes, versions,
  pipelines, environments) instead of tickets.
- **GitOps for everything.** The platform, every database and every app are Argo CD
  Applications synced from Git with self-heal. Promotions are Git commits.
- **CloudNativePG**: one simple `Cluster` resource, generates a Secret with `uri`/`jdbc-uri`, no
  license, built-in Argo CD health check. A certified partner operator, **not a Red Hat supported
  product**. Say so in customer demos.
- **Single-instance databases, own namespace `<name>-db`, no approval.** The demo is about the
  portal, not HA. A database is ready ~2 min after ordering.
- **One public GitLab repo per database**, synced by the `rhdh-gitops` Argo CD instance (bootstrap app →
  child app). Public because `rhdh-gitops` has no GitLab credentials.
- **Quarkus template: pipelines live in the dev namespace**, so
  exactly three namespaces exist per app. Promotions are commits to the GitOps repo (no merge
  request): the tag or release is the approval. The promote pipelines don't rebuild for prod: the
  release promotes the image the tag build pushed and Chains signed.
- **No Pipelines as Code.** The pipelines live in the app's GitOps repo, owned by the platform
  team, and a GitLab webhook starts them. Pipeline definitions in the source repo would hand them
  to the app team.

## Good to know

- **No hard-coded cluster values.** The scripts detect the apps domain and GitLab host at run time.
- **Credentials:** the scripts create or store no tokens. They read the platform's GitLab root token
  (`gitlab/root-user-personal-token`) and RHDH API token (`rhdh/backend-secret`) at run time.
  Override them with `GITLAB_TOKEN` / `RHDH_TOKEN`.
- **Don't reuse a name you just deleted.** Deleting a database removes its data, but the namespace
  stays `Terminating` for 15+ min (OLM and the Pipelines operator keep copying objects into it).
- **Maintaining the templates:** cluster-specific values use the `{{ gitlab_host }}`,
  `{{ rhdh_gitops_namespace }}`, `{{ cluster_subdomain }}`, `{{ keycloak_host }}` and `{{ rhdh_host }}` placeholders **only in `template.yaml`**
  and are passed into the skeleton as `values.*`. The publishing job replaces them when it pushes
  to GitLab. `publish-template.sh` does the same from your working copy, without a commit, and fails
  if any are left unreplaced; the next job run overwrites it again. `publish:gitlab` in RHDH 1.9
  rejects a `description` input. After changing the skeleton's Nunjucks logic, re-publish and run
  `test-order.sh` with different sizes/options.
- **Quarkus template, Conforma timing:** Tekton Chains attests every TaskRun right away, but the
  PipelineRun only after it finishes, and Conforma needs the PipelineRun attestation. The task
  `wait-for-signed-build` therefore waits for `chains.tekton.dev/signed=true` on the tag-promote run
  before validating.
- **Quarkus template, shared secrets:** the pipelines use the Vault entries seeded by the platform
  (GitLab root token, Quay robot, ACS, SonarQube admin, TPA client, webhook
  secret). There is no signing key: Chains and the SBOM attestation sign keyless. `cleanup-app.sh` leaves the Quay repo `parasol/<name>` and the SonarQube project behind;
  a re-created app with the same name just pushes new tags.
- **Upgrading a cluster that ran the old keyed signing setup:** keyless Chains does not remove the
  old key. Delete the Secret `signing-secrets` in `openshift-pipelines` and the TektonInstallerSet
  `chain-secret-*` that owns it: the Pipelines operator recreates both, the Secret empty. Then
  delete `kv/secrets/rhtas/cosign-private-key` and `cosign-public-key` in Vault. A fresh install
  has nothing to delete.
