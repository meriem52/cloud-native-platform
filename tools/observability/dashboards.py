"""Tableaux de bord Grafana « as code » : générés ici, versionnés en JSON, provisionnés par GitOps.

Usage : python tools/observability/dashboards.py <dossier de sortie>
Chaque tableau a un uid stable ; les requêtes n'utilisent que les datasources provisionnées
(uid prometheus, tempo, loki).
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

PROM = {"type": "prometheus", "uid": "prometheus"}
LOKI = {"type": "loki", "uid": "loki"}


def _target(expr: str, legend: str = "", ref: str = "A", exemplar: bool = False) -> dict[str, Any]:
    return {
        "datasource": PROM,
        "expr": expr,
        "legendFormat": legend,
        "refId": ref,
        "exemplar": exemplar,
    }


def timeseries(
    pid: int, title: str, targets: list[dict[str, Any]], unit: str, x: int, y: int, w: int = 12
) -> dict[str, Any]:
    return {
        "id": pid,
        "type": "timeseries",
        "title": title,
        "datasource": PROM,
        "gridPos": {"h": 8, "w": w, "x": x, "y": y},
        "fieldConfig": {"defaults": {"unit": unit}, "overrides": []},
        "options": {"legend": {"displayMode": "table", "placement": "bottom", "calcs": ["mean", "max"]}},
        "targets": targets,
    }


def stat(
    pid: int, title: str, expr: str, legend: str, unit: str, x: int, y: int, w: int, color_mode: str = "background"
) -> dict[str, Any]:
    return {
        "id": pid,
        "type": "stat",
        "title": title,
        "datasource": PROM,
        "gridPos": {"h": 5, "w": w, "x": x, "y": y},
        "fieldConfig": {
            "defaults": {
                "unit": unit,
                "thresholds": {
                    "mode": "absolute",
                    "steps": [
                        {"color": "red", "value": None},
                        {"color": "orange", "value": 0.25},
                        {"color": "green", "value": 0.5},
                    ],
                },
            },
            "overrides": [],
        },
        "options": {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": color_mode},
        "targets": [_target(expr, legend)],
    }


def dashboard(uid: str, title: str, tags: list[str], panels: list[dict[str, Any]], templating: list[dict[str, Any]]) -> dict[str, Any]:
    return {
        "uid": uid,
        "title": title,
        "tags": ["shopflow", *tags],
        "timezone": "browser",
        "schemaVersion": 39,
        "version": 1,
        "editable": False,
        "refresh": "30s",
        "time": {"from": "now-6h", "to": "now"},
        "templating": {"list": templating},
        "panels": panels,
    }


def query_var(name: str, label: str, query: str) -> dict[str, Any]:
    return {
        "name": name,
        "label": label,
        "type": "query",
        "datasource": PROM,
        "query": {"query": query, "refId": "var"},
        "definition": query,
        "refresh": 2,
        "includeAll": True,
        "multi": True,
        "current": {"selected": True, "text": "All", "value": "$__all"},
    }


DURATION = "http_server_request_duration_seconds"


def red() -> dict[str, Any]:
    sel = 'job=~"$job"'
    rate = f"sum by (job) (rate({DURATION}_count{{{sel}}}[$__rate_interval]))"
    errors = f'sum by (job) (rate({DURATION}_count{{{sel},http_response_status_code=~"5.."}}[$__rate_interval]))'
    pct = lambda q: (
        f"histogram_quantile({q}, sum by (job, le) (rate({DURATION}_bucket{{{sel}}}[$__rate_interval])))"
    )
    panels = [
        stat(1, "Budget d'erreur restant (disponibilité, 30 j)",
             'slo:period_error_budget_remaining:ratio{sloth_service=~"$service",sloth_slo="requests-availability"}',
             "{{sloth_service}}", "percentunit", 0, 0, 12),
        stat(2, "Budget d'erreur restant (latence, 30 j)",
             'slo:period_error_budget_remaining:ratio{sloth_service=~"$service",sloth_slo="requests-latency"}',
             "{{sloth_service}}", "percentunit", 12, 0, 12),
        timeseries(3, "Rate : requêtes par seconde", [_target(rate, "{{job}}")], "reqps", 0, 5),
        timeseries(4, "Errors : part de réponses 5xx", [_target(f"({errors}) / ({rate})", "{{job}}")], "percentunit", 12, 5),
        timeseries(5, "Duration : latence p50 / p95 / p99 (exemplars → Tempo)", [
            _target(pct(0.5), "p50 {{job}}", "A"),
            _target(pct(0.95), "p95 {{job}}", "B", exemplar=True),
            _target(pct(0.99), "p99 {{job}}", "C"),
        ], "s", 0, 13, 24),
        timeseries(6, "Saga : résultats d'inventaire traités par orders", [
            _target("sum by (messaging_destination_name, disposition) (rate(shopflow_orders_inventory_results_total[$__rate_interval]))",
                    "{{messaging_destination_name}} {{disposition}}"),
        ], "ops", 0, 21),
        timeseries(7, "Saga : réservations décidées par inventory", [
            _target("sum by (outcome) (rate(shopflow_inventory_reservations_total[$__rate_interval]))", "{{outcome}}"),
        ], "ops", 12, 21),
        {
            "id": 8,
            "type": "logs",
            "title": "Logs en erreur (clic sur trace_id → Tempo)",
            "datasource": LOKI,
            "gridPos": {"h": 10, "w": 24, "x": 0, "y": 29},
            "options": {"showTime": True, "wrapLogMessage": True, "enableLogDetails": True},
            "targets": [{
                "datasource": LOKI,
                "refId": "A",
                "expr": '{k8s_namespace_name=~"shopflow-.*"} |~ "\\"level\\":\\"(ERROR|error)\\""',
            }],
        },
    ]
    templating = [
        query_var("job", "Service", f"label_values({DURATION}_count{{job=~\"shopflow/.*\"}}, job)"),
        query_var("service", "SLO", "label_values(slo:sli_error:ratio_rate5m, sloth_service)"),
    ]
    return dashboard("shopflow-red", "ShopFlow — services (RED et SLO)", ["red", "slo"], panels, templating)


def use() -> dict[str, Any]:
    inst = 'instance=~"$instance"'
    panels = [
        timeseries(1, "CPU — utilisation", [_target(
            f'1 - avg by (instance) (rate(node_cpu_seconds_total{{mode="idle",{inst}}}[$__rate_interval]))', "{{instance}}")],
            "percentunit", 0, 0),
        timeseries(2, "CPU — saturation (load 1 min / cœurs)", [_target(
            f'node_load1{{{inst}}} / on (instance) count by (instance) (node_cpu_seconds_total{{mode="idle",{inst}}})',
            "{{instance}}")], "percentunit", 12, 0),
        timeseries(3, "Mémoire — utilisation", [_target(
            f"1 - node_memory_MemAvailable_bytes{{{inst}}} / node_memory_MemTotal_bytes{{{inst}}}", "{{instance}}")],
            "percentunit", 0, 8),
        timeseries(4, "Mémoire — saturation (défauts de page majeurs)", [_target(
            f"rate(node_vmstat_pgmajfault{{{inst}}}[$__rate_interval])", "{{instance}}")], "ops", 12, 8),
        timeseries(5, "Disque — utilisation (temps d'E/S)", [_target(
            f"rate(node_disk_io_time_seconds_total{{{inst}}}[$__rate_interval])", "{{instance}} {{device}}")],
            "percentunit", 0, 16),
        timeseries(6, "Disque — saturation (file d'attente)", [_target(
            f"rate(node_disk_io_time_weighted_seconds_total{{{inst}}}[$__rate_interval])", "{{instance}} {{device}}")],
            "short", 12, 16),
        timeseries(7, "Réseau — utilisation (octets reçus + émis)", [_target(
            f'sum by (instance) (rate(node_network_receive_bytes_total{{device!="lo",{inst}}}[$__rate_interval])'
            f' + rate(node_network_transmit_bytes_total{{device!="lo",{inst}}}[$__rate_interval]))', "{{instance}}")],
            "Bps", 0, 24),
        timeseries(8, "Réseau — erreurs et pertes", [_target(
            f'sum by (instance) (rate(node_network_receive_errs_total{{{inst}}}[$__rate_interval])'
            f' + rate(node_network_transmit_errs_total{{{inst}}}[$__rate_interval])'
            f' + rate(node_network_receive_drop_total{{{inst}}}[$__rate_interval]))', "{{instance}}")],
            "pps", 12, 24),
    ]
    templating = [query_var("instance", "Nœud", "label_values(node_uname_info, instance)")]
    return dashboard("shopflow-use", "ShopFlow — nœuds (USE)", ["use", "nodes"], panels, templating)


# Coût horaire alloué à chaque conteneur (OpenCost) : CPU et mémoire réservés ou consommés (le plus grand
# des deux), au prix horaire de leur nœud. Joint ensuite aux labels des pods (kube-state-metrics).
POD_COST = (
    "(sum by (namespace, pod) (container_cpu_allocation * on (node) group_left node_cpu_hourly_cost)"
    " + sum by (namespace, pod) (container_memory_allocation_bytes / 1024 / 1024 / 1024"
    " * on (node) group_left node_ram_hourly_cost))"
)


def _by_label(label: str) -> str:
    return (
        f"sum by ({label}) ({POD_COST} * on (namespace, pod) group_left ({label})"
        f' max by (namespace, pod, {label}) (kube_pod_labels{{namespace=~"$namespace"}}))'
    )


def costs() -> dict[str, Any]:
    hours = 730  # mois moyen
    panels = [
        stat(1, "Coût mensuel estimé du cluster", f"sum(node_total_hourly_cost) * {hours}", "", "currencyUSD",
             0, 0, 8, "none"),
        stat(2, "Coût mensuel des charges ShopFlow",
             f'sum({POD_COST} * on (namespace, pod) group_left max by (namespace, pod) '
             f'(kube_pod_labels{{namespace=~"shopflow-.*"}})) * {hours}',
             "", "currencyUSD", 8, 0, 8, "none"),
        stat(3, "Capacité inutilisée (coût des nœuds non alloué)",
             f"(sum(node_total_hourly_cost) - sum({POD_COST})) * {hours}", "", "currencyUSD", 16, 0, 8, "none"),
        timeseries(4, "Coût horaire par équipe (shopflow.io/team)",
                   [_target(_by_label("label_shopflow_io_team"), "{{label_shopflow_io_team}}")], "currencyUSD", 0, 5),
        timeseries(5, "Coût horaire par service",
                   [_target(_by_label("label_app_kubernetes_io_name"), "{{label_app_kubernetes_io_name}}")],
                   "currencyUSD", 12, 5),
        timeseries(6, "Coût horaire par namespace (environnement)",
                   [_target(f'sum by (namespace) ({POD_COST} * on (namespace, pod) group_left max by (namespace, pod) '
                            f'(kube_pod_labels{{namespace=~"$namespace"}}))', "{{namespace}}")], "currencyUSD", 0, 13),
        timeseries(7, "Efficacité : CPU utilisé / CPU réservé par service", [_target(
            'sum by (container) (rate(container_cpu_usage_seconds_total{namespace=~"$namespace",container!=""}[$__rate_interval]))'
            ' / sum by (container) (kube_pod_container_resource_requests{namespace=~"$namespace",resource="cpu"})',
            "{{container}}")], "percentunit", 12, 13),
        timeseries(8, "Pods sans équipe déclarée (coût non attribué)", [_target(
            f'sum({POD_COST} * on (namespace, pod) group_left max by (namespace, pod) '
            f'(kube_pod_labels{{namespace=~"$namespace",label_shopflow_io_team=""}}))', "non attribué")],
            "currencyUSD", 0, 21, 24),
    ]
    templating = [query_var("namespace", "Namespace", "label_values(kube_pod_labels, namespace)")]
    return dashboard("shopflow-costs", "ShopFlow — coûts (FinOps)", ["finops", "opencost"], panels, templating)


DASHBOARDS = {"services-red": red, "nodes-use": use, "finops-costs": costs}


def main(out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    for name, build in DASHBOARDS.items():
        (out / f"{name}.json").write_text(json.dumps(build(), indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
