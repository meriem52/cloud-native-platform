# ADR 0002 — Conventional Commits et releases automatisées

- Statut : accepté
- Date : 2026-12-13

## Contexte

Le monorepo contiendra plusieurs services versionnés indépendamment. Les versions et les notes de version
doivent être produites sans effort manuel et refléter fidèlement les changements.

## Décision

- Tous les commits suivent [Conventional Commits](https://www.conventionalcommits.org/), vérifiés en CI
  par commitlint (`commitlint.config.mjs`). Les scopes autorisés correspondent aux composants du dépôt.
- [release-please](https://github.com/googleapis/release-please) maintient une PR de release par
  composant déclaré dans `release-please-config.json` : chaque service ajouté au dépôt y est enregistré
  avec son propre tag (`orders-v1.2.0`, …) et son CHANGELOG.
- La fusion de la PR de release crée le tag et la release GitHub ; le tag déclenche la publication des
  images (phase P2).

## Conséquences

- Le type de commit détermine l'incrément SemVer (`feat` → mineur, `fix` → patch, `!` → majeur).
- Un commit mal formé bloque la PR, ce qui garde l'historique exploitable.
