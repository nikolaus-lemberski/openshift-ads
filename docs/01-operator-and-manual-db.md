# 01: PostgreSQL operator and a hand-made database

Single-instance PostgreSQL with the CloudNativePG operator, **without** RHDH or Argo CD.
It shows what the operator does and what the template builds on.
Tested 2026-12-10 (OpenShift 4.20, CloudNativePG 1.30.2).

## Install the operator

```bash
oc apply -k prerequisites/operator
oc get csv -n openshift-operators | grep cloudnative-pg     # wait for "Succeeded" (~1-2 min)
```
This is a Subscription to `cloudnative-pg` (`certified-operators`, channel `stable-v1`) in
`openshift-operators`. The demo's `global-operators` OperatorGroup already exists there.
It adds the CRDs `*.postgresql.cnpg.io` (`clusters`, `databases`, `poolers`, `backups`, …).

Console alternative: *OperatorHub → "CloudNativePG" (Certified) → Install → All namespaces*.

## Create a database

```bash
oc apply -k manual                              # namespace pg-manual-test + Cluster demo-db
./scripts/verify-db.sh pg-manual-test demo-db   # waits for ready, then runs psql via the Secret
```
[`manual/cluster.yaml`](../manual/cluster.yaml) is the whole database: `instances: 1`, image
`ghcr.io/cloudnative-pg/postgresql:17`, `bootstrap.initdb` (database + owner), storage, resources.
`inheritedMetadata` labels the pods/services with `backstage.io/kubernetes-id` so RHDH can find them.

Ready after **~100 s**. The operator creates:

| Object | Name | Note |
|---|---|---|
| Pod, PVC | `demo-db-1` | 5Gi on the default SC (ceph-rbd) |
| Service | `demo-db-rw` | **use this one** (primary). `-ro`/`-r` only matter with replicas. |
| Secret | `demo-db-app` | `username`, `password`, `host`, `port`, `dbname`, `uri`, `jdbc-uri`, … (password generated) |

## Connect

```bash
oc apply -f manual/psql-test-job.yaml && oc logs -f job/psql-test -n pg-manual-test
oc port-forward svc/demo-db-rw 5432 -n pg-manual-test     # from the laptop
```
In an app, pull `jdbc-uri` (it contains user and password) from the Secret:
```yaml
env:
  - name: QUARKUS_DATASOURCE_JDBC_URL      # Spring: SPRING_DATASOURCE_URL
    valueFrom: { secretKeyRef: { name: demo-db-app, key: jdbc-uri } }
```

## Observations

- Runs under the default `restricted-v2` SCC. No anyuid or privileged access needed.
- Image tags 15–18 exist on `ghcr.io`. The template offers 16/17/18 (default 17).
- `oc delete -k manual` removes the database and its data (PV reclaim policy `Delete`).
  The namespace then stays `Terminating` for 15+ min. OLM keeps copying the cluster-wide CSVs
  into it, and the Pipelines operator re-creates its CA ConfigMaps. This is harmless. Just don't
  reuse the name right away.
