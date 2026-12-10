# demo-db-gitops

Example GitOps repo for a self-service PostgreSQL database (Phase 2 of the
postgres-self-service add-on). Argo CD (`rhdh-gitops`) syncs:

- `argocd/`   → child Application `demo-db` (via bootstrap app `demo-db-bootstrap`)
- `database/` → CloudNativePG `Cluster demo-db` in namespace `demo-db`

Connection: Service `demo-db-rw.demo-db.svc:5432`, credentials in Secret `demo-db-app`.
