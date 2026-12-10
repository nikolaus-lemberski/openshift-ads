# ${{ values.name }}-db-gitops

GitOps repository for the PostgreSQL database **${{ values.name }}**, ordered via Red Hat Developer Hub.

- `argocd/` - Argo CD application (synced by the bootstrap app `${{ values.name }}-db-bootstrap`)
- `database/` - CloudNativePG `Cluster` (single instance, size ${{ values.size }}, PostgreSQL ${{ values.pgVersion }})
- `docs/` - connection guide (shown in Developer Hub → Docs)

Connection: `${{ values.name }}-rw.${{ values.namespace }}.svc:5432`, credentials in Secret `${{ values.name }}-app`.
