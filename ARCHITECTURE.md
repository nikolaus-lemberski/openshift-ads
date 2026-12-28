# Architecture: workflows, pipelines and the trusted software supply chain

The [README](README.md) explains how to install and demo the platform. This document explains how
it works: the workflows from install to production, the pipelines step by step, the measures that
secure the supply chain (signing, attestations, verification gates), the components with their
key configuration, and how the platform charts differ from upstream.

- [1. Overview](#1-overview)
- [2. Workflows](#2-workflows)
- [3. Pipelines](#3-pipelines)
- [4. Securing the supply chain](#4-securing-the-supply-chain)
- [5. Components and key configuration](#5-components-and-key-configuration)
- [6. Secrets](#6-secrets)
- [7. Maintaining the platform](#7-maintaining-the-platform)
- [8. Design decisions](#8-design-decisions)

## 1. Overview

```
 ┌──────────────────────────── Red Hat Developer Hub ───────────────────────────┐
 │ Templates · Catalog · TechDocs · Argo CD / Topology / Tekton / Quay / Sonar  │
 └───────┬─────────────────────────────────────────────────────────────────────┘
         │ scaffolds                                     login: Keycloak (realm backstage)
         ▼
 GitLab: source repo ──webhook──► EventListener ──► Tekton pipelines (namespace <app>-dev)
         GitOps repo ◄── digest commit ───────────────────┘   │   │    │      │
              │                                               │   │    │      └─► SBOM ─► TPA
              │ webhook / polling                             │   │    └─► scan/check ─► ACS
              ▼                                               │   └─► quality gate ─► SonarQube
 Argo CD (rhdh-gitops) ──► <app>-dev / -preprod / -prod       └─► image, .sig, .att ─► Quay
                                                                         ▲
 Tekton Chains (signs every build, keyless) ── Fulcio / Rekor / TUF ─────┘  Trusted Artifact Signer
 Conforma (verifies signature + provenance + policy before preprod and prod)

 Secrets: Vault ──► External Secrets Operator ──► Kubernetes Secrets (nothing in Git)
 Platform itself: OpenShift GitOps (openshift-gitops) ──► app-of-apps ──► one Application per component
```

Two Argo CD instances keep platform and workloads apart:

| Instance | Namespace | Syncs |
|---|---|---|
| OpenShift GitOps default | `openshift-gitops` | The platform: `app-of-apps` from this repository |
| `rhdh-gitops` | `rhdh-gitops` | What the golden paths create: database and app GitOps repos in GitLab |

## 2. Workflows

### 2.1 Platform installation

```
bootstrap.sh
  ├─ checks: cluster-admin, trusted *.apps certificate, default StorageClass, ODF / NooBaa
  │         (no ODF: sets odf.install, kept on re-runs)
  ├─ asks for one password (or keeps the existing one on re-runs)
  ├─ OLMConfig: disable OLM role aggregation (where the OpenShift release supports it)
  ├─ installs the OpenShift GitOps operator + Argo CD settings
  └─ applies the root Application app-of-apps (repo URL, revision, apps domain, API URL, password)
        │  Argo CD, automated sync with prune + self-heal, retries
        ▼
   wave 0  Vault, External Secrets, OpenShift Pipelines (+ Chains config), ACS, ODF (only with odf.install)
   wave 1  GitLab, Keycloak, Quay, Argo CD instance rhdh-gitops
   wave 2  SonarQube, Trusted Artifact Signer, TPA prerequisites, Developer Hub operator
   wave 3  Developer Hub, OpenShift OAuth (Keycloak login), TPA
   wave 4  template-publisher: CloudNativePG operator + job that pushes templates/ to GitLab
```

Each component's setup job (Ansible or shell, run as an Argo CD hook or plain Job) creates what the
component needs at runtime and **writes generated credentials to Vault** (GitLab root token, Quay
robot auth, ACS API token, SonarQube token, Kubernetes SA token for RHDH). Consumers read them back
through ExternalSecrets. Only five values are passed in; every hostname and per-service secret is
derived from them (`platform/charts/app-of-apps/templates/_helpers.tpl`: per-service secrets are
`sha256(password:<service>)`, so re-runs are deterministic).

### 2.2 Template publishing

```
git push (this repo) ──► Argo CD ──► template-publisher Job (new revision = new Job)
   └─ replaces {{ gitlab_host }}, {{ cluster_subdomain }}, {{ keycloak_host }}, {{ rhdh_host }}, {{ rhdh_gitops_namespace }}
   └─ pushes templates/ to GitLab rhdh/golden-path-templates, platform/catalog/ to rhdh/platform-catalog
RHDH GitLab catalog provider (every 5 min) ──► templates appear on the Create page
```

The platform team owns and versions the golden paths in Git; developers only see the result.

### 2.3 Golden path 1: Order PostgreSQL Database

```
RHDH form ──► fetch:template ──► publish:gitlab <group>/<name>-db-gitops
          ──► argocd:create-resources (rhdh-gitops): <name>-db-bootstrap ──► <name>-db
          ──► catalog:register Resource <name>-db
Argo CD ──► Namespace <name>-db ──► CloudNativePG Cluster ──► Secret <name>-app (generated password)
```

No pipeline: the database is declarative. Day-2 changes are commits to `database/cluster.yaml`.

### 2.4 Golden path 2: Create Quarkus REST Application

**Scaffolding** (`templates/quarkus-app/template.yaml`, ~10 s):

| Step | Action | Result |
|---|---|---|
| `fetch-source` | `fetch:template` from `source/` | Quarkus app, `Containerfile`, `catalog-info.yaml` (Component and API `<name>-api`, definition from the dev app's `/q/openapi`), TechDocs |
| `fetch-gitops` | `fetch:template` from `gitops/` | `argocd/` (4 Applications), `build/` (pipelines, tasks, triggers, secrets), `app/` (Helm chart + values per environment) |
| `publish-source`, `publish-gitops` | `publish:gitlab` | `<group>/<name>` and `<group>/<name>-gitops` |
| `argocd` | `argocd:create-resources` | `<name>-bootstrap` in `rhdh-gitops`, which creates `<name>-build`, `-dev`, `-preprod`, `-prod` |
| `register` | `catalog:register` | Component `<name>` |

**First sync** of `<name>-build` (into `<name>-dev`): ExternalSecrets pull credentials from Vault,
the Job `link-quay-push-secret` adds the Quay credentials to the operator-managed `pipeline`
ServiceAccount (Chains pushes signatures with it), and the Job `<name>-webhooks` registers two
GitLab webhooks and fires a test push event, which starts the first push pipeline:

| Webhook | Events | Target |
|---|---|---|
| Source repo | push to `main`, tag push, release | EventListener route `el-<name>.<apps-domain>` (token checked by the GitLab interceptor) |
| GitOps repo | push | `rhdh-gitops` `/api/webhook`, so digest commits sync immediately |

**From commit to production:**

```
developer                 GitLab                Tekton (<name>-dev)                       GitOps repo / Argo CD
─────────                 ──────                ───────────────────                       ─────────────────────
git push main ──────────► Push Hook ──────────► <name>-push
                                                  build, test, Sonar, image :latest,
                                                  ACS, SBOM ─────────────────────────────► values-dev.yaml ──► dev
                                                  Chains signs the build (async)

tag v1.0.0 ─────────────► Tag Push Hook ──────► <name>-tag-promote
                                                  build, test, image :v1.0.0, ACS, SBOM
                                                  └─ creates PipelineRun <name>-validate, ends
                                                Chains signs tag-promote run (PipelineRun attestation)
                                                <name>-validate
                                                  wait for signed build + attestation,
                                                  Conforma ──────────────────────────────► values-preprod.yaml ──► preprod

release v1.0.0 ─────────► Release Hook ───────► <name>-release-promote
                                                  resolve :v1.0.0 digest (no rebuild),
                                                  wait for signed build + attestation,
                                                  Conforma ──────────────────────────────► values-prod.yaml ──► prod
```

The Git tag and the GitLab release are the approvals; there is no merge request in the promotion
path. Prod runs the exact bytes that preprod runs: the release promotes the digest the tag build
produced.

## 3. Pipelines

All pipelines, tasks and triggers live in the **GitOps repo** (`build/`), not in the source repo:
the platform team owns them, the app team can't change what runs. They run in `<name>-dev` as the
operator-managed `pipeline` ServiceAccount. The cluster tasks `git-clone` and `buildah` come from
`openshift-pipelines` (cluster resolver); all other tasks are namespaced copies with the suffix
`-secured`.

### 3.1 Triggers

One EventListener `<name>-listener`, three triggers. Each runs the `gitlab` ClusterInterceptor
(webhook token from Secret `gitlab-webhook-secret`, event type) and a `cel` filter:

| Trigger | GitLab event | CEL filter | Binding | Starts |
|---|---|---|---|---|
| `push` | `Push Hook` | `ref == refs/heads/main`, not a branch deletion | `git-revision = body.after` | `<name>-push` |
| `tag-push` | `Tag Push Hook` | not a tag deletion | `git-tag` (from `ref`), `git-revision = checkout_sha`, `tagger-email` | `<name>-tag-promote` |
| `release` | `Release Hook` | `action == create` | `git-tag = body.tag` | `<name>-release-promote` |

PipelineRuns carry the label `backstage.io/kubernetes-id: <name>`, so RHDH's CI tab shows them.
Workspaces: a fresh 2Gi PVC per run for the source, a shared PVC `maven-cache`, and Secrets
`gitlab-basic-auth`, `quay-push-secret`, `sonarqube-credentials`. TektonConfig's coschedule mode is
set to `pipelineruns` so a task may mount both PVCs.

### 3.2 `<name>-push` (push to `main` → dev)

| # | Task | What it does | Fails the run when |
|---|---|---|---|
| 1 | `clone-source` | `git-clone` of the pushed revision, TLS verified | |
| (1a) | `verify-commit` | Only with "Verify commit signatures": `gitsign verify` of `HEAD` ([4.4](#44-commit-signing-optional)) | commit unsigned or signed by someone other than its author |
| 2 | `maven-build` | `mvn package` (incl. unit tests) on `ubi9/openjdk-21` | build or tests fail |
| 3 | `sonar-scan` | `mvn sonar:sonar` with `sonar.qualitygate.wait=true` | quality gate `Parasol` fails |
| 4 | `build-and-push` | `buildah` → `quay.<apps-domain>/parasol/<name>:latest`, result `IMAGE_DIGEST` | |
| 5 | `acs-image-scan` | `roxctl image scan` by digest, summary for RHDH | |
| 5 | `acs-image-check` | `roxctl image check` against build-time policies | an enforced policy is violated |
| 6 | `acs-deployment-check` | Renders `app/` with `values-dev.yaml` + new digest, `roxctl deployment check` | an enforced deploy-time policy is violated |
| 7 | `generate-sbom` | syft → CycloneDX 1.6 (OS packages + Java archives), `cosign attest` it to the image, verify | SBOM missing or attestation can't be verified |
| 8 | `upload-sbom-to-tpa` | Upload to TPA (OIDC client credentials `tpa-cli`), labels `stage`, `dev`, `component` | upload fails |
| 9 | `deploy-to-dev` | `update-manifest`: `image.tag=latest`, `image.digest=sha256:…` in `values-dev.yaml`, push | |

### 3.3 `<name>-tag-promote` (tag push → build for preprod)

Same as the push pipeline up to the SBOM, with these differences: image tag `:<git-tag>`, no
SonarQube (the commit already passed it on `main`), the ACS deployment check renders
`values-preprod.yaml`, the SBOM is labelled `stage=preprod` and `dev=<tagger email>`. The last task
`trigger-validation` creates a `<name>-validate` PipelineRun and ends the pipeline.

Why a second pipeline: Tekton Chains attests every TaskRun right away, but a PipelineRun only
**after it has finished**. Conforma needs the PipelineRun attestation, so the validation can't run
inside the pipeline that it validates.

### 3.4 `<name>-validate` (→ preprod)

| # | Task | What it does |
|---|---|---|
| 1 | `wait-for-signed-build` | Polls the `tag-promote` runs for this tag until one is `Succeeded` and annotated `chains.tekton.dev/signed=true` (timeout 30 min; fails if all runs for the tag failed) |
| 2 | `wait-for-attestation` | `cosign verify-attestation --type slsaprovenance` with the Chains identity until it succeeds (timeout 5 min) |
| 3 | `conforma-validate` | `ec validate image` ([4.5](#45-verification-gate-conforma)) |
| 4 | `promote-to-preprod` | `update-manifest` → `values-preprod.yaml` (tag + digest) |

### 3.5 `<name>-release-promote` (GitLab release → prod)

| # | Task | What it does |
|---|---|---|
| 1 | `resolve-image` | `oc image info quay…/<name>:<tag>` → digest; waits up to 30 min, so a release created together with a new tag waits for the tag build |
| 2–4 | `wait-for-signed-build`, `wait-for-attestation`, `conforma-validate` | as in `validate`, on the resolved digest |
| 5 | `promote-to-prod` | `update-manifest` → `values-prod.yaml` (tag + digest) |

No rebuild: prod gets the image the tag build pushed and Chains signed.

### 3.6 `update-manifest` (the only way to deploy)

Clones the GitOps repo, sets `image.tag` and `image.digest` in `app/values/values-<env>.yaml`,
commits `Deploy <tag> to <env>` (body: the digest) and pushes to `main`, with up to 5 retries on a
rejected push (two pipelines promoting at once). It refuses anything that isn't a `sha256:` digest
and does nothing if the environment already runs that digest. The GitOps repo's history is the
deployment log of every environment.

### 3.7 Reporting into Developer Hub

Tasks annotate their results (`task.results.type`: `roxctl-image-scan`, `roxctl-image-check`,
`roxctl-deployment-check`, `ec`, `external-link`) so the RHDH Tekton plugin shows the ACS findings,
the Conforma result and a link to the SBOM in TPA in the CI tab. The pipeline result
`ACS_IMAGE_SCAN_OUTPUT` holds the vulnerability summary.

## 4. Securing the supply chain

### 4.1 Overview of the controls

| Threat | Control | Where |
|---|---|---|
| Untrusted or impersonated source change | gitsign commit signatures, verified against the author's email (optional) | `verify-commit` |
| Code quality and security issues | SonarQube quality gate | `sonar-scan` |
| Vulnerable or non-compliant image | ACS image scan and build-time policy check | `acs-image-*` |
| Insecure deployment configuration | ACS deploy-time check of the rendered Deployment for the target environment | `acs-deployment-check` |
| Unknown content / license or CVE impact later | SBOM per build, signed and attached to the image, stored in TPA | `generate-sbom`, `upload-sbom-to-tpa` |
| Image tampered with or built outside the pipeline | Chains signs every image and writes SLSA provenance, keyless, logged in Rekor | Tekton Chains |
| Unsigned / unverified image reaching preprod or prod | Conforma verifies signature, provenance and policy for the Chains identity | `conforma-validate` |
| Tag moved after validation | Every environment runs `image@sha256:…`, written by the pipeline | `update-manifest`, app chart |
| Pipeline changed by the app team | Pipelines live in the platform-owned GitOps repo, no Pipelines as Code | `build/` |
| Credentials leaked via Git | All credentials come from Vault via External Secrets; no signing keys exist | `externalsecrets.yaml` |
| Manual changes in the cluster | Argo CD self-heal on all apps; changes only via Git | Argo CD |

### 4.2 Keyless signing with Tekton Chains

Chains (part of OpenShift Pipelines) watches TaskRuns and PipelineRuns in all namespaces. For every
TaskRun that reports an image (`IMAGE_URL`/`IMAGE_DIGEST`, e.g. `buildah`) it signs the image, and
it writes in-toto/SLSA provenance attestations for TaskRuns and PipelineRuns. Signature and
attestations are stored as OCI artifacts next to the image in Quay (`sha256-<digest>.sig` /
`.att`), and each signature is logged in Rekor.

**Keyless:** there is no signing key to create, store, rotate or leak. Chains requests a
short-lived certificate from Fulcio for its own ServiceAccount token:

| Setting (`TektonConfig.spec.chain`) | Value |
|---|---|
| `signers.x509.fulcio.enabled` | `true` |
| `signers.x509.fulcio.address` | `http://fulcio-server.trusted-artifact-signer.svc` |
| `signers.x509.fulcio.issuer` | `https://kubernetes.default.svc` |
| `signers.x509.fulcio.provider` / `identity.token.file` | `filesystem`, `/var/run/sigstore/cosign/oidc-token` (projected token, audience `sigstore`, mounted by the operator) |
| `signers.x509.tuf.mirror.url` | `http://tuf.trusted-artifact-signer.svc` |
| `transparency.enabled` / `transparency.url` | `true`, `http://rekor-server.trusted-artifact-signer.svc` |
| `artifacts.pipelinerun.enable-deep-inspection` | `true` (PipelineRun provenance includes the details of each task) |

Resulting signer identity, the one Conforma trusts:

```
certificate identity:  https://kubernetes.io/namespaces/openshift-pipelines/serviceaccounts/tekton-chains-controller
OIDC issuer:           https://kubernetes.default.svc
```

Set by the PostSync Job `tektonconfig-patch` (`platform/charts/openshift-pipelines`). Fulcio accepts
the token because the Securesign CR configures the cluster as a `kubernetes` OIDC issuer (see
[4.6](#46-trust-root-trusted-artifact-signer)). Chains needs registry credentials to push the
`.sig`/`.att`: it reads them from the `secrets` (not `imagePullSecrets`) of the TaskRun's
ServiceAccount, hence `link-quay-push-secret`.

### 4.3 Signed SBOM attestation

`generate-sbom` creates a CycloneDX 1.6 SBOM with the Red Hat build of syft (OS packages, Java
archives, license enrichment) and attaches it as a **signed in-toto attestation** (predicate type
`https://cyclonedx.org/bom`) with `cosign attest`, instead of the unsigned, deprecated
`cosign attach sbom`. It is keyless too: a projected token of the `pipeline` ServiceAccount
(audience `sigstore`, 10 min) gets a Fulcio certificate for

```
https://kubernetes.io/namespaces/<name>-dev/serviceaccounts/pipeline   (issuer https://kubernetes.default.svc)
```

The task then runs `cosign verify-attestation` for that identity and fails if it doesn't verify.
The same SBOM goes to TPA, where it can be searched and correlated with advisories across all apps.

### 4.4 Commit signing (optional)

With the template option **Verify commit signatures**, `verify-commit` runs right after the clone
in the push and tag pipelines:

- `gitsign initialize` against **our** TUF root (not the public Sigstore one),
- `gitsign verify --certificate-identity=<commit author email> --certificate-oidc-issuer=https://<keycloak>/realms/backstage HEAD`.

The developer signs with `gitsign`: the browser opens the Keycloak login (client
`trusted-artifact-signer`), Fulcio issues a certificate for the user's email, and the signature is
logged in Rekor. Unsigned commits and commits signed by someone other than their author fail. It
checks the commit that gets built (`HEAD` of the push, the tagged commit), not every commit of a
push. Since the scaffolder's initial commit is unsigned, the webhook job skips the automatic first
build in this mode.

### 4.5 Verification gate: Conforma

`conforma-validate` (Conforma CLI `registry.redhat.io/rhtas/ec-rhel9:0.9`) runs before **every**
promotion to preprod and prod:

```
ec sigstore initialize --mirror <TUF> --root <TUF>/root.json
ec validate image --image <registry>/parasol/<name>@sha256:… \
   --certificate-identity  https://kubernetes.io/namespaces/openshift-pipelines/serviceaccounts/tekton-chains-controller \
   --certificate-oidc-issuer https://kubernetes.default.svc \
   --rekor-url <Rekor> --policy /tmp/policy.yaml
```

It verifies that the image signature and the SLSA provenance attestation were made by the Chains
identity (not by anyone with access to Quay), are logged in Rekor, and pass the policy:

| Policy | Value |
|---|---|
| Source | `oci::quay.io/enterprise-contract/ec-release-policy:git-c4e8ea6f` (pinned) |
| Included | `@minimal` |
| Excluded | `base_image_registries.allowed_registries_provided`, `base_image_registries.base_image_info_found`, `cve.cve_results_found`, `provenance_materials.git_clone_task_found`, `sbom.found`, `slsa_source_correlated.attested_source_code_reference`, `slsa_source_correlated.source_code_reference_provided`, `slsa_source_version_controlled.materials_format_okay` |

The excluded rules look for data this pipeline doesn't record in the form the release policy
expects (base image info, CVE scan results, an SBOM and the git-clone task in the provenance,
source correlation). CVE and SBOM coverage comes from ACS and the signed SBOM attestation instead;
Conforma's job here is signature, provenance and the `@minimal` rules.

Timing guards in front of Conforma: `wait-for-signed-build` (PipelineRun is finished and
`chains.tekton.dev/signed=true`) and `wait-for-attestation` (the provenance verifies). If no
tag-promote run for the tag exists any more (pruned), `wait-for-signed-build` continues and the
signature check is left to `wait-for-attestation` and Conforma.

### 4.6 Trust root: Trusted Artifact Signer

One Securesign instance (`rhtas.redhat.com/v1`, namespace `trusted-artifact-signer`) provides a
private Sigstore: Fulcio (CA), Rekor (transparency log, with search index), Trillian (Rekor's
storage), CTlog, TSA and TUF (distributes the trust root). Fulcio accepts two OIDC issuers:

| Issuer | Type | Client ID / audience | Used by |
|---|---|---|---|
| `https://<keycloak>/realms/backstage` | `email` | `trusted-artifact-signer` | developers signing commits with gitsign |
| `https://kubernetes.default.svc` | `kubernetes` | `sigstore` | Tekton Chains, SBOM attestation (ServiceAccount identities) |

Every verifier (`cosign`, `ec`, `gitsign`) initializes from the TUF repository
`https://tuf-trusted-artifact-signer.<apps-domain>` and therefore trusts only this Fulcio CA and
Rekor key. Chains talks to the services in-cluster; tasks use the routes (trusted `*.apps`
certificate, TLS verified). The TSA is deployed but not used by the pipelines.

### 4.7 Scanning and policy: ACS and SonarQube

- **`roxctl image scan`** reports vulnerabilities (summary in RHDH); it doesn't fail the run.
- **`roxctl image check`** evaluates ACS build-time policies; enforced policies fail the run.
- **`roxctl deployment check`** evaluates deploy-time policies against the Deployment Argo CD
  *will* roll out: the task renders the app chart from the GitOps repo with the target
  environment's values and the new digest, in the context of cluster `local-cluster` and namespace
  `<name>-<env>`. It runs after the scan so Central knows the image and evaluates image criteria.
  The app chart states the `restricted-v2` settings (non-root, no privilege escalation, drop ALL,
  `RuntimeDefault` seccomp) and resource requests explicitly, because the check only sees the
  manifest.
- ACS pulls images from Quay through an image integration created by `quay-integration-job`.
- **SonarQube** quality gate `Parasol` (default gate): no coverage condition; fails on
  reliability/security/maintainability rating worse than A on new code, reliability/security
  rating worse than A overall, or any open issue (`violations > 0`).

Signing proves integrity and origin, not absence of vulnerabilities: that's what ACS and the SBOM
in TPA are for.

### 4.8 Deploy by digest, GitOps as the audit trail

- Environments run `image@sha256:…`; the tag is only the displayed version (`APP_VERSION`).
  dev runs the image that was scanned; preprod and prod the image that was scanned, signed and
  validated by Conforma.
- An environment without a digest runs 0 replicas (no pulls of unvalidated `latest`).
- `automountServiceAccountToken: false` on the app.
- Every deployment is a commit in the GitOps repo with the digest in the message; Argo CD
  (automated sync, prune, self-heal) reverts manual drift.

### 4.9 Demo shortcuts and known gaps

What a production setup would do differently; worth saying in customer conversations:

| Area | In this demo | Production |
|---|---|---|
| ACS policy | `Fixable Severity at least Important` is set to **inform** (`acs-policy-config` job), so fixable CVEs don't block the demo build | Enforce it at build time (and possibly deploy time) |
| Conforma | `@minimal` plus exclusions | A stricter rule collection, e.g. require the SBOM and source correlation once the attestation format allows |
| Pipeline credentials | Pipelines use the GitLab **root** token, the Quay admin's robot auth and the SonarQube admin from Vault | Per-app GitLab project/deploy tokens, per-org Quay robots, a Sonar analysis token |
| GitOps commits | Pushed by the pipeline as `root`, unsigned | Bot user with minimal rights; signed commits; protected branch |
| Promotion approval | Anyone who can push tags or create releases promotes | GitLab protected tags / releases restricted to maintainers |
| Webhooks | `enable_ssl_verification: false` on GitLab webhooks (token-authenticated) | Verify TLS |
| Vault | One Kubernetes-auth role (`rhdh-role`) with read on `*` for the ClusterSecretStore; auto-unseal keys on the Vault PVC | Per-team policies and SecretStores; KMS/HSM auto-unseal |
| Argo CD `rhdh-gitops` | Cluster-wide permissions, `default` AppProject, public GitOps repos | AppProjects per team restricting namespaces and repos |
| Users | One password for all demo users and admins | Individual credentials, SSO everywhere |
| Commit signing | Optional, off by default | On for all repos |

## 5. Components and key configuration

| Component | Role | Namespace | Key configuration |
|---|---|---|---|
| **OpenShift GitOps** | Installs the platform (app-of-apps) | `openshift-gitops` | Root Application with automated sync, prune, self-heal, 15 retries; sync waves 0–4; `RespectIgnoreDifferences` |
| **Argo CD `rhdh-gitops`** | Syncs the golden-path repos | `rhdh-gitops` | Dex with OpenShift login, `cluster-admins` → admin, default read-only; excludes TaskRun/PipelineRun from tracking; cluster-wide controller ClusterRole; webhook `/api/webhook` |
| **Red Hat Developer Hub** | Portal: templates, catalog, TechDocs, plugin tabs | `rhdh` | OIDC login against Keycloak (`preferredUsernameMatchingUserEntityName`); catalog from GitLab (5 min) and Keycloak users/groups (2 min); dynamic plugins: Kubernetes, Topology, Tekton, Argo CD (+ scaffolder action), GitLab (catalog, scaffolder, frontend), Quay, SonarQube; static external-access token = `rhdh/backend-secret` (used by the scripts) |
| **Keycloak** (Red Hat build) | Identity for RHDH, OpenShift, TPA, gitsign | `keycloak` (or `rhdh-keycloak`) | Realm `backstage`; users `dev1`, `dev2` (`developers`, `devteam1`), `pe1`, `pe2` (`platformengineers`, `rhdh`); clients `backstage`, `backstage-plugin`, `openshift`, `trusted-artifact-signer`, `tpa-frontend`, `tpa-cli`; host `sso.<apps-domain>` unless taken |
| **OpenShift OAuth** | Console login via Keycloak | `openshift-config` | OpenID provider `developers`; keeps the cluster's existing providers (`extraIdentityProviders`) |
| **GitLab** (CE, `quay.io/redhat-gpte`) | Source and GitOps repos, webhooks | `gitlab` | Local users with the common password; root PAT generated and stored in Vault (`gitlab/token`); groups `parasol`, `devteam1`, `rhdh` |
| **OpenShift Pipelines** | Runs the pipelines; Triggers; Chains | `openshift-pipelines` | Coschedule `pipelineruns`; Chains keyless via Fulcio, Rekor upload, deep inspection ([4.2](#42-keyless-signing-with-tekton-chains)) |
| **Trusted Artifact Signer** | Private Sigstore | `trusted-artifact-signer` | Securesign `v1`; Fulcio issuers Keycloak (email) + Kubernetes (SA); Rekor with search index; TUF root keys in Secret `tuf-root-keys` ([4.6](#46-trust-root-trusted-artifact-signer)) |
| **Advanced Cluster Security** | Image scan, build- and deploy-time policies | `stackrox` | Central + SecuredCluster `local-cluster`; API token job → Vault `acs/api-token`; Quay image integration; `Fixable Severity at least Important` set to inform; on releases without the `OLMConfig` option: admission policy `rhacs-require-cluster-privileges` and `IGNORE_UNSAFE_RBAC=true` |
| **Trusted Profile Analyzer** | SBOM repository and analysis | `trusted-profile-analyzer` | Chart 1.2.6 (Helm schema validation skipped for Helm 4); Postgres + NooBaa bucket; OIDC via Keycloak, pipeline uploads with client `tpa-cli` (client credentials) |
| **Conforma** | Policy verification before promotion | (pipeline task) | CLI image `rhtas/ec-rhel9:0.9`; pinned release policy, `@minimal` ([4.5](#45-verification-gate-conforma)) |
| **SonarQube** (community) | Static analysis, quality gate | `sonarqube` | Own Postgres; admin password from Vault; gate `Parasol` as default ([4.7](#47-scanning-and-policy-acs-and-sonarqube)); token in Vault for RHDH |
| **Quay** | Image registry for images, signatures, attestations | `quay-registry` | Operator-managed; NooBaa object storage; Clair scans for the RHDH Image Registry tab (pipelines gate on ACS); org `parasol`, push-to-create public repos (`CREATE_PRIVATE_REPO_ON_PUSH: false`); robot auth in Vault `quay/auth` |
| **Vault** | Secret store | `vault` | Single instance, KV v2 at `kv/`, Kubernetes auth role `rhdh-role` (read/list), auto-unseal CronJob; seeded by the setup jobs ([6](#6-secrets)) |
| **External Secrets Operator** (Red Hat) | Vault → Kubernetes Secrets | `external-secrets-operator`, `external-secrets` | ClusterSecretStore `vault-secret-store` (Kubernetes auth, `kv` v2); API `external-secrets.io/v1`; operator NetworkPolicies opened for egress to Vault :8200 |
| **CloudNativePG** (partner, not Red Hat supported) | PostgreSQL for golden path 1 | `openshift-operators` | Installed by `template-publisher`; one `Cluster` per database, `restricted-v2` SCC |
| **template-publisher** | Publishes the golden paths | `template-publisher` | Job per Git revision; replaces cluster placeholders; pushes to `rhdh/golden-path-templates` and `rhdh/platform-catalog` |
| **ODF / NooBaa** | S3 for Quay and TPA (`ObjectBucketClaim` on `openshift-storage.noobaa.io`, route `s3-openshift-storage`) | `openshift-storage` | Provided by the RHDP cluster. Without ODF (`odf.install`, set by `bootstrap.sh`): chart `odf` installs the ODF operator and a `StorageCluster` with `multiCloudGateway.reconcileStrategy: standalone` (NooBaa only, database on the default StorageClass) and a pv-pool BackingStore `noobaa-default-backing-store`, with `manualDefaultBackingStore` set on the NooBaa CR by a Job: otherwise NooBaa on AWS/Azure/GCP wants a cloud bucket via Cloud Credential Operator credentials, which sandboxes don't have |

### Images used by the pipeline tasks

| Purpose | Image |
|---|---|
| Build, Sonar | `registry.access.redhat.com/ubi9/openjdk-21:1.24` |
| Runtime base | `registry.access.redhat.com/ubi9/openjdk-21-runtime:1.24` |
| cosign | `registry.redhat.io/rhtas/cosign-rhel9:1.3.2` |
| Conforma | `registry.redhat.io/rhtas/ec-rhel9:0.9` |
| gitsign | `registry.redhat.io/rhtas/gitsign-rhel9:1.5.2` |
| syft (Technology Preview) | `registry.redhat.io/rh-syft-tech-preview/syft-rhel9:1.29.0` |
| roxctl | downloaded from Central per run (`roxctl-linux-<arch>`) |
| helm + git (ACS deployment check) | `registry.redhat.io/openshift-gitops-1/argocd-rhel9:v1.23.0` |
| oc, git, curl, jq | `registry.redhat.io/openshift4/ose-cli-rhel9:v4.22`, `ose-tools-rhel9:v4.22` |

## 6. Secrets

No credential is stored in Git. Setup jobs generate or derive credentials and write them to Vault
(`kv/secrets/...`); ExternalSecrets turn them into Kubernetes Secrets where needed.

| Vault path | Written by | Used by |
|---|---|---|
| `gitlab/token` | GitLab init job (root PAT) | Pipelines (clone, GitOps commits, webhooks), RHDH |
| `gitlab/root-password`, `common/password` | Vault setup | Admin logins |
| `quay/auth`, `quay/username`, `quay/password` | Quay config job | `quay-push-secret` (buildah, cosign, Chains), RHDH |
| `quay/token` | Quay config job (superuser OAuth token) | RHDH Quay plugin (proxy `/quay/api`, `GET` only; scan results need a token even for public repos) |
| `acs/api-token` | ACS API token job | `acs-api-token` (roxctl) |
| `sonarqube/admin-password`, `sonarqube/token` | Vault setup, SonarQube token job | `sonar-scan`, RHDH SonarQube plugin |
| `tpa/cli-client-secret` | Vault setup | `upload-sbom-to-tpa` |
| `parasol-insurance-secured/webhook-secret` | Vault setup | GitLab webhooks and the EventListener interceptor |
| `keycloak/*` | Vault setup | RHDH and OpenShift OIDC clients |
| `rhdh/backend-secret`, `rhdh/kubernetes-sa-token`, `rhdh/argocd-password` | Vault setup, RHDH prereqs job | RHDH |

There is **no signing key** anywhere: Chains and the SBOM attestation sign with short-lived Fulcio
certificates bound to ServiceAccount identities, developers with certificates bound to their
Keycloak login.

## 7. Maintaining the platform

The charts in `platform/` are forked from
[`ocp-app-platform-demo-helm`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-helm) tag
`v1.4.5` and [`…-developer-hub-config`](https://github.com/redhat-ads-tech/ocp-app-platform-demo-developer-hub-config)
(`3c0f874`), so upstream fixes can be carried over, and trimmed down to what the two golden paths
need (no Dev Spaces, Jira, Lightspeed/MCP, orchestrator, Serverless, AMQ Streams, Service Mesh or
Parasol Insurance app). Changes compared to upstream:

- **Root values:** only repo URL, revision, apps domain, API URL and one password; everything else
  is derived in `app-of-apps/templates/_helpers.tpl` ([2.1](#21-platform-installation)).
- **No internal registry images:** `openshift/cli` and `openshift/postgresql` are replaced with
  their `registry.redhat.io` equivalents, because the internal registry has no storage on many
  fresh clusters.
- **Red Hat products and images wherever there is one:** all operators come from `redhat-operators`
  (External Secrets: the Red Hat operator instead of the upstream Helm chart), jobs and pipeline
  steps use `ose-cli`, `ose-tools`, the OpenShift GitOps image (helm) or UBI, GitLab's Redis is
  `rhel9/redis-7`, and Developer Hub uses its bundled Tekton and Argo CD plugins. Exceptions,
  because Red Hat has no such product: GitLab and its Postgres (`quay.io/redhat-gpte`), SonarQube,
  CloudNativePG with its Postgres images (`ghcr.io`), the community Sonar/GitLab/Argo CD frontend
  plugins (`ghcr.io/redhat-developer`, as in Developer Hub's own defaults), and the Ansible setup
  jobs (`quay.io/agnosticd/ee-multicloud`).
- **External Secrets** runs behind the operator's deny-all NetworkPolicies; `ExternalSecretsConfig`
  opens egress to Vault (port 8200). ExternalSecrets use API `external-secrets.io/v1`.
- **Newer operators than upstream** (OCP 4.22):
  - Trusted Artifact Signer 1.5 needs the `v1` Securesign and no longer runs a `cli-server`, so the
    pipeline tasks use the `rhtas/cosign-rhel9`, `rhtas/ec-rhel9` and `syft` images
    ([5](#images-used-by-the-pipeline-tasks)).
  - ACS 5.0 serves only `roxctl-linux-<arch>`; the ACS tasks pick it with `uname -m`. It also
    refuses to deploy a SecuredCluster while OLM lets namespace admins create one
    ([RHSB-2026-022](https://access.redhat.com/security/vulnerabilities/RHSB-2026-022)).
    `bootstrap.sh` disables OLM role aggregation (`OLMConfig`) where the OpenShift release supports
    it (so `edit` no longer covers operator CRDs: the Quay setup jobs get their own Roles for
    `QuayRegistry` and NooBaa); otherwise the ACS chart applies the admission policy
    `rhacs-require-cluster-privileges` (KCS 7151037) and sets `IGNORE_UNSAFE_RBAC=true`.
  - OpenShift GitOps 1.23 ships Helm 4, which rejects the TPA chart's external schema `$ref`, so
    the TPA Application sets `helm.skipSchemaValidation`.
  - Tekton Chains in OpenShift Pipelines 1.25 only reads registry credentials from a
    ServiceAccount's `secrets`, not its `imagePullSecrets`, hence `link-quay-push-secret`
    ([4.2](#42-keyless-signing-with-tekton-chains)); otherwise attestation uploads fail with
    `UNAUTHORIZED` and Conforma times out.

**Cluster sizing** (measured with everything installed except Developer Hub):

| | CPU | Memory |
|---|---|---|
| Platform, requested | 16.4 | 48.6 GiB |
| Platform, actually used (idle) | 4.2 | 25.5 GiB |
| OpenShift + RHDP add-ons (ODF client, SSO Keycloak, cert-manager), requested | 13.0 | 42.5 GiB |
| Standalone Multicloud Object Gateway (only without ODF, `odf.install`), requested | 1.6 | 5.5 GiB |
| Standalone Multicloud Object Gateway, actually used (idle) | 0.3 | 1.5 GiB |

**Sizing on AWS** (measured on a fresh `aws` cluster, OpenShift 4.22, standalone Multicloud Object
Gateway, Developer Hub and two demo apps running, CPU in cores):

| | CPU | Memory |
|---|---|---|
| Everything not pinned to the control plane (platform, OpenShift's own workloads, demo apps), requested | 28.5 | 73 GiB |
| Per-node agents on every worker (OVN, DNS, ACS collector, …), requested | 0.4 | 3.2 GiB |
| Whole cluster, actually used (idle) | 6.6 | 80 GiB |

CPU requests decide the worker count. Allocatable after OpenShift's reservations: `m5a.2xlarge`
~7.5 CPU / 28 GiB, `m5a.4xlarge` 15.5 CPU / 58 GiB, `m5a.8xlarge` ~31.5 CPU / 120 GiB. With the
agents subtracted, 28.5 CPU need 6 × `m5a.2xlarge` (67 %), 3 × `m5a.4xlarge` (63 %) or 2 ×
`m5a.8xlarge` (46 %); memory stays around half or less. The rest is headroom for pipeline task pods
(they request almost nothing but use several GiB during Maven and image builds), Clair's initial
vulnerability load and more demo apps. The tested RHDP `aws` cluster also had a schedulable
control plane (3 × `m6a.4xlarge`); that adds headroom but isn't counted, since it isn't guaranteed.

Without ODF, the standalone Multicloud Object Gateway runs with lowered requests (chart `odf`: one
DB instance, one endpoint; ODF's defaults request 4.2 CPU / 17.5 GiB).

The biggest requesters are ACS (10.5 CPU / 20 GiB; Central DB alone 4 CPU / 8 GiB) and TPA
(16.5 GiB; server and importer 8 GiB each). Quay's Clair adds 4.5 CPU / 6 GiB requested (initial
vulnerability database load peaked at ~5 CPU / 11 GiB). Workers with 8 or 16 GiB don't fit single
pods, 2 × 32 GiB is too tight with Developer Hub and demo workloads, and with ~215 pods a single
node would be close to the 250 pods per node limit.

**Upgrading a cluster that ran the old keyed signing setup:** keyless Chains does not remove the
old key. Delete the Secret `signing-secrets` in `openshift-pipelines` and the TektonInstallerSet
`chain-secret-*` that owns it (the operator recreates both, the Secret empty), then delete
`kv/secrets/rhtas/cosign-private-key` and `cosign-public-key` in Vault.

## 8. Design decisions

- **Golden paths, owned by the platform team.** Both templates live in one Git repo the platform
  team versions; RHDH discovers them from GitLab. Developers get guardrails (sizes, versions,
  pipelines, environments) instead of tickets.
- **GitOps for everything.** The platform, every database and every app are Argo CD Applications
  synced from Git with self-heal. Promotions are Git commits.
- **CloudNativePG:** one simple `Cluster` resource, generates a Secret with `uri`/`jdbc-uri`, no
  license, built-in Argo CD health check. A certified partner operator, **not a Red Hat supported
  product**: say so in customer demos.
- **Single-instance databases, own namespace `<name>-db`, no approval.** The demo is about the
  portal, not HA.
- **One public GitLab repo per database**, synced by `rhdh-gitops` (bootstrap app → child app).
  Public because `rhdh-gitops` has no GitLab credentials.
- **Quarkus pipelines live in the dev namespace**, so exactly three namespaces exist per app.
  Promotions are commits to the GitOps repo (no merge request): the tag or release is the approval.
- **No Pipelines as Code.** The pipelines live in the platform-owned GitOps repo and a GitLab
  webhook starts them; pipeline definitions in the source repo would hand them to the app team.
