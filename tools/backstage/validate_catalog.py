"""Validation du catalogue Backstage du dépôt (ADR 0026), sans instance Backstage.

Charge catalog-info.yaml et les cibles de sa Location (et d'éventuels fichiers --extra), puis vérifie :
la forme de chaque entité (apiVersion, kind, nom, champs requis), l'unicité des références, la
résolution de chaque relation (owner, system, domain, API fournies et consommées, dépendances), les
annotations attendues sur les composants, l'existence des fichiers référencés ($text, TechDocs).
Code de sortie 1 et liste des erreurs si le catalogue est incohérent.
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

NAME = re.compile(r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$")
REQUIRED_SPEC = {
    "Component": ["type", "lifecycle", "owner"],
    "API": ["type", "lifecycle", "owner", "definition"],
    "Resource": ["type", "owner"],
    "System": ["owner"],
    "Domain": ["owner"],
    "Group": ["type"],
    "Location": ["targets"],
    "Template": ["owner", "type", "steps"],
}
API_VERSIONS = {"Template": "scaffolder.backstage.io/v1beta3"}
COMPONENT_ANNOTATIONS = (
    "github.com/project-slug",
    "backstage.io/techdocs-ref",
    "backstage.io/kubernetes-label-selector",
    "argocd/app-selector",
)
# Relation -> genre d'entité visé par défaut quand la référence n'en précise pas.
RELATIONS = {
    "owner": "group",
    "system": "system",
    "domain": "domain",
    "providesApis": "api",
    "consumesApis": "api",
    "dependsOn": "component",
}


@dataclass
class Entity:
    kind: str
    name: str
    doc: dict[str, Any]
    source: Path

    @property
    def ref(self) -> str:
        return f"{self.kind.lower()}:{self.name}"


@dataclass
class Catalog:
    entities: list[Entity] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)

    def load(self, path: Path) -> None:
        if not path.is_file():
            self.errors.append(f"{path}: fichier introuvable")
            return
        for doc in yaml.safe_load_all(path.read_text(encoding="utf-8")):
            if doc is None:
                continue
            kind = doc.get("kind", "")
            name = (doc.get("metadata") or {}).get("name", "")
            entity = Entity(kind, name, doc, path)
            self.check_shape(entity)
            self.entities.append(entity)
            if kind == "Location":
                for target in (doc.get("spec") or {}).get("targets", []):
                    self.load((path.parent / target).resolve())

    def check_shape(self, e: Entity) -> None:
        where = f"{e.source}: {e.kind or '?'} {e.name or '?'}"
        expected_api = API_VERSIONS.get(e.kind, "backstage.io/v1alpha1")
        if e.doc.get("apiVersion") != expected_api:
            self.errors.append(f"{where}: apiVersion attendue {expected_api}")
        if e.kind not in REQUIRED_SPEC:
            self.errors.append(f"{where}: kind inconnu")
            return
        if not NAME.match(e.name):
            self.errors.append(f"{where}: nom invalide")
        spec = e.doc.get("spec") or {}
        for key in REQUIRED_SPEC[e.kind]:
            if key not in spec:
                self.errors.append(f"{where}: spec.{key} manquant")
        if e.kind == "Component":
            annotations = (e.doc.get("metadata") or {}).get("annotations") or {}
            for key in COMPONENT_ANNOTATIONS:
                if key not in annotations:
                    self.errors.append(f"{where}: annotation {key} manquante")
            techdocs = str(annotations.get("backstage.io/techdocs-ref", ""))
            if (
                techdocs.startswith("dir:")
                and not (e.source.parent / techdocs[4:] / "mkdocs.yml").is_file()
            ):
                self.errors.append(f"{where}: TechDocs sans mkdocs.yml ({techdocs})")
        definition = spec.get("definition")
        if (
            isinstance(definition, dict)
            and "$text" in definition
            and not (e.source.parent / definition["$text"]).is_file()
        ):
            self.errors.append(f"{where}: définition {definition['$text']} introuvable")

    def check_relations(self) -> None:
        refs: dict[str, Entity] = {}
        for e in self.entities:
            if e.kind == "Location":
                continue
            if e.ref in refs:
                self.errors.append(
                    f"{e.source}: {e.ref} déjà défini dans {refs[e.ref].source}"
                )
            refs[e.ref] = e
        for e in self.entities:
            spec = e.doc.get("spec") or {}
            for relation, default_kind in RELATIONS.items():
                values = spec.get(relation)
                if values is None or e.kind == "Template":
                    continue
                for value in values if isinstance(values, list) else [values]:
                    ref = value if ":" in value else f"{default_kind}:{value}"
                    if ref not in refs:
                        self.errors.append(
                            f"{e.source}: {e.ref} {relation} -> {ref} introuvable"
                        )
        for e in self.entities:
            if e.kind == "Component" and e.doc["spec"].get("system") is None:
                self.errors.append(f"{e.source}: {e.ref} n'appartient à aucun système")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parents[2] / "catalog-info.yaml",
    )
    parser.add_argument(
        "--extra",
        type=Path,
        action="append",
        default=[],
        help="Entités supplémentaires",
    )
    args = parser.parse_args(argv)

    catalog = Catalog()
    catalog.load(args.root.resolve())
    for path in args.extra:
        catalog.load(path.resolve())
    catalog.check_relations()
    if catalog.errors:
        print("\n".join(catalog.errors), file=sys.stderr)
        return 1
    kinds: dict[str, int] = {}
    for e in catalog.entities:
        kinds[e.kind] = kinds.get(e.kind, 0) + 1
    print(
        "catalogue valide : " + ", ".join(f"{n} {k}" for k, n in sorted(kinds.items()))
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
