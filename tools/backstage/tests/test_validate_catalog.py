from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import validate_catalog as vc

COMPONENT = """\
apiVersion: backstage.io/v1alpha1
kind: Component
metadata:
  name: demo
  annotations:
    github.com/project-slug: o/r
    backstage.io/techdocs-ref: dir:.
    backstage.io/kubernetes-label-selector: app.kubernetes.io/name=demo
    argocd/app-selector: shopflow.io/service=demo
spec:
  type: service
  lifecycle: production
  owner: group:{owner}
  system: shopflow
"""


def write(tmp_path: Path, owner: str = "platform", mkdocs: bool = True) -> Path:
    (tmp_path / "catalog-info.yaml").write_text(
        "apiVersion: backstage.io/v1alpha1\nkind: Location\nmetadata:\n  name: root\nspec:\n  targets: [./c.yaml]\n"
        "---\napiVersion: backstage.io/v1alpha1\nkind: Group\nmetadata:\n  name: platform\nspec:\n  type: team\n"
        "---\napiVersion: backstage.io/v1alpha1\nkind: System\nmetadata:\n  name: shopflow\nspec:\n  owner: group:platform\n",
        encoding="utf-8",
    )
    (tmp_path / "c.yaml").write_text(COMPONENT.format(owner=owner), encoding="utf-8")
    if mkdocs:
        (tmp_path / "mkdocs.yml").write_text("site_name: demo\n", encoding="utf-8")
    return tmp_path / "catalog-info.yaml"


def test_repository_catalog_is_valid() -> None:
    assert vc.main([]) == 0


def test_minimal_catalog_is_valid(tmp_path: Path) -> None:
    assert vc.main(["--root", str(write(tmp_path))]) == 0


def test_unknown_owner_is_reported(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert vc.main(["--root", str(write(tmp_path, owner="nobody"))]) == 1
    assert "group:nobody introuvable" in capsys.readouterr().err


def test_techdocs_without_mkdocs_is_reported(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert vc.main(["--root", str(write(tmp_path, mkdocs=False))]) == 1
    assert "TechDocs sans mkdocs.yml" in capsys.readouterr().err


def test_duplicate_entities_are_reported(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    root = write(tmp_path)
    assert vc.main(["--root", str(root), "--extra", str(tmp_path / "c.yaml")]) == 1
    assert "déjà défini" in capsys.readouterr().err
