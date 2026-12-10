# 02: Database via GitLab + Argo CD

A Git repo plus an Argo CD Application is enough to provision the database. This is
exactly what the template in [03](03-rhdh-template.md) automates.
Tested 2026-12-10 (OpenShift GitOps 1.22, `rhdh-gitops` instance).

## Run it

```bash
./scripts/gitops-example.sh up          # GitLab repo parasol/demo-db-gitops + bootstrap app
./scripts/verify-db.sh demo-db demo-db
./scripts/gitops-example.sh down        # delete app (cascades to the DB) + GitLab repo
```

`up` pushes [`gitops/example-repo/`](../gitops/example-repo) to a new public GitLab project and
applies [`gitops/bootstrap-application.yaml`](../gitops/bootstrap-application.yaml):

```
demo-db-bootstrap (path argocd/) ──► Application demo-db (path database/, CreateNamespace, prune + self-heal)
                                      └─► Namespace demo-db ──► Cluster demo-db ──► Pod, PVC, Services, Secret demo-db-app
```

The repo is public because `rhdh-gitops` has no GitLab credentials, the same as the demo's other repos.
GitLab access uses the demo's root token, read at run time (see README).

## Results

| Test | Result |
|---|---|
| Provision | Synced/Healthy after **~90 s**. psql via Secret OK. |
| Health | Argo CD's built-in check for `postgresql.cnpg.io/Cluster` works (Progressing → Healthy) |
| Change via Git | Commit `storage.size 5Gi → 10Gi` → picked up after ~3 min (polling) → PVC grew online ~1 min later |
| Self-heal | Manual `oc patch` on the Cluster reverted in ~8 s |
| Delete | Deleting the bootstrap app removes everything incl. the PV in ~13 s. The GitLab project is deleted immediately, so the name can be reused. |

Demo tip: press **Refresh** in the Argo CD UI instead of waiting for the 3-minute poll.
`scripts/lib.sh` has `gitlab_commit_file` to simulate a developer commit without cloning.
