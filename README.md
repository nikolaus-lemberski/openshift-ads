# Self-Service PostgreSQL for Red Hat Developer Hub

A demo add-on for the **OpenShift Advanced App Platform Demo**. A developer orders a
PostgreSQL database through a form in Red Hat Developer Hub (RHDH). The software template
creates a GitOps repo in the demo's internal GitLab, and Argo CD provisions the database with
the CloudNativePG operator. No ticket, no manual step, no credentials in Git.

```
Developer ──► RHDH form ──► GitLab repo <name>-db-gitops ──► Argo CD (rhdh-gitops)
                                                                │
                      Catalog: Resource <name>-db ◄── RHDH     ▼
                                                   CloudNativePG Cluster <name> (namespace <name>-db)
                                                   └─► Secret <name>-app (generated credentials)
```

## Base demo (prerequisite)

| | |
|---|---|
| **RHDP catalog item** (Red Hat internal) | OpenShift Advanced App Platform Demo |
| **Order link** | https://catalog.demo.redhat.com/catalog/babylon-catalog-prod/order/published.ocp4-adv-app-platform-demo.prod |
| **Upstream sources** | [`ocp-app-platform-demo-helm`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-helm), [`…-developer-hub-config`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-developer-hub-config), [`…-rhdh-templates`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-rhdh-templates) |

The base demo already brings OpenShift, RHDH, OpenShift GitOps, internal GitLab, Keycloak and
the Trusted Application Pipeline. This add-on only **adds** objects. It doesn't change anything
the demo manages.

## Set up on a fresh demo cluster (~5 min)

```bash
oc login ...                                # as cluster-admin
./scripts/check-environment.sh              # base demo in place?
oc apply -k prerequisites/operator          # install CloudNativePG (~1-2 min)
oc get csv -n openshift-operators | grep cloudnative-pg     # wait for "Succeeded"
./scripts/publish-template.sh               # template -> GitLab rhdh/postgres-self-service
```

The operator is a Subscription to `cloudnative-pg` (`certified-operators`, channel `stable-v1`) in
`openshift-operators`, using the demo's existing `global-operators` OperatorGroup.

Then register the template in the catalog in one of these ways:

- **In the UI, as platform engineer (good for the demo).** Open RHDH in a **private browser
  window** and log in as `pe1`. Go to **Create → Import an existing Git repository**, paste the
  location URL printed by the script
  (`https://gitlab-gitlab.<apps-domain>/rhdh/postgres-self-service/-/blob/main/catalog-info.yaml`)
  → **Analyze → Import**. If auto-discovery was faster, the wizard offers **Refresh** instead.
  The private window keeps the `pe1` session separate from `dev1`, who orders in the normal window.

  ![pe1: Import an existing Git repository](images/pe1-import-template.png)
- **By script:** `./scripts/publish-template.sh --register`
- **Do nothing:** the GitLab catalog provider finds the repo within 5 min.

Re-run `publish-template.sh` after changing the template.

## Demo script

Use two browser windows: a **private window as `pe1`** (platform engineer) and a **normal window
as `dev1`** (developer).

0. **`pe1` publishes the golden path** (private window): register the template as above. Show the
   template repo in GitLab: the platform team owns it and versions it in Git.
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

Before the audience arrives: open one entity's Docs tab once (the first TechDocs build briefly
loads the RHDH backend).

### Rehearse and clean up

```bash
./scripts/test-order.sh inventory medium 18 devteam1   # order via API, no UI login
./scripts/verify-db.sh inventory-db inventory          # waits for ready, then runs psql via the Secret
./scripts/cleanup.sh inventory                         # everything for that DB
./scripts/cleanup.sh --template                        # the template itself
```

## How it works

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

## Repository layout

| Path | Content |
|---|---|
| `prerequisites/operator/` | CloudNativePG Subscription |
| `templates/` | RHDH template `postgres-database`: form, skeleton (= the GitOps repo of each DB) and catalog Location |
| `scripts/` | `check-environment`, `publish-template`, `test-order`, `verify-db`, `cleanup`, shared `lib.sh` |
| `images/` | Screenshots used in this README |

## Design decisions

- **CloudNativePG**: one simple `Cluster` resource, generates a Secret with `uri`/`jdbc-uri`, no
  license, built-in Argo CD health check. A certified partner operator, **not a Red Hat supported
  product**. Say so in customer demos.
- **Single instance, own namespace `<name>-db`, no approval.** The demo is about the portal, not HA.
  A database is ready ~2 min after ordering.
- **One public GitLab repo per database**, synced by the `rhdh-gitops` Argo CD instance (bootstrap app →
  child app). Same pattern as the demo's `quarkus-rest-api` template; public because `rhdh-gitops`
  has no GitLab credentials.
- **Additive only.** The base demo is GitOps-managed with self-heal, so nothing it owns (RHDH config,
  ArgoCD CRs) is changed. The template is registered from its own GitLab repo.

## Good to know

- **No hard-coded cluster values.** The scripts detect the apps domain and GitLab host at run time.
- **Credentials:** no tokens are created or stored. The scripts read the demo's own GitLab root token
  (`gitlab/root-user-personal-token`) and RHDH API token (`rhdh/backend-secret`) at run time.
  Override them with `GITLAB_TOKEN` / `RHDH_TOKEN`.
- **Don't reuse a name you just deleted.** Deleting a database removes its data, but the namespace
  stays `Terminating` for 15+ min (OLM and the Pipelines operator keep copying objects into it).
- **Maintaining the template:** cluster-specific values use the `{{ gitlab_host }}`,
  `{{ rhdh_gitops_namespace }}` and `{{ cluster_subdomain }}` placeholders **only in `template.yaml`**
  and are passed into the skeleton as `values.*`; `publish-template.sh` fails if any are left
  unreplaced. `publish:gitlab` in RHDH 1.9 rejects a `description` input. After changing the
  skeleton's Nunjucks logic, re-publish and run `test-order.sh` with different sizes/options.
