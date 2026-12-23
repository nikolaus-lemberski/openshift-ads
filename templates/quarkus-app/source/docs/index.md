# ${{ values.name }}

${{ values.description }}

## Endpoints

| Path | |
|---|---|
| `/` | Shows environment and version |
| `/api/hello?name=you` | Greeting (text) |
| `/api/info` | Application, version, environment (JSON) |
| `/q/swagger-ui` | OpenAPI UI |
| `/q/health` | Health probes |

## Delivery flow

| Git event | Pipeline (namespace `${{ values.name }}-dev`) | Result |
|---|---|---|
| Push to `main` | `${{ values.name }}-push`: build, test, SonarQube, image `:latest`, ACS image scan + image check + deployment check, SBOM to Quay and TPA, commit the image digest to `app/values/values-dev.yaml` | Argo CD deploys to **`${{ values.name }}-dev`** |
| Push a tag, e.g. `v1.0.0` | `${{ values.name }}-tag-promote`: build image `:v1.0.0`, ACS, SBOM; then `${{ values.name }}-validate`: signature/attestation + Conforma, commit tag and digest to `app/values/values-preprod.yaml` | Argo CD deploys to **`${{ values.name }}-preprod`** |
| Create a GitLab release for a tag | `${{ values.name }}-release-promote`: wait for the signed image of that tag, Conforma, commit tag and digest to `app/values/values-prod.yaml` | Argo CD deploys to **`${{ values.name }}-prod`** |

Images: `${{ values.image_host }}/${{ values.image_organization }}/${{ values.name }}` (Image Registry tab), each with its
SBOM as a signed attestation. All environments run the image by digest: dev the image the push
pipeline scanned, preprod and prod the signed image that passed Conforma.

API: Quarkus generates the OpenAPI document from the code (`/q/openapi`, Swagger UI at
`/q/swagger-ui`). The catalog API `${{ values.name }}-api` (API tab) reads it from the dev
environment, so it shows what is deployed there. Its "Try it out" lets you pick dev, preprod or
prod (`quarkus.smallrye-openapi.servers`); the app allows CORS from Developer Hub only.

Base images float on the minor tag (`ubi9/openjdk-21:1.24` for the build,
`ubi9/openjdk-21-runtime:1.24` in the `Containerfile`), so every build picks up Red Hat's CVE
fixes without a template change. Two builds of the same commit can therefore differ and show
different ACS results. Promotion does not rebuild: prod runs the exact image the tag build
produced. Pin a full tag (`1.24-<build>`) only if a rebuild must be identical.
Deployment manifests: [`${{ values.gitlabGroup }}/${{ values.name }}-gitops`](https://${{ values.gitlab_host }}/${{ values.gitlabGroup }}/${{ values.name }}-gitops).

Check the signature (Tekton Chains, keyless) and get the SBOM of an image:

```bash
cosign initialize --mirror=https://tuf-trusted-artifact-signer.${{ values.cluster_subdomain }} \
  --root=https://tuf-trusted-artifact-signer.${{ values.cluster_subdomain }}/root.json   # once
cosign verify \
  --certificate-identity https://kubernetes.io/namespaces/openshift-pipelines/serviceaccounts/tekton-chains-controller \
  --certificate-oidc-issuer https://kubernetes.default.svc \
  ${{ values.image_host }}/${{ values.image_organization }}/${{ values.name }}@<digest>
cosign verify-attestation --type cyclonedx \
  --certificate-identity https://kubernetes.io/namespaces/${{ values.namespace }}/serviceaccounts/pipeline \
  --certificate-oidc-issuer https://kubernetes.default.svc \
  ${{ values.image_host }}/${{ values.image_organization }}/${{ values.name }}@<digest> \
  | jq -r .payload | base64 -d | jq .predicate > sbom.json
```

```bash
git tag v1.0.0 && git push origin v1.0.0           # -> preprod
# GitLab: Deploy -> Releases -> New release -> tag v1.0.0   # -> prod
```
{%- if values.verifyCommits %}

## Commit signing (gitsign)

The push and tag pipelines start with `verify-commit`: only commits signed with
[gitsign](https://docs.sigstore.dev/cosign/signing/gitsign/) by their author get built. Signing is
keyless: gitsign opens the Keycloak login in the browser, Fulcio issues a short-lived certificate for
your email and the signature is logged in Rekor (Red Hat Trusted Artifact Signer on this cluster).

One-time setup on your laptop:

1. Download `gitsign` from the OpenShift console (**?** → **Command line tools** → Red Hat Trusted
   Artifact Signer) and put it on your `PATH`.
2. Trust this cluster's Sigstore instance (writes `~/.sigstore`; the TUF repository also tells gitsign
   where Fulcio, Rekor and Keycloak are):

    ```bash
    gitsign initialize --mirror=https://tuf-trusted-artifact-signer.${{ values.cluster_subdomain }} \
      --root=https://tuf-trusted-artifact-signer.${{ values.cluster_subdomain }}/root.json
    ```

3. In your clone of this repository:

    ```bash
    git config user.email <your Keycloak email>     # e.g. dev1@rhdemo.com - must match the login
    git config commit.gpgsign true
    git config gpg.format x509
    git config gpg.x509.program gitsign
    git config gitsign.clientID trusted-artifact-signer
    ```

Then commit and push as usual; log in as yourself when the browser opens. Check a commit locally with
`gitsign verify --certificate-identity=<email> --certificate-oidc-issuer=https://${{ values.keycloak_host }}/realms/backstage HEAD`.
An unsigned commit, or one signed by someone other than its author, fails `verify-commit` and is not built.
{%- endif %}
