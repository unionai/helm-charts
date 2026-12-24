#!/usr/bin/env python3
"""The LLM gateway alias is on or off in the chart as it is in the operator's config."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
HELM = os.environ.get("HELM_BIN", "helm")
VALUES = {
    "orgName": "test-org",
    "global": {"UNION_CONTROL_PLANE_HOST": "test-controlplane-host", "AUTH_CLIENT_ID": "test-client-id"},
    "secrets": {"admin": {"create": False}},
}


def alias(value):
    return {"apps": {"controller": {"clusterAlias": value}}}


def render(config):
    with tempfile.NamedTemporaryFile("w", suffix=".yaml") as values:
        yaml.safe_dump({**VALUES, "config": config}, values)
        values.flush()
        result = subprocess.run(
            [HELM, "template", "union", ROOT / "charts/dataplane", "-n", "union", "-f", values.name],
            capture_output=True,
            text=True,
        )
    assert result.returncode == 0, result.stderr
    return [doc for doc in yaml.safe_load_all(result.stdout) if doc]


def services(config):
    """The alias Service names; the ConfigMap and the rights on it come and go with them."""
    docs = render(config)
    names = [
        d["metadata"]["name"]
        for d in docs
        if d["kind"] == "Service"
        and [p["targetPort"] for p in d["spec"]["ports"]] == [8081]
        and d["metadata"]["name"] != "kourier-internal"
    ]
    maps = [d for d in docs if d["kind"] == "ConfigMap" and d["metadata"]["name"] == "union-llm-gateway"]
    rights = [
        d["metadata"]["name"]
        for d in docs
        if d["kind"] == "Role"
        for r in d["rules"] or []
        if r.get("resourceNames") == ["union-llm-gateway"]
    ]
    assert len(maps) == len(names) and len(rights) == 2 * len(names), (names, maps, rights)
    return names


class LLMGatewayAliasTest(unittest.TestCase):
    def test_the_chart_reads_what_the_operator_reads(self):
        on, off = {"enabled": True}, {"enabled": False}
        for config, want in (
            ({}, []),
            ({"operator": alias(on)}, ["llm-gateway"]),
            ({"configOverrides": {"operator": alias(on)}}, ["llm-gateway"]),
            # config.operator wins per key, also with a false.
            ({"operator": alias(off), "configOverrides": {"operator": alias(on)}}, []),
            ({"operator": alias({"hostLabel": "ai"}), "configOverrides": {"operator": alias(on)}}, ["ai"]),
            # A null override is no override.
            ({"operator": alias(on), "configOverrides": {"operator": None}}, ["llm-gateway"]),
            ({"operator": alias(on), "configOverrides": {"operator": alias(None)}}, ["llm-gateway"]),
        ):
            with self.subTest(config=config):
                self.assertEqual(services(config), want)


if __name__ == "__main__":
    unittest.main()
