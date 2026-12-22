# TODO: improvements adopted from the TSSC workshop

Phases 1, 2 and 3 and keyless Chains signing (Phase 4) are done (tested on the demo cluster with app `p12test`, then again end to end on a
fresh cluster, 2026-12-22, app `p12verify`: bootstrap, all 18 Argo CD apps healthy, push / tag /
release pipelines green, Conforma 33/0, SBOM in Quay, dev/preprod/prod by the same digest).

Source: RHPDS workshop "Build secured dev workflows" (TSSC). Its pipelines, tasks and templates are in
the public repos
[`rhpds/build-secured-dev-workflows-sample-pipelines`](https://github.com/rhpds/build-secured-dev-workflows-sample-pipelines),
[`…-idp-configuration`](https://github.com/rhpds/build-secured-dev-workflows-idp-configuration) (template `quarkus-stssc-template`),
[`…-idp-gitops`](https://github.com/rhpds/build-secured-dev-workflows-idp-gitops) and the guide in
[`…-showroom`](https://github.com/rhpds/build-secured-dev-workflows-showroom).

Not adopted (ours is already better or it doesn't fit): their Conforma policy (illustrative only),
TPA with filesystem storage, guest auth in RHDH, tech radar, multi-source security viewer plugin,
Dev Spaces.

## Phase 1: quick wins, low risk

- [x] **Red Hat images instead of tool downloads at run time**
  - [x] `templates/quarkus-app/gitops/build/task-conforma-validate.yaml`: replace the `curl` of `ec`
        from GitHub with `registry.redhat.io/rhtas/ec-rhel9:<tag>` (workshop: `verify-enterprise-contract.yaml`)
  - [x] `templates/quarkus-app/gitops/build/task-generate-sbom.yaml`: replace `curl get.anchore.io | sh`
        with `registry.redhat.io/rh-syft-tech-preview/syft-rhel9:<tag>` (workshop: `buildah-rhtap.yaml`, step `generate-sboms`)
  - [x] Pick tags that match RHTAS 1.5 (`skopeo list-tags docker://registry.redhat.io/rhtas/ec-rhel9`),
        pin them; check the `ec` CLI flags still match (`--public-key`, `--rekor-url`, `--output`)
  - [x] README: syft image is **tech preview**
- [x] **ACS deployment check**
  - [x] New task `task-acs-deployment-check.yaml`: `helm template app/ -f app/values/values-<env>.yaml --set-string image.digest=… --show-only templates/deployment.yaml`, then `roxctl deployment check --file`
        (workshop: `acs-deploy-check.yaml`; reuse roxctl download and token handling from `task-acs-image-check.yaml`)
  - [x] Add to `pipeline-push.yaml` and `pipeline-tag-promote.yaml`; set the
        `task.results.*` annotations so the RHDH CI tab shows the result like the other ACS tasks
- [x] **Attach the SBOM to the image in Quay**
  - [x] `task-generate-sbom.yaml` (or a new step): `cosign attach sbom --sbom <file> --type cyclonedx <image@digest>`
        with `quay-push-secret`; keep scanning only the image (a Quarkus fast-jar image already contains the Maven jars)
  - [x] Check it in Quay and with `cosign download sbom`; make sure Conforma still passes
- [x] Verify: `./scripts/test-app.sh`, `promote-app.sh` (tag + release), all pipelines green, CI tab shows the new results

## Phase 2: dev via GitOps with an image digest

- [x] `pipeline-push.yaml`: replace `rollout-restart` with `update-manifest`, writing `image.digest`
      (from the buildah `IMAGE_DIGEST` result) to `app/values/values-dev.yaml`
- [x] `task-update-manifest.yaml`: support setting the digest (next to the tag)
- [x] `app/templates/deployment.yaml`: use `image@digest` when `image.digest` is set and the tag otherwise;
      `imagePullPolicy: IfNotPresent` (an image without a tag would default to `Always`); keep showing the version (tag) in the app
- [x] `values-dev.yaml`: drop the `:latest` comment; initial state 0 replicas until the first push pipeline commits a digest
- [x] Tag and release promotion: also write the digest they already resolve (`task-resolve-image-digest.yaml`) to `values-preprod/prod.yaml`
- [x] Delete `task-rollout-restart.yaml` and its RBAC if nothing uses it anymore
- [x] Update README (scripts needed no change) (demo script, trusted supply chain table) and `templates/quarkus-app/source/docs/index.md`
- [x] Verify: a push creates a GitOps commit, Argo CD rolls out dev by digest; preprod and prod run the digest of the tag build that Conforma checked

### Follow-ups from the fresh-cluster test

- [x] ACS deployment check: evaluate the Deployment in its real namespace (`metadata.namespace:
      {{ .Release.Namespace }}` + `helm template --namespace <name>-<env>`; roxctl's
      `--namespace` only adds context and still reports `default`), `--cluster local-cluster`
      for that context, and run it after `acs-image-scan` so image policies are evaluated on
      every run (the first run on a cold scanner missed them)
- [x] `app/templates/deployment.yaml`: `automountServiceAccountToken: false` and a restricted
      `securityContext` (fixes the two MEDIUM deploy-time violations)
- [x] Signed SBOM attestation instead of the deprecated `cosign attach sbom`: `cosign attest --type
      cyclonedx`, keyless with the pipeline ServiceAccount: Fulcio issuer `https://kubernetes.default.svc`
      (`type: kubernetes`, client ID `sigstore`) + projected token (audience `sigstore`) in
      `task-generate-sbom.yaml`; identity `https://kubernetes.io/namespaces/<name>-dev/serviceaccounts/pipeline`.
      No Keycloak, no token refresher. Tested with app `p3att`: attestation in Rekor and verified,
      Conforma still 33/0/0 (it only uses the attestations its key verifies), preprod and prod OK;
      README and app docs show `cosign verify-attestation --type cyclonedx`
- [x] Base image `ubi9/openjdk-21-runtime` and the Maven/Sonar builder `ubi9/openjdk-21` 1.20 → 1.24
      (floating minor tag, pulled fresh by every build). Image scan IMPORTANT 132 → 83, MODERATE
      493 → 357. The HIGH "Fixable Severity at least Important" stays until the next base image
      refresh (`sqlite-libs`, `shadow-utils` fixed after 1.24-7 was built); the package-manager
      policy stays (LOW)

## Phase 3: commit signing (gitsign) as an optional golden-path feature

Done, tested 2026-12-22 with app `p3sig` (`VERIFY_COMMITS=true ./scripts/test-app.sh`).

- [x] Keycloak: public client `trusted-artifact-signer` in realm `backstage` was already there
      (direct access grants, redirect `*`, users `<id>@rhdemo.com` with verified email)
- [x] RHTAS: Fulcio `oidcIssuers` already had the realm, built from the Keycloak host helper
      (so `rhdh-sso.<apps>` works too)
- [x] New task `task-verify-commit.yaml` (`verify-commit-secured`): `gitsign initialize` against our TUF
      (no cosign needed), then `gitsign verify --certificate-identity=<author email of HEAD>
      --certificate-oidc-issuer=<realm URL> HEAD`. gitsign comes from `rhtas/gitsign-rhel9:1.5.2`
      (binary `gitsign_cli_linux`; the image has no git, so it is copied into a step with the
      `pipelines-git-init` image). The author email comes from the commit itself, not the webhook payload
- [x] Template parameter `verifyCommits` (default off): `verify-commit` after the clone in the push
      **and** tag pipelines; no automatic first build (the scaffolder's commit is unsigned);
      "What happens next" and the app's Docs tab explain the setup; `VERIFY_COMMITS=true` for `test-app.sh`
- [x] README + app docs: laptop setup. Simpler than planned: the RHTAS 1.5 TUF repo has a signing
      config (Fulcio, Rekor, OIDC URLs), so `gitsign initialize --mirror/--root` plus git config
      (`gpg.format x509`, `gpg.x509.program gitsign`, `commit.gpgsign true`, `gitsign.clientID`)
      is enough, no `GITSIGN_*` variables
- [x] Verify: unsigned commit fails ("no gpgsig"), commit with author dev2 signed by dev1 fails
      (identity mismatch), signed commit passes (Rekor index in the log) and deploys dev; tag on the
      signed commit passes, Conforma, preprod by digest
- Limitation: only the built commit is checked, not every commit of a push

## Phase 4: optional, larger changes (decide separately)

- [x] **Keyless Chains signing**, done 2026-12-22, tested with app `p4kl`. Simpler than planned: no Keycloak
      client and no token refresher. The operator already mounts a projected ServiceAccount token
      (audience `sigstore`, rotated by the kubelet) at `/var/run/sigstore/cosign/oidc-token` in the
      Chains controller, and Fulcio accepts it via the `kubernetes` issuer added for the SBOM attestation
  - [x] TektonConfig chain (`tektonconfig-patch-job.yaml`): `signers.x509.fulcio.enabled: true` (a bool
        in TektonConfig), `fulcio.address/issuer/provider: filesystem`, `identity.token.file`,
        `tuf.mirror.url` (internal services). Chains reloads the config without a restart
  - [x] Identity `https://kubernetes.io/namespaces/openshift-pipelines/serviceaccounts/tekton-chains-controller`,
        issuer `https://kubernetes.default.svc`; Conforma and `task-wait-for-attestation.yaml` use
        `--certificate-identity` / `--certificate-oidc-issuer` (params `SIGNER_IDENTITY`, `SIGNER_OIDC_ISSUER`)
  - [x] Removed `platform/charts/tekton-chains-config`, the cosign keygen job and the template's
        `cosign-public-key` ExternalSecret. On an existing cluster the old key stays in Vault and in
        `openshift-pipelines/signing-secrets`, unused
  - [x] Test: push, tag → validate (Conforma 33/0/0, signatures with the Chains Fulcio certificate),
        release → prod 2/2, all by the same digest
  - Risk: signing now depends on Fulcio being up (it already did for Rekor). Diagnose with the
    Chains controller log and the `chains.tekton.dev/signed` annotation on the TaskRun
- [ ] **Pipelines as Code instead of EventListener and triggers**
  - [ ] `.tekton/on-push.yaml`, `on-tag.yaml`, `on-release.yaml` in the source repo, `Repository` CR in the
        dev namespace; pipelines and tasks fetched remotely from the platform repo
        (`pipelinesascode.tekton.dev/pipeline` / `task-N` annotations)
  - [ ] Removes `event-listener.yaml`, `triggers.yaml`, `job-webhooks.yaml` (PaC creates the webhook)
  - [ ] Benefit: pipeline status on GitLab commits and merge requests
  - [ ] Cost: big change to the template, scripts, docs and demo flow; pipelines move from the GitOps repo
        to the source repo, which goes against the "pipelines owned by the platform team" design decision
