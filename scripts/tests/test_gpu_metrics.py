"""The GPU fields the run Metrics tab reads must be exported and scraped.

dcgm-exporter exports only the fields in `customMetrics`, and the `gpu-metrics`
scrape job drops every series its keep-list does not name. A query whose field is
missing from either one returns no series, and its chart stays empty.
"""

import re
from pathlib import Path

import pytest
import yaml

VALUES = Path(__file__).resolve().parents[2] / "charts" / "dataplane" / "values.yaml"
FIELD = re.compile(r"DCGM_FI_(?:DEV|PROF)_[A-Z0-9_]+")


def walk(node):
    """Every (key, value) pair in a nested values tree."""
    items = (
        node.items()
        if isinstance(node, dict)
        else enumerate(node)
        if isinstance(node, list)
        else ()
    )
    for key, value in items:
        yield key, value
        yield from walk(value)


@pytest.fixture(scope="module")
def values():
    return yaml.safe_load(VALUES.read_text())


@pytest.fixture(scope="module")
def queried(values):
    fields = {
        field
        for key, value in walk(values)
        if str(key).startswith("EXECUTION_METRIC_") and isinstance(value, str)
        for field in FIELD.findall(value)
    }
    assert fields, "found no GPU queries in values.yaml"
    return fields


def test_scrape_job_keeps_queried_fields(values, queried):
    # The scrape configs are a Helm template, which is not YAML until it renders, so
    # parse only the job under test.
    scrape_configs = re.split(
        r"^(?=- job_name:)", values["prometheus"]["extraScrapeConfigs"], flags=re.M
    )
    jobs = [job for job in scrape_configs if re.match(r"- job_name: ['\"]?gpu-metrics\b", job)]
    assert len(jobs) == 1
    [job] = yaml.safe_load(jobs[0])
    keeps = [r["regex"] for r in job["metric_relabel_configs"] if r.get("action") == "keep"]
    assert len(keeps) == 1
    # Prometheus anchors relabel regexes at both ends.
    missing = {field for field in queried if not re.fullmatch(keeps[0], field)}
    assert not missing, f"gpu-metrics drops fields that queries read: {sorted(missing)}"


def test_exporter_exports_queried_fields(values, queried):
    lines = values["dcgm-exporter"]["customMetrics"].splitlines()
    exported = {
        line.split(",")[0].strip()
        for line in lines
        if line.strip() and not line.lstrip().startswith("#")
    }
    missing = queried - exported
    assert not missing, f"dcgm-exporter does not export fields that queries read: {sorted(missing)}"
