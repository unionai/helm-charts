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


def lease_rule(*verbs, **names):
    return {
        "apiGroups": ["coordination.k8s.io"],
        "resources": ["leases"],
        **names,
        "verbs": list(verbs),
    }


# (role, service account, namespace) and the rule it gets.
RIGHTS = [
    ("union-leaseworker-comp-ns-read", "union-system", "union", rule("get")),
    ("union-operator-comp-ns-write", "union-system", "union", rule("get", "update")),
    # The operator's leader election. RBAC cannot limit create to a name.
    ("union-operator-comp-ns-write", "union-system", "union", lease_rule("create")),
    (
        "union-operator-comp-ns-write",
        "union-system",
        "union",
        lease_rule("get", "update", resourceNames=["union-llm-gateway-alias"]),
    ),
]


def alias(value):
    return {"apps": {"controller": {"clusterAlias": value}}}


def template(config, release="union", **values):
    with tempfile.NamedTemporaryFile("w", suffix=".yaml") as file:
        yaml.safe_dump({**VALUES, **values, "config": config}, file)
        file.flush()
        return subprocess.run(
            [HELM, "template", release, ROOT / "charts/dataplane", "-n", "union", "-f", file.name],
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
        or (
            d["metadata"]["name"].startswith("union-operator-")
            and "leases" in r.get("resources", [])
        )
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
    assert sorted(rights, key=str) == (sorted(RIGHTS, key=str) if names else []), rights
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
                    "operator": alias({"hostLabel": "llm-gateway-2"}),
                    "configOverrides": {"operator": alias(on)},
                },
                ["llm-gateway-2"],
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
            (
                {"operator": alias({**on, "hostLabel": "llm-gateway-{{ .Values.orgName }}"})},
                ["llm-gateway-test-org"],
            ),
            (
                {
                    "configOverrides": {
                        "operator": alias({**on, "hostLabel": "llm-gateway-{{ .Values.orgName }}"})
                    }
                },
                ["llm-gateway-test-org"],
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

    def test_no_other_service_has_the_alias_prefix(self):
        result = template(
            {"operator": alias({"enabled": True})},
            flytepropeller={"enabled": True},
            flyteconnector={"enabled": True},
            clusterresourcesync={"enabled": True},
            gateway={"publicLoadBalancer": {"enabled": True}},
            monitoring={"enabled": True},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        names = [
            doc["metadata"]["name"]
            for doc in yaml.safe_load_all(result.stdout)
            if doc and doc["kind"] == "Service"
        ]
        self.assertGreater(len(names), 20)
        self.assertEqual([n for n in names if n.startswith("llm-gateway")], ["llm-gateway"])

    def test_no_other_service_may_take_the_alias_prefix(self):
        def nested(path, name):
            for key in reversed(path.split(".")):
                name = {key: name}
            return name

        def overrides(values, path=""):
            for key, value in values.items():
                if isinstance(value, dict):
                    yield from overrides(value, f"{path}{key}.")
                elif key == "fullnameOverride":
                    yield f"{path}{key}"

        chart = ROOT / "charts/dataplane"
        paths = set(overrides(yaml.safe_load((chart / "values.yaml").read_text())))
        # A subchart's own override, also where the chart's values don't list it.
        for dependency in yaml.safe_load((chart / "Chart.yaml").read_text())["dependencies"]:
            paths.add(f"{dependency.get('alias', dependency['name'])}.fullnameOverride")
        paths.add("prometheus.server.fullnameOverride")
        self.assertIn("imageBuilder.buildkit.fullnameOverride", paths)
        cases = [
            (path, nested(path, name))
            for path in sorted(paths)
            for name in ("llm-gateway", "llm-gateway-arm")
        ]
        on = {"operator": alias({"enabled": True})}
        with ThreadPoolExecutor(6) as pool:
            for (path, _), result in zip(
                cases, pool.map(lambda case: template(on, **case[1]), cases)
            ):
                with self.subTest(path=path):
                    self.assertIn(f'{path} is "llm-gateway', result.stderr)
        # A subchart's Service is <release>-<name>: llm with the name gateway is llm-gateway.
        for release in ("llm", "llm-gateway", "llm-gateway-2"):
            with self.subTest(release=release):
                self.assertIn(
                    f'The release name is "{release}"', template(on, release=release).stderr
                )
        # The names are free while the alias is off, and other names always are.
        taken = nested("imageBuilder.buildkit.fullnameOverride", "llm-gateway")
        self.assertEqual(template({}, **taken).returncode, 0)
        other = nested("imageBuilder.buildkit.fullnameOverride", "llm-gateways")
        self.assertEqual(template(on, **other).returncode, 0)

    def test_no_app_serving_no_alias(self):
        result = template({"operator": alias({"enabled": True})}, apps={"enabled": False})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("union-llm-gateway", result.stdout)

    def test_a_config_that_cannot_work_fails_the_render(self):
        on = {"enabled": True}
        for config, values, message in (
            ({"operator": alias(on)}, {"gateway": {"enabled": False}}, "needs gateway.enabled"),
            *(
                ({"operator": alias({**on, "hostLabel": label})}, {}, "it must be llm-gateway")
                for label in (
                    "kourier-internal",
                    "builder-arm",
                    "llm-gateways",
                    "llm-gateway-",
                    "llm-gateway-A.b",
                    "llm-gateway-" + "a" * 52,
                )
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
