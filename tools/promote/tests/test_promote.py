from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import promote

SHA = "sha-" + "a" * 40
SHA2 = "sha-" + "b" * 40


@pytest.fixture()
def root(tmp_path: Path) -> Path:
    for svc in ("catalog", "orders"):
        (tmp_path / svc).mkdir()
        (tmp_path / svc / "values-dev.yaml").write_text(
            "# valeurs dev\nreplicaCount: 1  # un seul pod\nenv:\n  LOG_LEVEL: debug\n",
            encoding="utf-8",
        )
        (tmp_path / svc / "values-staging.yaml").write_text(
            "replicaCount: 2\n", encoding="utf-8"
        )
        (tmp_path / svc / "values-prod.yaml").write_text(
            "image:\n  tag: 1.0.0\n  digest: sha256:"
            + "0" * 64
            + "\nreplicaCount: 3\n",
            encoding="utf-8",
        )
    return tmp_path


def test_set_tag_adds_image_section_and_keeps_comments(root: Path) -> None:
    changes = promote.set_tag(root, ["catalog"], "dev", SHA)
    text = (root / "catalog" / "values-dev.yaml").read_text(encoding="utf-8")
    assert text.startswith("# valeurs dev\nimage:\n  tag: " + SHA)
    assert "replicaCount: 1  # un seul pod" in text
    assert changes == [promote.Change("catalog", "dev", None, SHA)]


def test_set_tag_is_idempotent(root: Path) -> None:
    promote.set_tag(root, ["catalog"], "dev", SHA)
    [change] = promote.set_tag(root, ["catalog"], "dev", SHA)
    assert not change.changed
    assert promote.summary([change]) == "Aucun changement."


@pytest.mark.parametrize(
    "tag", ["latest", "main", "sha-123", "v1.2.3", "sha-" + "A" * 40]
)
def test_rejects_mutable_or_malformed_tags(root: Path, tag: str) -> None:
    with pytest.raises(promote.PromotionError):
        promote.set_tag(root, ["catalog"], "dev", tag)


def test_copy_promotes_exact_dev_tag_and_drops_digest(root: Path) -> None:
    promote.set_tag(root, ["catalog", "orders"], "dev", SHA2)
    staged = promote.copy(root, ["catalog", "orders"], "dev", "staging")
    assert [c.new for c in staged] == [SHA2, SHA2]
    changes = promote.copy(root, ["catalog", "orders"], "staging", "prod")
    assert [c.new for c in changes] == [SHA2, SHA2]
    assert [c.old for c in changes] == ["1.0.0", "1.0.0"]
    text = (root / "orders" / "values-prod.yaml").read_text(encoding="utf-8")
    assert "digest" not in text
    assert "replicaCount: 3" in text


def test_copy_refuses_when_source_has_no_tag(root: Path) -> None:
    with pytest.raises(promote.PromotionError, match="aucun tag en dev"):
        promote.copy(root, ["catalog"], "dev", "staging")


@pytest.mark.parametrize(
    ("source", "target"), [("dev", "prod"), ("staging", "dev"), ("prod", "staging")]
)
def test_copy_follows_the_promotion_path(root: Path, source: str, target: str) -> None:
    promote.set_tag(root, ["catalog"], "dev", SHA)
    with pytest.raises(promote.PromotionError, match="refusée"):
        promote.copy(root, ["catalog"], source, target)


def test_unknown_service_is_an_error(root: Path) -> None:
    with pytest.raises(promote.PromotionError, match="service inconnu"):
        promote.set_tag(root, ["billing"], "dev", SHA)


def test_cli_discovers_services_and_writes_summary(root: Path, tmp_path: Path) -> None:
    out = tmp_path / "summary.md"
    code = promote.main(
        [
            "--values-root",
            str(root),
            "--summary-file",
            str(out),
            "set-tag",
            "--env",
            "dev",
            "--tag",
            SHA,
        ]
    )
    assert code == 0
    body = out.read_text(encoding="utf-8")
    assert "| catalog | dev | `(défaut du chart)` | `" + SHA + "` |" in body
    assert "| orders | dev |" in body


def test_cli_reports_errors_with_exit_code(
    root: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    assert (
        promote.main(
            ["--values-root", str(root), "copy", "--from", "dev", "--to", "staging"]
        )
        == 1
    )
    assert "aucun tag" in capsys.readouterr().err


def test_real_repository_values_are_promotable(tmp_path: Path) -> None:
    repo_values = Path(__file__).resolve().parents[3] / "deploy" / "helm" / "values"
    services = promote.discover_services(repo_values)
    assert {"catalog", "gateway", "inventory", "orders"} <= set(services)
    for svc in services:
        for env in promote.ENVIRONMENTS:
            assert promote.values_file(repo_values, svc, env).is_file()
