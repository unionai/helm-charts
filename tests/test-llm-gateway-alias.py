#!/usr/bin/env python3
"""The LLM gateway alias is on or off in the chart as it is in the operator's config."""

import os
import subprocess
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
HELM = os.environ.get("HELM_BIN", "helm")
VALUES = {
    "orgName": "test-org",
    "global": {
        "UNION_CONTROL_PLANE_HOST": "test-controlplane-host",
        "AUTH_CLIENT_ID": "test-client-id",
    },
    "secrets": {"admin": {"create": False}},
}


def rule(*verbs):
    return {
        "apiGroups": [""],
        "resources": ["configmaps"],
        "resourceNames": ["union-llm-gateway"],
        "verbs": list(verbs),
    }


# (role, service account, namespace) and the rule it gets.
RIGHTS = [
    ("union-leaseworker-comp-ns-read", "union-system", "union", rule("get")),
    ("union-operator-comp-ns-write", "union-system", "union", rule("get", "update")),
]


def alias(value):
    return {"apps": {"controller": {"clusterAlias": value}}}


def template(config, **values):
    with tempfile.NamedTemporaryFile("w", suffix=".yaml") as file:
        yaml.safe_dump({**VALUES, **values, "config": config}, file)
        file.flush()
        return subprocess.run(
            [HELM, "template", "union", ROOT / "charts/dataplane", "-n", "union", "-f", file.name],
            capture_output=True,
            text=True,
        )


def render(config):
    result = template(config)
    assert result.returncode == 0, result.stderr
    return [doc for doc in yaml.safe_load_all(result.stdout) if doc]


def services(config):
    """The alias Service names. The ConfigMap and the exact rights on it come and go with them."""
    docs = render(config)
    names = [
        d["metadata"]["name"]
        for d in docs
        if d["kind"] == "Service"
        and [p["targetPort"] for p in d["spec"]["ports"]] == [8081]
        and d["metadata"]["name"] != "kourier-internal"
    ]
    maps = [
        (d["metadata"].get("namespace"), "data" in d)
        for d in docs
        if d["kind"] == "ConfigMap" and d["metadata"]["name"] == "union-llm-gateway"
    ]
    rules = [
        (d["kind"], d["metadata"].get("namespace"), d["metadata"]["name"], r)
        for d in docs
        if d["kind"] in ("Role", "ClusterRole")
        for r in d["rules"] or []
        if "union-llm-gateway" in r.get("resourceNames", [])
    ]
    rights = [
        (name, s["name"], namespace, r)
        for kind, namespace, name, r in rules
        for d in docs
        if d["kind"] == f"{kind}Binding"
        and d["roleRef"]["name"] == name
        and d["metadata"].get("namespace") == namespace
        for s in d["subjects"]
    ]
    assert maps == [("union", False)] * len(names), maps
    assert sorted(rights, key=str) == (RIGHTS if names else []), rights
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
            (
                {
                    "operator": alias({"hostLabel": "ai"}),
                    "configOverrides": {"operator": alias(on)},
                },
                ["ai"],
            ),
            # A null override is no override.
            ({"operator": alias(on), "configOverrides": {"operator": None}}, ["llm-gateway"]),
            (
                {"operator": alias(on), "configOverrides": {"operator": alias(None)}},
                ["llm-gateway"],
            ),
            (
                {"operator": alias({"enabled": None}), "configOverrides": {"operator": alias(on)}},
                ["llm-gateway"],
            ),
            # Read after templating, as the operator reads it.
            ({"operator": alias({**on, "hostLabel": "{{ .Values.orgName }}-ai"})}, ["test-org-ai"]),
            (
                {
                    "configOverrides": {
                        "operator": alias({**on, "hostLabel": "{{ .Values.orgName }}-ai"})
                    }
                },
                ["test-org-ai"],
            ),
        ):
            with self.subTest(config=config):
                self.assertEqual(services(config), want)

    def test_a_null_at_any_level_is_not_set(self):
        for config in (
            {"operator": {"apps": None}},
            {"operator": {"apps": {"controller": None}}},
            {"operator": alias(None)},
        ):
            with self.subTest(config=config):
                self.assertEqual(services(config), [])

    def test_a_name_that_yaml_reads_as_another_type_stays_a_name(self):
        for label in ("true", "null", "no"):
            with self.subTest(label=label):
                config = {"operator": alias({"enabled": True, "hostLabel": label})}
                self.assertEqual(services(config), [label])

    def test_the_alias_takes_no_other_service_of_the_chart(self):
        everything = {
            "flytepropeller": {"enabled": True},
            "flyteconnector": {"enabled": True},
            "clusterresourcesync": {"enabled": True},
            "gateway": {"publicLoadBalancer": {"enabled": True}},
        }
        result = template({"operator": alias({"enabled": True})}, **everything)
        self.assertEqual(result.returncode, 0, result.stderr)
        taken = {
            yaml.safe_load(doc)["metadata"]["name"]
            for doc in result.stdout.split("\n---\n")
            if "# Source: dataplane/templates/" in doc and "\nkind: Service\n" in doc
        } - {"llm-gateway"}
        self.assertGreater(len(taken), 12)
        with ThreadPoolExecutor(6) as pool:
            on = {"enabled": True}
            renders = pool.map(
                lambda name: (name, template({"operator": alias({**on, "hostLabel": name})})),
                sorted(taken),
            )
            for name, result in renders:
                with self.subTest(name=name):
                    self.assertIn("the name of another Service", result.stderr)

    def test_no_app_serving_no_alias(self):
        result = template({"operator": alias({"enabled": True})}, apps={"enabled": False})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("union-llm-gateway", result.stdout)

    def test_a_config_that_cannot_work_fails_the_render(self):
        on = {"enabled": True}
        for config, values, message in (
            ({"operator": alias(on)}, {"gateway": {"enabled": False}}, "needs gateway.enabled"),
            ({"operator": alias({**on, "hostLabel": "AI.gateway"})}, {}, "must be a Service name"),
            (
                {"operator": alias({**on, "hostLabel": "kourier-internal"})},
                {},
                "the name of another Service",
            ),
            ({"operator": alias({**on, "hostLabel": False})}, {}, "must be a string"),
            ({"operator": alias({**on, "hostLabel": 0})}, {}, "must be a string"),
            ({"operator": alias([])}, {}, "must be a map"),
            ({"configOverrides": {"operator": alias([])}}, {}, "must be a map"),
        ):
            with self.subTest(config=config, values=values):
                result = template(config, **values)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(message, result.stderr)


if __name__ == "__main__":
    unittest.main()
