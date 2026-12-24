"""Promotion GitOps des images : met à jour les valeurs Helm suivies par Argo CD.

Deux opérations, toujours via une pull request (jamais de push direct sur main) :

- ``set-tag`` : après un build sur main, pointe l'environnement ``dev`` sur l'image ``sha-<commit>``.
- ``copy`` : promeut exactement le tag validé d'un environnement vers le suivant, dans l'ordre
  ``dev`` → ``staging`` → ``prod`` : aucune image n'atteint la prod sans être passée par staging.

Les commentaires et l'ordre des clés des fichiers YAML sont préservés (ruamel.yaml).
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path

from ruamel.yaml import YAML
from ruamel.yaml.comments import CommentedMap

TAG_PATTERN = re.compile(r"^(sha-[0-9a-f]{40}|\d+\.\d+\.\d+)$")
ENVIRONMENTS = ("dev", "staging", "prod")
# Chemin de promotion : chaque environnement ne reçoit que ce que le précédent a validé.
NEXT_ENVIRONMENT = {"dev": "staging", "staging": "prod"}


class PromotionError(Exception):
    """Promotion impossible (entrée invalide ou état incohérent)."""


@dataclass(frozen=True)
class Change:
    service: str
    env: str
    old: str | None
    new: str

    @property
    def changed(self) -> bool:
        return self.old != self.new


def _yaml() -> YAML:
    yaml = YAML()
    yaml.preserve_quotes = True
    yaml.indent(mapping=2, sequence=4, offset=2)
    return yaml


def values_file(root: Path, service: str, env: str) -> Path:
    if env not in ENVIRONMENTS:
        raise PromotionError(f"environnement inconnu : {env}")
    path = root / service / f"values-{env}.yaml"
    if not path.is_file():
        raise PromotionError(f"service inconnu ou valeurs absentes : {path}")
    return path


def read_tag(root: Path, service: str, env: str) -> str | None:
    data = _yaml().load(values_file(root, service, env)) or {}
    image = data.get("image") or {}
    tag = image.get("tag")
    return str(tag) if tag is not None else None


def write_tag(root: Path, service: str, env: str, tag: str) -> Change:
    if not TAG_PATTERN.match(tag):
        raise PromotionError(f"tag refusé (attendu sha-<40 hex> ou X.Y.Z) : {tag!r}")
    path = values_file(root, service, env)
    yaml = _yaml()
    data = yaml.load(path)
    if data is None:
        data = CommentedMap()
    image = data.get("image")
    if image is None:
        image = CommentedMap()
        data.insert(0, "image", image)
    old = image.get("tag")
    image["tag"] = tag
    # Un digest épinglé l'emporterait sur le tag : il est retiré lors d'une promotion.
    image.pop("digest", None)
    with path.open("w", encoding="utf-8") as fh:
        yaml.dump(data, fh)
    return Change(service, env, str(old) if old is not None else None, tag)


def set_tag(root: Path, services: list[str], env: str, tag: str) -> list[Change]:
    return [write_tag(root, svc, env, tag) for svc in services]


def copy(root: Path, services: list[str], source: str, target: str) -> list[Change]:
    if source == target:
        raise PromotionError("source et cible identiques")
    expected = NEXT_ENVIRONMENT.get(source)
    if target != expected:
        raise PromotionError(
            f"promotion {source} → {target} refusée : {source} ne promeut que vers {expected or 'rien'}"
        )
    changes = []
    for svc in services:
        tag = read_tag(root, svc, source)
        if tag is None:
            raise PromotionError(f"{svc} : aucun tag en {source}, rien à promouvoir")
        changes.append(write_tag(root, svc, target, tag))
    return changes


def summary(changes: list[Change]) -> str:
    lines = ["| Service | Env | Avant | Après |", "| --- | --- | --- | --- |"]
    for c in changes:
        if c.changed:
            lines.append(
                f"| {c.service} | {c.env} | `{c.old or '(défaut du chart)'}` | `{c.new}` |"
            )
    return "\n".join(lines) if len(lines) > 2 else "Aucun changement."


def discover_services(root: Path) -> list[str]:
    return sorted(p.name for p in root.iterdir() if p.is_dir())


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--values-root", type=Path, default=Path("deploy/helm/values"))
    parser.add_argument(
        "--summary-file", type=Path, help="Écrit le tableau Markdown des changements"
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_set = sub.add_parser("set-tag", help="Pointe un environnement sur un tag")
    p_set.add_argument("--env", required=True, choices=ENVIRONMENTS)
    p_set.add_argument("--tag", required=True)
    p_set.add_argument("services", nargs="*")

    p_copy = sub.add_parser(
        "copy", help="Promeut le tag d'un environnement vers un autre"
    )
    p_copy.add_argument("--from", dest="source", required=True, choices=ENVIRONMENTS)
    p_copy.add_argument("--to", dest="target", required=True, choices=ENVIRONMENTS)
    p_copy.add_argument("services", nargs="*")

    args = parser.parse_args(argv)
    services = args.services or discover_services(args.values_root)
    try:
        if args.command == "set-tag":
            changes = set_tag(args.values_root, services, args.env, args.tag)
        else:
            changes = copy(args.values_root, services, args.source, args.target)
    except PromotionError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    text = summary(changes)
    print(text)
    if args.summary_file:
        args.summary_file.write_text(text + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
