# Phase 3: Developer Hub template "Order PostgreSQL Database"

Tested 2026-12-10 (RHDH 1.9, CloudNativePG 1.30.2).

## Set up on a fresh demo cluster

```bash
./scripts/check-environment.sh
oc apply -k prerequisites/operator          # once per cluster, ~1-2 min
./scripts/publish-template.sh --register    # push template to GitLab rhdh/postgres-self-service + register it
```
Without `--register`, RHDH's GitLab provider discovers the repo by itself on its next scan
(every 5 min). Re-running `publish-template.sh` after changing `templates/` pushes a new commit.
RHDH re-reads the template within a few minutes (`test-order.sh` forces a refresh).

## What the template does

| Step | Action | Result |
|---|---|---|
| Render database manifests | `fetch:template` | `argocd/<name>-db.yaml`, `database/cluster.yaml`, `catalog-info.yaml`, `docs/`, `mkdocs.yml`, `README.md` |
| Create GitOps repository | `publish:gitlab` | public repo `<group>/<name>-db-gitops` (group `parasol` or `devteam1`) |
| Create Argo CD application | `argocd:create-resources` | AppProject + Application `<name>-db-bootstrap` in `rhdh-gitops` → path `argocd/` → child app `<name>-db` → namespace `<name>-db` |
| Register in catalog | `catalog:register` | `Resource <name>-db` (type `database`, owner, optional system) |

Form: name, description, owner (Group), system (optional) | PostgreSQL 16/17/18, size
small/medium/large, database name, database user | GitLab group.
The namespace is always `<name>-db`, and the database is always a single instance.

The entity in the catalog has:
- **Argo CD** tab (`argocd/app-name: <name>-db`, instance `main`)
- **Kubernetes / Topology** (`backstage.io/kubernetes-id: <name>`. The label is put on pods/services by
  CNPG `inheritedMetadata`. Verified: pod `<name>-1` and the services are found.)
- **Docs** tab (connection guide, Quarkus snippet, how to change and delete)
- **GitLab** tab (`gitlab.com/project-slug`), links to Argo CD and the OpenShift console
- relations `ownedBy` group and `partOf` system (e.g. Parasol Insurance)

## Results of the rehearsal (API-driven, `scripts/test-order.sh orders`)

| | |
|---|---|
| Scaffolder run | 4/4 steps OK in ~10 s |
| Order → DB ready | **~2 min**, psql via Secret `orders-app` OK |
| Argo CD | `orders-db-bootstrap` and `orders-db` Synced/Healthy |
| Catalog | `resource:default/orders-db`, owner `devteam1`, system `parasol-insurance` |
| TechDocs | build OK |
| Kubernetes plugin | finds pod `orders-1` and services `orders-r/ro/rw` |

Issues found and fixed:
- `publish:gitlab` in RHDH 1.9 does **not** accept a `description` input (validation error). Removed.
- `argocd:create-resources` creates an AppProject `<name>-db-bootstrap` in addition to the app (as
  expected). `cleanup.sh` removes it.

## Demo script (UI, as `dev1`)

1. Open RHDH → **Create…** → *Order PostgreSQL Database*. Mention: owned by the platform team,
   versioned in Git, guardrails (sizes, versions) instead of tickets.
2. Fill in: name `inventory`, owner `devteam1`, system `parasol-insurance`, size small,
   PostgreSQL 17, group `parasol`. Review → **Create**.
3. The task page shows the 4 steps. Point out the **Connection details** box (host, database,
   user, Secret name). No password is shown, and none is in Git.
4. Click **GitOps repository**: plain YAML, `database/cluster.yaml` is the whole database.
5. Click **Argo CD application**: bootstrap → child app → Cluster turning Healthy (~2 min).
6. **Open in catalog**: owner/system relations, Argo CD tab, Kubernetes/Topology tabs, Docs tab
   with the connection guide.
7. Optional day-2: edit `storage.size` in GitLab → **Refresh** in Argo CD → PVC grows online.

Tips:
- Argo CD polls Git every ~3 min. Use **Refresh** in the Argo CD UI during the demo.
- The first TechDocs build of an entity takes a few seconds and briefly loads the RHDH backend
  (1 CPU limit). Open the Docs tab once before the audience is watching.
- Reusing a database name right after deleting it: wait until namespace `<name>-db` is gone
  (it can stay `Terminating` for a while on this cluster, see docs/01).

## Rehearse and clean up

```bash
./scripts/test-order.sh inventory medium 18 devteam1   # order via API (no UI login needed)
./scripts/verify-db.sh inventory-db inventory
./scripts/cleanup.sh inventory                         # apps, AppProject, namespace, repo, catalog location
./scripts/cleanup.sh --template                        # remove the template itself
```
`test-order.sh`, `publish-template.sh --register` and `cleanup.sh` call the RHDH API with the
demo's static `api-clients` token from `rhdh/backend-secret` (as the showroom scripts do), or
`RHDH_TOKEN` if exported.
