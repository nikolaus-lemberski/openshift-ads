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
./scripts/publish-template.sh               # template -> GitLab rhdh/postgres-self-service
```
Register the template in RHDH: either in the UI as **`pe1`** (platform engineer) in a **private
browser window** (*Create → Import an existing Git repository*, paste the URL the script prints), or
by adding `--register` to the script. Then order a database as **`dev1`** (developer) in a normal
window: **Create… → Order PostgreSQL Database**. Details and demo script: [docs/03](docs/03-rhdh-template.md).

```bash
./scripts/test-order.sh demo                # optional: rehearse an order via API (no UI login)
./scripts/cleanup.sh demo                   # remove an ordered database again
```

## Repository layout

| Path | Content |
|---|---|
| [`docs/`](docs/) | 01 the operator, 02 how the GitOps part works, 03 RHDH template + demo script |
| `prerequisites/operator/` | CloudNativePG Subscription |
| `templates/` | RHDH template `postgres-database`: form, skeleton (= the GitOps repo of each DB) and catalog Location (docs/02, 03) |
| `scripts/` | `check-environment`, `publish-template`, `test-order`, `verify-db`, `cleanup`, shared `lib.sh` |

## Design decisions

- **CloudNativePG**: one simple `Cluster` resource, generates a Secret with `uri`/`jdbc-uri`, no
  license, built-in Argo CD health check. A certified partner operator, **not a Red Hat supported
  product**. Say so in customer demos.
- **Single instance, own namespace `<name>-db`, no approval.** The demo is about the portal, not HA.
  A database is ready ~2 min after ordering.
- **One public GitLab repo per database**, synced by the `rhdh-gitops` Argo CD instance (bootstrap app →
  child app). This is the same pattern as the demo's `quarkus-rest-api` template.
- **Additive only.** The base demo is GitOps-managed with self-heal, so nothing it owns (RHDH config,
  ArgoCD CRs) is changed. The template is registered from its own GitLab repo.

## Good to know

- **Demo scope:** each database is a single instance in its own namespace `<name>-db`,
  provisioned immediately with no approval. Nothing needs to outlive a demo session.
- **No hard-coded cluster values.** The scripts detect the apps domain and GitLab host at run time.
- **Credentials:** no tokens are created or stored. The scripts read the demo's own GitLab root token
  (`gitlab/root-user-personal-token`) and RHDH API token (`rhdh/backend-secret`) at run time.
  Override them with `GITLAB_TOKEN` / `RHDH_TOKEN`.
