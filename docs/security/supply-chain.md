# Chaîne d'approvisionnement : vérifier une image

Chaque image publiée sur GHCR (`ghcr.io/meriem52/shopflow-<service>`) porte une signature Cosign keyless,
un SBOM CycloneDX attesté et une provenance SLSA niveau 3. Décisions : [ADR 0015](../adr/0015-chaine-d-approvisionnement.md).

## Signature

```bash
IMAGE=ghcr.io/meriem52/shopflow-orders@sha256:<digest>
cosign verify "$IMAGE" \
  --certificate-identity-regexp '^https://github.com/meriem52/cloud-native-platform/\.github/workflows/container-images\.yml@refs/(heads/main|tags/.+)$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

Le certificat de signature indique le commit (`githubWorkflowSha`) et le déclencheur : une image signée par un
autre dépôt, une autre branche ou un autre workflow est refusée.

## SBOM

```bash
cosign verify-attestation "$IMAGE" --type cyclonedx \
  --certificate-identity-regexp '^https://github.com/meriem52/cloud-native-platform/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  | jq -r '.payload | @base64d | fromjson | .predicate.components[] | "\(.name) \(.version)"' | head
```

Le même SBOM est disponible en artefact `sbom-<service>` de chaque exécution du workflow *Container images*.

## Provenance SLSA

```bash
slsa-verifier verify-image "$IMAGE" \
  --source-uri github.com/meriem52/cloud-native-platform \
  --source-branch main
```

## Scans

| Où | Quoi | Bloquant |
| --- | --- | --- |
| *Container images*, chaque PR | vulnérabilités et secrets de chaque image | HIGH/CRITICAL corrigeable |
| *Security scans*, PR, `main`, lundi | IaC (Terraform, Helm, Kubernetes, Dockerfile), dépendances, secrets | IaC HIGH/CRITICAL |
| *Repo hygiene*, chaque PR | secrets dans tout l'historique (gitleaks) | oui |
| *OpenSSF Scorecard*, `main`, lundi | pratiques du dépôt | non (score public) |

Résultats : onglet *Security* → *Code scanning*, filtrés par catégorie (`trivy-image-<service>`, `trivy-config`,
`trivy-fs`, `scorecard`).

## Exceptions

`.trivyignore.yaml` : une entrée par CVE ou contrôle, avec `statement` (justification) et `expired_at`.
Une exception expirée fait de nouveau échouer la CI.
