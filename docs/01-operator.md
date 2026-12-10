# 01: The operator

CloudNativePG turns one `Cluster` resource into a running PostgreSQL. The resource each
ordered database gets is [`templates/postgres-database/skeleton/database/cluster.yaml`](../templates/postgres-database/skeleton/database/cluster.yaml).
Tested 2026-12-10 (OpenShift 4.20, CloudNativePG 1.30.2). It was first tried with a hand-applied
`Cluster`, then through the template.

## Install

```bash
oc apply -k prerequisites/operator
oc get csv -n openshift-operators | grep cloudnative-pg     # wait for "Succeeded" (~1-2 min)
```
This is a Subscription to `cloudnative-pg` (`certified-operators`, channel `stable-v1`) in
`openshift-operators`. The demo's `global-operators` OperatorGroup already exists there.
It adds the CRDs `*.postgresql.cnpg.io` (`clusters`, `databases`, `poolers`, `backups`, …).

Console alternative: *OperatorHub → "CloudNativePG" (Certified) → Install → All namespaces*.

## What a `Cluster` becomes

The `Cluster` specifies `instances: 1`, image `ghcr.io/cloudnative-pg/postgresql:<version>`,
`bootstrap.initdb` (database + owner), storage and resources. `inheritedMetadata` labels the pods and
services with `backstage.io/kubernetes-id` so RHDH can find them. It is ready after **~100 s**.

| Object | Name | Note |
|---|---|---|
| Pod, PVC | `<name>-1` | PVC on the default SC (ceph-rbd, expandable) |
| Service | `<name>-rw` | **use this one** (primary). `-ro`/`-r` only matter with replicas. |
| Secret | `<name>-app` | `username`, `password`, `host`, `port`, `dbname`, `uri`, `jdbc-uri`, … (password generated) |

## Connect

```bash
./scripts/verify-db.sh <namespace> <name>                 # waits for ready, then runs psql via the Secret
oc port-forward svc/<name>-rw 5432 -n <namespace>         # from the laptop
```
In an app, pull `jdbc-uri` (it contains user and password) from the Secret:
```yaml
env:
  - name: QUARKUS_DATASOURCE_JDBC_URL      # Spring: SPRING_DATASOURCE_URL
    valueFrom: { secretKeyRef: { name: <name>-app, key: jdbc-uri } }
```

## Observations

- Runs under the default `restricted-v2` SCC. No anyuid or privileged access needed.
- Image tags 15–18 exist on `ghcr.io`. The template offers 16/17/18 (default 17).
- Deleting the `Cluster` removes its data (PV reclaim policy `Delete`). The namespace then stays
  `Terminating` for 15+ min. OLM keeps copying the cluster-wide CSVs into it, and the Pipelines
  operator re-creates its CA ConfigMaps. This is harmless. Just don't reuse the name right away.
