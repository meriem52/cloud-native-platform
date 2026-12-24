# ADR 0015 — Chaîne d'approvisionnement logicielle : scans, SBOM, signatures et provenance

- Statut : accepté
- Date : 2026-12-24

## Contexte

Les images des services sont construites par GitHub Actions et déployées par Argo CD. Rien ne prouvait
jusqu'ici qu'une image en cluster vient bien de ce dépôt et de ce workflow, ni de quoi elle est faite. Les
workflows eux-mêmes référençaient les actions par tag, qu'un tiers peut déplacer.

## Décision

- **Scans Trivy** (binaire installé avec vérification de somme, pas d'action tierce) :
  - chaque image construite en PR : vulnérabilités et secrets, rapport SARIF dans l'onglet *Security*,
    échec sur une vulnérabilité HIGH ou CRITICAL **corrigeable** ;
  - le dépôt (`security.yml`, PR, `main` et chaque semaine) : erreurs de configuration Terraform, Helm,
    Kubernetes et Dockerfile (échec sur HIGH/CRITICAL), dépendances vulnérables et secrets.
  - Exceptions dans `.trivyignore.yaml`, chacune justifiée et datée.
- **Signature Cosign keyless** des images publiées (`main` et tags de release) : certificat éphémère émis par
  Fulcio pour l'identité OIDC du workflow, inscrit dans le journal de transparence Rekor. Aucune clé à garder.
- **SBOM CycloneDX** généré par Syft depuis l'image publiée, attaché comme **attestation signée**
  (`cosign attest --type cyclonedx`) et conservé en artefact du workflow. BuildKit ajoute aussi son SBOM et sa
  provenance (`sbom: true`, `provenance: mode=max`).
- **Provenance SLSA niveau 3** par le générateur officiel `slsa-github-generator` (workflow réutilisable isolé
  du build) : attestation signée liant le digest de l'image au commit, au workflow et à ses paramètres.
- **Workflows durcis** : permissions `contents: read` au niveau du workflow, élargies job par job ; toutes les
  actions épinglées par SHA de commit (le tag en commentaire), sauf le générateur SLSA qui exige une référence
  par tag ; outils en ligne de commande téléchargés à version fixe.
- **Dependabot** : PR hebdomadaires groupées pour les actions, modules Go, paquets Python, images de base et
  providers Terraform, au format Conventional Commits.
- **OpenSSF Scorecard** chaque semaine et sur `main` : score public et SARIF dans l'onglet *Security*.
- L'admission en cluster (refus des images non signées) est traitée par les politiques Kyverno (J41).

## Alternatives écartées

- **Clés Cosign gérées** (KMS) : une clé à protéger et à faire tourner ; le keyless lie la signature à
  l'identité du workflow, ce que l'on veut vérifier.
- **`aquasecurity/trivy-action`** : une action composite de plus dans la chaîne de confiance ; le binaire
  vérifié par somme suffit.
- **Renovate** : plus riche (versions des charts dans `addon.yaml`), mais demande une application installée ;
  Dependabot est natif. Les versions des charts restent mises à jour à la main, contrôlées par la CI.

## Conséquences

- Une image se vérifie avec `cosign verify` et `slsa-verifier` (voir [supply-chain.md](../security/supply-chain.md)).
- Une PR peut échouer à cause d'une CVE publiée dans une image de base : corriger l'image de base (Dependabot)
  ou, si aucun correctif n'existe, documenter l'exception.
- Les signatures et attestations ne sont produites qu'à la publication : elles ne peuvent pas être testées en PR.
