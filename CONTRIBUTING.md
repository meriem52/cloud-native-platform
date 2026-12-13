# Conventions du dépôt

- Langue de la documentation : français. Code, identifiants et messages de log : anglais.
- La feuille de route est `ROADMAP.md`. Un incrément = une ligne `J..`. On livre le premier incrément non
  coché, entièrement (code, tests, CI, doc), puis on coche sa case dans le même commit.
- Messages de commit : Conventional Commits (`feat(orders): ...`, `ci: ...`, `docs: ...`, `chore: ...`),
  suivis d'une ligne `Roadmap: Jxx`.
- Jamais de commit vide ou artificiel. Si un incrément est trop gros pour une journée, livrer une partie
  cohérente et fonctionnelle, et découper la ligne restante dans `ROADMAP.md`.
- Avant de pousser : `make lint` (pre-commit) et les tests du service touché doivent passer.
- Toute décision structurante ajoute un ADR dans `docs/adr/` et une ligne dans `docs/adr/README.md`.
- Images de conteneurs : non-root, distroless ou slim, tags épinglés. Actions GitHub : `permissions`
  minimales explicites.
- Aucun secret dans le dépôt : variables d'exemple dans `.env.example`, secrets réels via External Secrets.
- Scopes de commit autorisés : voir `commitlint.config.mjs`. Un nouveau service ajoute son scope et son
  entrée dans `release-please-config.json`.
- CI : `.github/workflows/services.yml` détecte les services modifiés et appelle les workflows
  réutilisables `_go-service.yml` / `_python-service.yml`. Un nouveau service s'ajoute dans le filtre
  `dorny/paths-filter` et dans la liste de son langage ; `services-ok` est le check à rendre obligatoire.
