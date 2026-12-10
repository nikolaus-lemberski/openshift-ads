# Plan & Status: Self-Service PostgreSQL in Red Hat Developer Hub

Add-on for the RHDP item **OpenShift Advanced App Platform Demo** (see [README](README.md)).
It is applied on the fly to a freshly ordered cluster, using only this folder.

## Status (2026-12-10)

| Phase | Content | Status | Details |
|---|---|---|---|
| 0 | Environment check | ✔ done | `scripts/check-environment.sh` |
| 1 | Operator + hand-made database | ✔ done | [docs/01](docs/01-operator-and-manual-db.md) |
| 2 | Database via GitLab + Argo CD | ✔ done (the hand-made example was removed after Phase 3; the skeleton is the single source) | [docs/02](docs/02-gitops-db.md) |
| 3 | RHDH template "Order PostgreSQL Database" | ✔ done (API rehearsal) | [docs/03](docs/03-rhdh-template.md) |

The demo cluster used for development was torn down on 2026-12-10.

## Next steps

1. Order a fresh demo cluster and run the setup from the README. This is the **first run of
   all scripts on a new cluster**.
2. UI walkthrough as `dev1` following the demo script in docs/03. Check the form, the
   connection-details box, and the Argo CD / Kubernetes / Topology / Docs tabs. Take screenshots.
3. `git init` and push this folder to the owner's personal Git account.

Optional extras (only if a use case needs them): install the operator through Argo CD instead of
`oc apply`, connect a Quarkus app to an ordered database, a PgBouncer `Pooler` option, metrics
via `PodMonitor`.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Operator | **CloudNativePG** (`certified-operators`, `stable-v1`), AllNamespaces in `openshift-operators` | One simple `Cluster` CR. It generates a Secret with `uri`/`jdbc-uri`. No license needed. Argo CD has a built-in health check for it. |
| Topology | **Always a single instance** | The demo is about the portal, not HA. Ready in ~2 min. |
| Approval | **None.** Ordering provisions immediately. | Demo scope. |
| Placement | Own namespace **`<name>-db`** (not a form field) | Isolation, easy cleanup. Apps connect via `<name>-rw.<name>-db.svc:5432`. |
| GitOps layout | One public repo per DB (`<group>/<name>-db-gitops`), bootstrap app → `argocd/` → child app → `database/` | Same pattern as the demo's `quarkus-rest-api` template. Public because `rhdh-gitops` has no GitLab credentials. |
| Argo CD | `rhdh-gitops` instance (`argoInstance: main`), `project: default` | The instance RHDH already shows. Its controller has cluster-wide rights. |
| Template registration | GitLab repo `rhdh/postgres-self-service` with a `catalog-info.yaml` Location. Auto-discovered or registered via API. | No change to the RHDH config, which the demo manages through GitOps and would revert. |
| Cluster-specific values | Demo's `{{ gitlab_host }}`-style placeholders in `template.yaml`, filled in by `publish-template.sh` | Same convention as the demo's own templates. |
| Credentials | None in Git (operator-generated). Scripts reuse the demo's GitLab root token and RHDH API token at run time. | Pattern from the earlier showroom add-on. Nothing to create or store. |
| Upstream | **No contribution.** Standalone add-on. | Demo scope. |

## Base demo facts this relies on

- The demo is managed by `openshift-gitops` (app-of-apps from `ocp-app-platform-demo-helm`, self-heal).
  **Only add objects. Never patch RHDH config or ArgoCD CRs.**
- RHDH already has everything needed: `publish:gitlab`, Roadie `argocd:create-resources`,
  `catalog:register`, the GitLab catalog provider (scans all projects every 5 min), and the Argo CD,
  Kubernetes, Topology and TechDocs plugins.
- GitLab groups: `rhdh` (pe1, pe2), `parasol` (dev1, dev2, pe1, pe2), `devteam1` (dev1, dev2).
  Catalog groups include `devteam1`, `developers`, `rhdh`. Systems include `parasol-insurance`.
- Default StorageClass `ocs-external-storagecluster-ceph-rbd` (expandable).

## Gotchas

| Gotcha | Handling |
|---|---|
| `publish:gitlab` (RHDH 1.9) rejects a `description` input | Not used |
| `argocd:create-resources` also creates an AppProject `<name>-db-bootstrap` and fails if the app exists | `cleanup.sh <name>` removes app, AppProject, namespace, repo and catalog location |
| Argo CD polls Git every ~3 min | Click **Refresh** in Argo CD during a demo |
| GitLab catalog discovery every 5 min | `publish-template.sh --register` |
| First TechDocs build briefly loads the RHDH backend (1 CPU limit). Probes failed for a moment once. | Open the Docs tab once before the demo |
| Deleted namespaces stay `Terminating` for 15+ min (OLM copied CSVs, Pipelines ConfigMaps) | Harmless. Don't reuse a DB name right away. |
| Deleting the Argo CD app deletes the PVC | Expected. Data is gone. |
| `{{ }}` placeholders vs scaffolder `${{ }}` | Placeholders only in `template.yaml`. The publish script fails on leftovers. |
