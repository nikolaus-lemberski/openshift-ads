# Phase 2: Database via GitLab + Argo CD (`rhdh-gitops`)

Goal: show that a Git repo plus an Argo CD Application is all it takes to provision a
single-instance PostgreSQL. Phase 3's template automates exactly these steps.

Tested 2026-12-10 (CloudNativePG 1.30.2, OpenShift GitOps 1.22).

## GitLab access (no extra token)

As in the earlier showroom add-on (`adv-app-platform-demo-showroom`, template-lifecycle
scripts), the scripts reuse the demo's **own root PAT** from Secret
`gitlab/root-user-personal-token`. It is read at run time by `scripts/lib.sh` and never written to
disk. Export `GITLAB_TOKEN` to use a different token.

## Run it

```bash
./scripts/gitops-example.sh up          # GitLab repo parasol/demo-db-gitops + bootstrap app
./scripts/verify-db.sh demo-db demo-db  # wait for ready + psql smoke test
./scripts/gitops-example.sh down        # delete app (cascades to DB) + GitLab repo
```

`up` does:
1. Creates the public GitLab project `parasol/demo-db-gitops` (public like the demo's other
   repos, because `rhdh-gitops` has no GitLab credentials configured).
2. Pushes [`gitops/example-repo/`](../gitops/example-repo) after filling in `{{ gitlab_host }}` /
   `{{ rhdh_gitops_namespace }}`:
   - `argocd/demo-db.yaml`: child Application → path `database/`, destination namespace
     `demo-db`, `CreateNamespace=true`, automated sync with prune + self-heal
   - `database/cluster.yaml`: the single-instance CNPG `Cluster`
3. Applies [`gitops/bootstrap-application.yaml`](../gitops/bootstrap-application.yaml)
   (`demo-db-bootstrap` → path `argocd/`). This is the app RHDH's `argocd:create-resources` will create.

Resulting app tree in Argo CD (`https://rhdh-gitops-server-rhdh-gitops.<apps-domain>`):
```
demo-db-bootstrap ──► Application demo-db ──► Namespace demo-db, Cluster demo-db ──► Pod, PVC, Services, Secret demo-db-app
```

## Results

| Test | Result |
|---|---|
| Provision | `up` → app `Synced/Healthy` in **~90 s**. psql via Secret `demo-db-app` OK (PostgreSQL 17.11). |
| Health check | Argo CD's **built-in** health check for `postgresql.cnpg.io/Cluster` works: `Progressing: Creating primary instance demo-db-1` → `Healthy`. No custom health check needed. |
| Day 2 via Git | Commit `storage.size: 5Gi → 10Gi` in GitLab → Argo CD picked it up after **~3 min** (polling, no webhook) → PVC expanded online ~1 min later. |
| Self-heal | Manual `oc patch` of the Cluster (CPU limit) reverted by Argo CD in **~8 s**. |
| Delete | Deleting `demo-db-bootstrap` cascades: child app → Cluster → pod/PVC/PV, in **~13 s**. Data is gone (expected). The GitLab project is deleted immediately (no delayed deletion), so the name can be reused. |

## Demo tips

- Argo CD polls Git every ~3 min. During a live demo, press **Refresh** on the app in the
  Argo CD UI (or `oc annotate application <app> -n rhdh-gitops argocd.argoproj.io/refresh=normal --overwrite`)
  instead of waiting.
- `scripts/lib.sh` → `gitlab_commit_file <group/repo> <path> <local-file> <msg>` simulates a
  developer commit without cloning.

## Takeaways for Phase 3

- The bootstrap → child app → `database/` layout works unchanged with the template.
- No credentials in Git, no Argo CD repo secret needed (public repo).
- Catalog annotation for the Argo CD tab: `argocd/app-name: <name>-db` (the child app).
