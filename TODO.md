# TODO

## Rename the "PostgreSQL add-on" identifiers to the Advanced Developer Suite scope

The README describes the repo as the OpenShift Advanced Developer Suite demo, but code and config
still use the names from when it was a PostgreSQL add-on. Suggested new names (to be decided):

| Old | New (proposal) |
|---|---|
| GitLab repo / catalog Location `rhdh/postgres-self-service` | `rhdh/golden-path-templates` |
| Chart, Argo CD app and namespace `self-service-addon` | `template-publisher` |
| Label `app.kubernetes.io/part-of: postgres-self-service` | `golden-path-templates` |
| Commit author "Self-Service Add-on" / "Postgres Self-Service Add-on" | "Golden Path Templates" |
| Descriptions "(demo add-on)" | drop |

Places to change:

- [ ] `templates/catalog-info.yaml`: Location `name`, `description`, comment
- [ ] `templates/postgres-database/skeleton/database/cluster.yaml` and
      `templates/postgres-database/skeleton/argocd/${{ values.name }}-db.yaml`: `part-of` label
- [ ] `scripts/publish-template.sh`: `REPO`, project description, comment
- [ ] `scripts/cleanup.sh`: `--template` repo path and location filter
- [ ] `scripts/test-app.sh`: catalog refresh `entityRef` (`location:default/postgres-self-service`)
- [ ] `scripts/lib.sh`: commit author, "showroom add-on" comment
- [ ] `platform/charts/self-service-addon/`: rename chart directory, `Chart.yaml` name,
      `values.yaml` project, commit author in `templates/publish-job.yaml`
- [ ] `platform/charts/app-of-apps/values.yaml` (`addon.name`, `addon.namespace`) and
      `templates/addon.yaml` (chart path; consider renaming the `addon` key and file too)
- [ ] `platform/bootstrap/bootstrap.sh`: namespace and `source-repo` secret for private repos
- [ ] `platform/charts/gitlab/values.yaml`, `platform/catalog/catalog-info.yaml`: comments
- [ ] `README.md`: all mentions of the old names

Migration on existing clusters:

- Argo CD prunes the old `self-service-addon` app; delete the old namespace and the GitLab repo
  `rhdh/postgres-self-service` by hand (or `./scripts/cleanup.sh --template` before switching). It
  still holds the templates, so RHDH would list them twice.
- Databases ordered before the rename keep the old `part-of` label (it's only informational).

Test afterwards on a fresh cluster: template publishing, `test-order.sh`, `verify-db.sh`,
`test-app.sh`, `promote-app.sh` (tag and release), `cleanup*.sh`.

## Remove what only served the OpenShift Advanced App Platform Demo

The demo no longer runs on top of the RHDP "OpenShift Advanced App Platform Demo", only on a
fresh cluster via `platform/`. The docs are updated; this code is still there:

- [ ] `prerequisites/operator/`: CloudNativePG Subscription for the RHDP demo (on a fresh cluster
      the `self-service-addon` chart installs the operator). Delete.
- [ ] `scripts/check-environment.sh`: checks that the RHDP base demo is in place. Delete, or turn
      into a health check for the `platform/` install (no other script uses it).
- [ ] `scripts/publish-template.sh`: only needed where no publishing job runs. Keep as a dev aid
      for trying template changes without a commit, or delete (`--register` is RHDP-only).
- [ ] `templates/quarkus-app/source/catalog-info.yaml`: the **Open in Dev Spaces** link and the
      `jira/project-key: PARASOL` annotation lead nowhere, Dev Spaces and Jira aren't installed.
      Remove them (and the devfile, if nothing else uses it), or add Dev Spaces to `platform/`.
- [ ] Comments that mention RHDP or the base demo, e.g. in `scripts/lib.sh` ("showroom add-on")
      and `platform/charts/`.

