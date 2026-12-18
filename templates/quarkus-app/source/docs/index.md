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
SBOM attached (`cosign download sbom <image>@<digest>`). All environments run the image by digest, i.e. exactly
the image the pipeline scanned, signed and validated.
Deployment manifests: [`${{ values.gitlabGroup }}/${{ values.name }}-gitops`](https://${{ values.gitlab_host }}/${{ values.gitlabGroup }}/${{ values.name }}-gitops).

```bash
git tag v1.0.0 && git push origin v1.0.0           # -> preprod
# GitLab: Deploy -> Releases -> New release -> tag v1.0.0   # -> prod
```
