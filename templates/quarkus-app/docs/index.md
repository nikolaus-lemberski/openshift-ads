# Create Quarkus REST Application

Creates a new Quarkus REST service with everything needed to take it from the first commit to
production.

| Created | Details |
|---|---|
| Source repository `<group>/<name>` | Quarkus 3 REST app (`/api/hello`, `/api/info`, Swagger UI, health), Containerfile, TechDocs, `catalog-info.yaml` |
| GitOps repository `<group>/<name>-gitops` | `argocd/` (4 Argo CD applications), `build/` (Tekton), `app/` (Helm chart, one values file per environment) |
| Namespaces | `<name>-dev` (app + pipelines), `<name>-preprod`, `<name>-prod` |
| Pipelines | `push` (same as "Onboarding features on Parasol Insurance application"), `tag-promote` + `validate`, `release-promote` |
| Image | `quay.<apps-domain>/parasol/<name>` (`latest` from main, one tag per Git tag, signed SBOM attestation); environments run it by digest |
| Catalog | Component `<name>` with Argo CD, Kubernetes/Topology, CI, Image Registry, SonarQube, GitLab, API and Docs tabs; API `<name>-api` (OpenAPI read from the dev app's `/q/openapi`) |

| Git event | Result |
|---|---|
| push to `main` | build, test, SonarQube, ACS, SBOM → GitOps commit (image digest) → **dev** |
| push tag `vX.Y.Z` | build `:vX.Y.Z`, ACS, SBOM, Conforma → GitOps commit → **preprod** |
| GitLab release for `vX.Y.Z` | verify signed image of the tag, Conforma → GitOps commit → **prod** |
