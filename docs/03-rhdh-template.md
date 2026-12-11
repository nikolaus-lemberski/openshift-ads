# 03: Developer Hub template "Order PostgreSQL Database"

Tested 2026-12-10 (RHDH 1.9) with API-driven orders (`scripts/test-order.sh`), and in the UI on
2026-12-11: `pe1` registers the template, `dev1` orders a database (screenshots below).

## Publish

```bash
./scripts/publish-template.sh               # fill in cluster values, push templates/ to GitLab rhdh/postgres-self-service
```
Then register the template in the catalog in one of these ways:

- **In the UI, as platform engineer (good for the demo).** Open RHDH in a **private browser
  window** and log in as `pe1` (pe = platform engineer). Go to **Create → Import an existing Git
  repository**, paste the location URL printed by the script
  (`https://gitlab-gitlab.<apps-domain>/rhdh/postgres-self-service/-/blob/main/catalog-info.yaml`)
  → **Analyze → Import**. If auto-discovery was faster, the wizard reports that the location
  already exists and offers **Refresh** instead. The private window keeps the `pe1` session
  separate from `dev1`, who orders the database in the normal window.

  ![pe1: Import an existing Git repository](images/pe1-import-template.png)
- **By script:** `./scripts/publish-template.sh --register`
- **Do nothing:** the GitLab catalog provider finds the repo within 5 min.

Re-run the script after changing the template. `test-order.sh` forces RHDH to re-read it.

## The form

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

## What it does

| Step | Action | Result |
|---|---|---|
| Render | `fetch:template` | `argocd/`, `database/cluster.yaml`, `catalog-info.yaml`, `docs/` + `mkdocs.yml`, `README.md` |
| Repo | `publish:gitlab` | public `<group>/<name>-db-gitops` |
| Argo CD | `argocd:create-resources` | AppProject + app `<name>-db-bootstrap` in `rhdh-gitops` → child app `<name>-db` |
| Catalog | `catalog:register` | `Resource <name>-db`, type `database` |

The task page then shows links (catalog, repo, Argo CD) and a **Connection details** box:
host `<name>-rw.<name>-db.svc:5432`, database, user, Secret `<name>-app`.

The catalog entity has owner/system relations, plus the **Argo CD**, **Kubernetes/Topology**
(pod and services found via the `backstage.io/kubernetes-id` label), **Docs** (connection guide)
and **GitLab** tabs. It also links to Argo CD and the OpenShift console.

## Test results

| Order | Result |
|---|---|
| `orders`: small, PG 17, `parasol` | 4/4 steps in ~10 s, DB ready **~2 min** after ordering, psql OK, TechDocs builds, Kubernetes plugin finds pod + services |
| `cleantest`: medium, PG 18, `devteam1` | Correct image/size/resources. `cleanup.sh` removed everything (apps, AppProject, namespace, repo, catalog entity). |

## Demo script

Use two browser windows: a **private window as `pe1`** (platform engineer) and a **normal window
as `dev1`** (developer).

0. **`pe1` publishes the golden path** (private window): register the template as described under
   *Publish*. Show the template repo in GitLab: the platform team owns it and versions it in Git.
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
loads the RHDH backend). Don't reuse a name you just deleted (namespace termination is slow).

## Rehearse and clean up

```bash
./scripts/test-order.sh inventory medium 18 devteam1   # order via API, no UI login
./scripts/verify-db.sh inventory-db inventory
./scripts/cleanup.sh inventory                         # everything for that DB
./scripts/cleanup.sh --template                        # the template itself
```

## Maintaining the template

- Cluster-specific values use the demo's `{{ gitlab_host }}`, `{{ rhdh_gitops_namespace }}` and
  `{{ cluster_subdomain }}` placeholders, **only in `template.yaml`**. They are passed into the
  skeleton as `values.*`. `publish-template.sh` fails if any are left unreplaced.
- `publish:gitlab` in RHDH 1.9 rejects a `description` input.
- After changing the skeleton's Nunjucks logic (`{% if %}` blocks in `database/cluster.yaml`,
  `catalog-info.yaml`), re-publish and run `test-order.sh` with different sizes/options.
