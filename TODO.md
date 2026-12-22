# TODO: improvements adopted from the TSSC workshop

Phases 1 and 2 are done (tested on the demo cluster with app `p12test`, then again end to end on a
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
- [ ] `cosign attach sbom` is deprecated (cosign warns on every run): switch to a signed SBOM
      attestation (`cosign attest --type cyclonedx`), ideally with Phase 4 keyless signing
- [ ] Remaining deploy-time violations come from the base image `ubi9/openjdk-21-runtime:1.20`
      (HIGH: fixable CVEs; LOW: `microdnf`/`rpm` in the image): bump to the latest tag; the
      package-manager policy stays (LOW)

## Phase 3: commit signing (gitsign) as an optional golden-path feature

- [ ] Keycloak (`platform/charts/keycloak`): public client `trusted-artifact-signer` in the demo realm
      (direct access grants, redirect `urn:ietf:wg:oauth:2.0:oob` and `http://localhost/*`), users with verified email
- [ ] RHTAS (`platform/charts/rhtas/trusted-artifact-signer/templates/securesignCR.yaml`): add the demo
      realm to Fulcio `oidcIssuers` (`type: email`, `issuer` = public URL, `issuerURL` = reachable URL)
- [ ] New task `task-verify-commit.yaml`: `cosign initialize` against our TUF, then
      `gitsign verify --certificate-identity=<commit author email> --certificate-oidc-issuer=<realm URL> HEAD`
      (workshop: `verify-commit.yaml`; take gitsign from an image instead of downloading it from the cli-server)
- [ ] Template `templates/quarkus-app/template.yaml`: parameter `verifyCommits` (default off); when on,
      the push pipeline runs `verify-commit` right after the clone; check where the author email comes
      from with our triggers (`body.commits[0].author.email` in the GitLab push payload)
- [ ] README: laptop setup for `dev1` (`gitsign` install, `git config gpg.format x509`,
      `gpg.x509.program gitsign`, `commit.gpgsign true`, `GITSIGN_FULCIO_URL` / `GITSIGN_REKOR_URL` / `GITSIGN_OIDC_ISSUER` / `GITSIGN_OIDC_CLIENT_ID`)
      and a demo step: an unsigned commit fails the pipeline, a signed one passes and shows up in Rekor
- [ ] Verify: a signed commit passes, an unsigned or wrongly signed commit fails `verify-commit`

## Phase 4: optional, larger changes (decide separately)

- [ ] **Keyless Chains signing** (best done together with Phase 3: both need Fulcio and Keycloak)
  - [ ] Keycloak: confidential client with a service account and a verified email
        (workshop: realm `tas-chains`, `trusted-artifact-signer@demo.redhat.com`); add it as a Fulcio issuer
  - [ ] Token refresher Deployment in `openshift-pipelines` that writes a client_credentials token
        to Secret `oidc-token` every 2 min (Keycloak tokens expire after ~5 min)
  - [ ] TektonConfig chain (`platform/charts/openshift-pipelines/templates/tektonconfig-patch-job.yaml`):
        `artifacts.oci.signer: x509`, `artifacts.taskrun.signer: x509`,
        `signers.x509.fulcio.enabled: true`, `signers.x509.fulcio.address`, `signers.x509.identity.token.file`, `transparency.url`
  - [ ] Conforma and `task-wait-for-attestation.yaml`: `--certificate-identity` / `--certificate-oidc-issuer`
        instead of `--public-key`
  - [ ] Remove `platform/charts/tekton-chains-config` (`signing-secrets` patch job), the cosign keygen
        job and the Vault entries for the cosign key, if nothing else uses them
  - [ ] Risk: signing depends on Keycloak and the refresher being up; document how to diagnose failures
- [ ] **Pipelines as Code instead of EventListener and triggers**
  - [ ] `.tekton/on-push.yaml`, `on-tag.yaml`, `on-release.yaml` in the source repo, `Repository` CR in the
        dev namespace; pipelines and tasks fetched remotely from the platform repo
        (`pipelinesascode.tekton.dev/pipeline` / `task-N` annotations)
  - [ ] Removes `event-listener.yaml`, `triggers.yaml`, `job-webhooks.yaml` (PaC creates the webhook)
  - [ ] Benefit: pipeline status on GitLab commits and merge requests
  - [ ] Cost: big change to the template, scripts, docs and demo flow; pipelines move from the GitOps repo
        to the source repo, which goes against the "pipelines owned by the platform team" design decision
