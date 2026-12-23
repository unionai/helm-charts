#!/usr/bin/env python3
"""Render the dataplane chart to check the opt-in GPU fault watcher and quarantine."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import yaml

ROOT = Path(__file__).resolve().parents[1]
CHART = ROOT / "charts/dataplane"
HELM = os.environ.get("HELM_BIN", "helm")

BASE_VALUES = {
    # Zero trust is on by default, and its Prometheus remote_write needs a client ID.
    "global": {
        "UNION_CONTROL_PLANE_HOST": "test-controlplane-host",
        "AUTH_CLIENT_ID": "test-client-id",
    },
    "secrets": {"admin": {"create": False}},
    # The watcher and quarantine need cluster permissions, which singleNamespace (on by
    # default) takes away. Tests of that mode set it back explicitly.
    "singleNamespace": False,
}
# The watcher runs as a component of the Union node agent.
AGENT = {"enabled": True, "components": {"gpuFaultWatcher": {"enabled": True}}}
WATCHER = {"unionNodeAgent": AGENT}


def watcher(**settings):
    """Values that turn the watcher on with these gpuFaultWatcher settings."""
    return {**WATCHER, "gpuFaultWatcher": settings}


def agent(*components, **values):
    """Values that turn the agent on with these components."""
    return {
        "unionNodeAgent": {
            "enabled": True,
            "components": {name: {"enabled": True} for name in components},
        },
        # The standalone broker is on by default, and both shapes may not run it.
        "uvolMountBroker": {"enabled": "broker" not in components},
        **values,
    }


# The first union release whose operator has the quarantine controller.
QUARANTINE_RELEASE = "2026.12.3"
QUARANTINE = {
    "singleNamespace": False,
    # The controller patches nodes, so the operator needs its own service account.
    "commonServiceAccount": {"enabled": False},
    "image": {"union": {"tag": QUARANTINE_RELEASE}},
    "config": {"gpuQuarantine": {"enabled": True}},
}
ALERTING = {"monitoring": {"alerting": {"enabled": True}}}
PROMTOOL = os.environ.get("PROMTOOL_BIN", "promtool")
ADMISSION_POLICY_API = "admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy"


def helm(command, values, *flags, chart=CHART, namespace="union", release="gpu-test"):
    with tempfile.TemporaryDirectory() as directory:
        base = Path(directory) / "base.yaml"
        base.write_text(yaml.safe_dump(BASE_VALUES))
        path = Path(directory) / "values.yaml"
        path.write_text(yaml.safe_dump(values or {}))
        return subprocess.run(
            [
                HELM,
                command,
                release,
                str(chart),
                "--namespace",
                namespace,
                "-f",
                str(CHART / "examples/values-test-certs.yaml"),
                "-f",
                str(base),
                "-f",
                str(path),
                *flags,
            ],
            text=True,
            capture_output=True,
        )


def install_notes(values):
    result = helm("install", values, "--dry-run=client")
    assert result.returncode == 0, result.stderr
    return result.stdout.partition("NOTES:")[2]


def render(
    values=None,
    kube_version="1.32.0",
    success=True,
    admission_policy_api=True,
    chart=CHART,
    namespace="union",
    pod_monitor_api=True,
    release="gpu-test",
):
    flags = ["--kube-version", kube_version, "--api-versions", "monitoring.coreos.com/v1"]
    if pod_monitor_api:
        flags += ["--api-versions", "monitoring.coreos.com/v1/PodMonitor"]
    if admission_policy_api:
        flags += ["--api-versions", ADMISSION_POLICY_API]
    result = helm("template", values, *flags, chart=chart, namespace=namespace, release=release)
    if not success:
        assert result.returncode != 0, "Invalid configuration unexpectedly rendered"
        return result.stderr
    assert result.returncode == 0, result.stderr
    return [doc for doc in yaml.safe_load_all(result.stdout) if doc]


def find(docs, kind, name):
    matches = [d for d in docs if d["kind"] == kind and d["metadata"]["name"] == name]
    return matches[0] if matches else None


def watcher_docs(docs):
    return [
        d
        for d in docs
        if d["metadata"].get("labels", {}).get("app.kubernetes.io/name")
        in ("gpufaultwatcher", "union-node-agent")
    ]


def watcher_env(docs):
    container = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"][
        "containers"
    ][0]
    return {e["name"]: e.get("value") for e in container.get("env", [])}


def operator_config(docs):
    return yaml.safe_load(find(docs, "ConfigMap", "union-operator")["data"]["config.yaml"])


def gpu_alerts(docs):
    rules = next(
        d
        for d in docs
        if d["kind"] == "PrometheusRule" and d["metadata"]["name"].endswith("-monitoring-rules")
    )
    for group in rules["spec"]["groups"]:
        if group["name"] == "union_dataplane_gpu_alerts":
            return {rule["alert"]: rule for rule in group["rules"]}
    return {}


def dashboard_data(docs):
    """The GPU fault dashboard's (file name, JSON text), or None."""
    for doc in docs:
        if doc["kind"] != "ConfigMap":
            continue
        for key, text in (doc.get("data") or {}).items():
            if key.startswith("union-dataplane-gpu-faults-"):
                return key, text
    return None


def dashboard(docs):
    data = dashboard_data(docs)
    return json.loads(data[1]) if data else None


def dashboard_uid(namespace, release):
    """The UID the chart gives the GPU fault dashboard of a release."""
    readable = re.sub(r"[^a-zA-Z0-9-]", "-", f"gpu-faults-{release}")[:31].rstrip("-")
    digest = hashlib.sha256(f"{namespace}/{release}".encode()).hexdigest()[:8]
    return f"{readable}-{digest}"


def rules_for(role, resource):
    return {
        verb
        for rule in role["rules"]
        if resource in rule.get("resources", [])
        for verb in rule["verbs"]
    }


# Kinds in extraObjects that run pods: the apiVersion and the path of the map that names
# the account. Service and Revision are Knative's, the next three the Prometheus
# Operator's, and Runner stands for an unknown CRD with a pod template in a list.
ACCOUNT_PATHS = {
    "Pod": ("v1", ("spec",)),
    "Deployment": ("apps/v1", ("spec", "template", "spec")),
    "CronJob": ("batch/v1", ("spec", "jobTemplate", "spec", "template", "spec")),
    "Service": ("serving.knative.dev/v1", ("spec", "template", "spec")),
    "Revision": ("serving.knative.dev/v1", ("spec",)),
    "Prometheus": ("monitoring.coreos.com/v1", ("spec",)),
    "Alertmanager": ("monitoring.coreos.com/v1", ("spec",)),
    "ThanosRuler": ("monitoring.coreos.com/v1", ("spec",)),
    "Runner": ("example.com/v1", ("spec", "runners", 0, "template", "spec")),
}
OWN_NODE_POLICIES = ("union-node-agent-own-node-status", "union-node-agent-own-node-events")
# The reporter rule of the events policy. It accepts an event with only one of the two
# reporter fields set.
EVENT_REPORTER_RULE = (
    'variables.node != "" && (variables.instance != "" || variables.host != "") && '
    'variables.instance in ["", variables.node] && variables.host in ["", variables.node]'
)
# An event about a node must be about the token's node.
NODE_EVENT_RULE = (
    '(variables.target != "Node" || variables.targetName == variables.node) && '
    '(variables.oldTarget != "Node" || variables.oldTargetName == variables.node)'
)
# With singleNamespace, no events about nodes at all.
NO_NODE_EVENTS_RULE = 'variables.target != "Node" && variables.oldTarget != "Node"'


def cel(expression, **env):
    """Evaluates the part of CEL the node policy uses: &&, ||, ==, !=, in, has(), size()
    and one ternary. Objects are SimpleNamespaces and maps are dicts."""
    python = expression.replace("&&", " and ").replace("||", " or ").replace("size(", "len(")
    python = re.sub(r"has\(([\w.]+)\.(\w+)\)", r'hasattr(\1, "\2")', python)
    if " ? " in python:
        condition, branches = python.split(" ? ", 1)
        then, otherwise = branches.rsplit(" : ", 1)
        python = f"({then}) if ({condition}) else ({otherwise})"
    return eval(python, {}, env)


def node_write_allowed(policy, token_node, token_uid, node, uid):
    """Whether the node policy lets a token for token_node and token_uid update node,
    whose UID is uid."""
    extra = {}
    if token_node is not None:
        extra["authentication.kubernetes.io/node-name"] = [token_node]
    if token_uid is not None:
        extra["authentication.kubernetes.io/node-uid"] = [token_uid]
    stored = SimpleNamespace(metadata=SimpleNamespace(name=node, uid=uid))
    env = {
        "request": SimpleNamespace(userInfo=SimpleNamespace(extra=extra)),
        "object": stored,
        "oldObject": stored,
    }
    env["variables"] = SimpleNamespace(
        **{v["name"]: cel(v["expression"], **env) for v in policy["variables"]}
    )
    return all(cel(v["expression"], **env) for v in policy["validations"])


def default_namespace_events(docs, name):
    """The Role and RoleBinding called name in default, where node events go."""
    return tuple(
        next(
            (
                d
                for d in docs
                if d["kind"] == kind
                and d["metadata"]["name"] == name
                and d["metadata"].get("namespace") == "default"
            ),
            None,
        )
        for kind in ("Role", "RoleBinding")
    )


def cluster_events_rules(docs, subject):
    """The events verbs of every ClusterRole bound to this service account."""
    bound = {
        d["roleRef"]["name"]
        for d in docs
        if d["kind"] == "ClusterRoleBinding"
        and any(s["name"] == subject for s in d.get("subjects") or [])
    }
    return {
        verb
        for d in docs
        if d["kind"] == "ClusterRole" and d["metadata"]["name"] in bound
        for verb in rules_for(d, "events")
    }


class GpuFaultWatcherTest(unittest.TestCase):
    def test_off_by_default(self):
        docs = render()
        self.assertEqual(watcher_docs(docs), [])
        self.assertIsNone(find(docs, "ClusterRole", "union-gpufaultwatcher"))

    def test_daemonset_runs_the_operator_image_on_gpu_nodes_without_reserving_capacity(self):
        docs = render(WATCHER)
        daemonset = find(docs, "DaemonSet", "union-node-agent")
        operator = find(docs, "Deployment", "union-operator")
        pod = daemonset["spec"]["template"]["spec"]
        container = pod["containers"][0]
        self.assertEqual(
            container["image"], operator["spec"]["template"]["spec"]["containers"][0]["image"]
        )
        self.assertEqual(container["args"][:2], ["nodeagent", "run"])
        self.assertEqual(container["resources"]["requests"], {"cpu": "0", "memory": "0"})
        self.assertEqual(
            daemonset["spec"]["updateStrategy"],
            {"type": "RollingUpdate", "rollingUpdate": {"maxUnavailable": "25%"}},
        )
        self.assertTrue(pod["hostPID"])
        self.assertEqual(pod["nodeSelector"], {"kubernetes.io/os": "linux"})
        terms = pod["affinity"]["nodeAffinity"]["requiredDuringSchedulingIgnoredDuringExecution"]
        keys = {term["matchExpressions"][0]["key"] for term in terms["nodeSelectorTerms"]}
        self.assertIn("nvidia.com/gpu.present", keys)
        # EKS Auto Mode labels its GPU nodes under its own prefix, not Karpenter's.
        self.assertIn("eks.amazonaws.com/instance-gpu-manufacturer", keys)
        self.assertIn({"operator": "Exists", "effect": "NoSchedule"}, pod["tolerations"])

        priority_class = find(docs, "PriorityClass", pod["priorityClassName"])
        self.assertEqual(priority_class["preemptionPolicy"], "Never")
        self.assertFalse(priority_class["globalDefault"])

        config = yaml.safe_load(find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"])
        self.assertEqual(config["gpuFaultWatcher"]["metricsBindAddress"], ":9096")
        self.assertEqual(container["ports"][0]["containerPort"], 9096)

    def test_cluster_scoped_names_carry_the_release_namespace(self):
        # Two dataplanes in different namespaces can both run the watcher.
        cluster_scoped = {
            "PriorityClass",
            "ClusterRole",
            "ClusterRoleBinding",
            "ValidatingAdmissionPolicy",
            "ValidatingAdmissionPolicyBinding",
        }
        values = {**WATCHER, "singleNamespace": False}
        docs = {
            namespace: [
                d
                for d in watcher_docs(render(values, namespace=namespace))
                if d["kind"] in cluster_scoped
            ]
            for namespace in ("team-a", "team-b")
        }
        names = {
            namespace: {(d["kind"], d["metadata"]["name"]) for d in found}
            for namespace, found in docs.items()
        }
        self.assertEqual({kind for kind, _ in names["team-a"]}, cluster_scoped)
        self.assertFalse(names["team-a"] & names["team-b"])
        for d in docs["team-a"]:
            if d["kind"] == "ValidatingAdmissionPolicyBinding":
                self.assertEqual(d["spec"]["policyName"], d["metadata"]["name"])
            if d["kind"] == "ClusterRoleBinding":
                self.assertEqual(d["roleRef"]["name"], d["metadata"]["name"])

    def test_config_reaches_the_agent_section(self):
        # `nodeagent run` reads one file with a section for each component, with the
        # flytestdlib accessor that ignores unknown keys.
        settings = {
            "kmsgPath": "/dev/custom-kmsg",
            "podResourcesSocket": "unix:///run/custom-kubelet/pod-resources/kubelet.sock",
            "stateDir": "/var/lib/custom-watcher",
            "eventsPerSecondPerGPU": 2,
        }
        for tag in ("2026.11.3", "v2026.11.3", "2026.12.0-beta.0", "66d3a483"):
            with self.subTest(tag=tag):
                docs = render(
                    {
                        **watcher(metricsPort=9199, config=settings),
                        "image": {"union": {"tag": tag}},
                    }
                )
                pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
                container = pod["containers"][0]
                self.assertEqual(
                    container["args"], ["nodeagent", "run", "--config", "/etc/union/agent.yaml"]
                )
                config_mount = next(m for m in container["volumeMounts"] if m["name"] == "config")
                config_volume = next(v for v in pod["volumes"] if v["name"] == "config")
                path = Path(container["args"][3]).relative_to(config_mount["mountPath"])
                configmap = find(docs, "ConfigMap", config_volume["configMap"]["name"])
                config = yaml.safe_load(configmap["data"][str(path)])
                self.assertEqual(
                    config["gpuFaultWatcher"],
                    {**settings, "enabled": True, "metricsBindAddress": ":9199"},
                )
                self.assertEqual(config["nodeReadiness"], {"enabled": False})
                self.assertEqual(config["uvolBroker"], {"enabled": False})
                self.assertEqual(
                    container["ports"],
                    [{"name": "gpu-metrics", "containerPort": 9199, "protocol": "TCP"}],
                )
                for probe in ("startupProbe", "livenessProbe", "readinessProbe"):
                    self.assertEqual(container[probe]["httpGet"]["port"], "gpu-metrics")
                volumes = {
                    v["name"]: v["hostPath"]["path"] for v in pod["volumes"] if "hostPath" in v
                }
                mounts = {m["name"]: m["mountPath"] for m in container["volumeMounts"]}
                for name, path in {
                    "kmsg": settings["kmsgPath"],
                    "pod-resources": "/run/custom-kubelet/pod-resources",
                    "gpu-state": settings["stateDir"],
                }.items():
                    self.assertEqual(volumes[name], path)
                    self.assertEqual(mounts[name], path)

    def test_release_without_nodeagent_run_fails(self):
        for tag in ("2026.9.7", "v2026.9.7", "2026.9.12-rc.1"):
            with self.subTest(tag=tag):
                stderr = render({**WATCHER, "image": {"union": {"tag": tag}}}, success=False)
                self.assertIn("unionNodeAgent.enabled needs union image 2026.10.0 or later", stderr)

    def test_watcher_needs_the_release_with_readyz(self):
        # The readiness probe reads the watcher's /readyz, and UnionDPGPUFaultDetected
        # reads union_gpufaultwatcher_last_fault_timestamp_seconds. Both came in 2026.11.3.
        for tag in ("2026.10.0", "2026.11.2", "2026.11.2-2", "v2026.11.2"):
            with self.subTest(tag=tag):
                stderr = render({**WATCHER, "image": {"union": {"tag": tag}}}, success=False)
                self.assertIn(
                    "unionNodeAgent.components.gpuFaultWatcher.enabled needs union image "
                    "2026.11.3 or later",
                    stderr,
                )
        # A prerelease of 2026.11.3 passes, like every gate of the chart.
        docs = render({**WATCHER, "image": {"union": {"tag": "2026.11.3-rc.0"}}})
        self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))
        # The other components keep the agent's minimum.
        docs = render(agent("readiness", "broker", image={"union": {"tag": "2026.10.0"}}))
        self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))

    def test_metrics_port_is_a_whole_tcp_port(self):
        # The probe and container port take it as an integer, and the watcher binds it as
        # written, so both must be the same whole port.
        # PyYAML quotes each of these strings, so Helm reads them as strings.
        for port in (9096.5, 0, 65536, "010", "9096.0", "9096 "):
            with self.subTest(port=port):
                stderr = render(watcher(metricsPort=port), success=False)
                self.assertIn("gpuFaultWatcher.metricsPort must be a whole TCP port", stderr)
        for port in (65535, "65535"):
            with self.subTest(port=port):
                docs = render(watcher(metricsPort=port))
                pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
                ports = [p["containerPort"] for c in pod["containers"] for p in c.get("ports", [])]
                self.assertIn(65535, ports)
                agent_yaml = find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"]
                config = yaml.safe_load(agent_yaml)
                self.assertEqual(config["gpuFaultWatcher"]["metricsBindAddress"], ":65535")

    def test_agent_numbers_are_whole_and_in_range(self):
        # A YAML number may be a float, and a plain int cast would change it silently.
        for values, expected in (
            (
                agent("broker", uvolMountBroker={"enabled": False, "profilerPort": 9.5}),
                "uvolMountBroker.profilerPort must be a whole TCP port",
            ),
            (
                agent("readiness", nodeobserver={"config": {"profilerPort": 70000}}),
                "nodeobserver.config.profilerPort must be a whole TCP port",
            ),
            (
                watcher(startupFailureThreshold=2.5),
                "gpuFaultWatcher.startupFailureThreshold must be a whole number",
            ),
            (
                watcher(priorityClass={"value": 1e10}),
                "gpuFaultWatcher.priorityClass.value must be a whole number",
            ),
            (
                {
                    **agent("readiness"),
                    "unionNodeAgent": {
                        **agent("readiness")["unionNodeAgent"],
                        "priorityClass": {"value": 1.5},
                    },
                },
                "unionNodeAgent.priorityClass.value must be a whole number",
            ),
            (
                watcher(startupFailureThreshold="0"),
                "gpuFaultWatcher.startupFailureThreshold must be a whole number",
            ),
            (
                watcher(priorityClass={"value": "1000.0"}),
                "gpuFaultWatcher.priorityClass.value must be a whole number",
            ),
            # The message shows a quoted number as given.
            (
                watcher(priorityClass={"value": "1000000001"}),
                "gpuFaultWatcher.priorityClass.value must be a whole number from "
                '-2147483648 to 1000000000, not "1000000001"',
            ),
            # A number from a values file reaches the chart as a float, and the message
            # still shows it as written.
            (
                watcher(priorityClass={"value": 1000000001}),
                "gpuFaultWatcher.priorityClass.value must be a whole number from "
                "-2147483648 to 1000000000, not 1000000001.",
            ),
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, render(values, success=False))
        # A quoted whole number renders, as it does for the standalone workloads.
        docs = render(watcher(startupFailureThreshold="30", priorityClass={"value": "-1000"}))
        pod = agent_pod(docs)
        self.assertEqual(pod["containers"][0]["startupProbe"]["failureThreshold"], 30)
        self.assertEqual(find(docs, "PriorityClass", pod["priorityClassName"])["value"], -1000)
        values = agent("broker", uvolMountBroker={"enabled": False, "profilerPort": "10254"})
        values["unionNodeAgent"]["priorityClass"] = {"value": "1000"}
        docs = render(values)
        pod = agent_pod(docs)
        ports = [p["containerPort"] for c in pod["containers"] for p in c.get("ports", [])]
        self.assertIn(10254, ports)
        self.assertEqual(find(docs, "PriorityClass", pod["priorityClassName"])["value"], 1000)
        render(agent("readiness", nodeobserver={"config": {"profilerPort": "10254"}}))

    def test_broker_env_does_not_override_the_agent_env(self):
        # The broker's podEnv follows the chart's env in the shared container, and the
        # last entry of a name wins for every component.
        for others, name in (
            (("readiness",), "KUBE_NODE_NAME"),
            (("readiness",), "LOG_LEVEL"),
            (("gpuFaultWatcher",), "KUBE_NODE_NAME"),
            (("gpuFaultWatcher",), "GPU_FAULT_WATCHER_NODE_EVENTS"),
        ):
            with self.subTest(others=others, name=name):
                values = agent(
                    "broker",
                    *others,
                    uvolMountBroker={"enabled": False, "podEnv": [{"name": name, "value": "x"}]},
                )
                self.assertIn(f"uvolMountBroker.podEnv sets {name}", render(values, success=False))
        # The broker alone keeps its env as before, and other names pass.
        for components, name in ((("broker",), "LOG_LEVEL"), (("broker", "readiness"), "GOGC")):
            with self.subTest(components=components, name=name):
                values = agent(
                    *components,
                    uvolMountBroker={"enabled": False, "podEnv": [{"name": name, "value": "x"}]},
                )
                env = agent_pod(render(values))["containers"][0]["env"]
                self.assertEqual(env[-1], {"name": name, "value": "x"})

    def test_config_change_restarts_the_watcher(self):
        def checksum(values):
            pod = find(render(values), "DaemonSet", "union-node-agent")["spec"]["template"]
            return pod["metadata"]["annotations"]["configChecksum"]

        default = checksum(WATCHER)
        for override in (
            {"metricsPort": 9199},
            {"config": {"stateDir": "/var/lib/custom"}},
            {"config": {"podResourcesSocket": "/run/custom/kubelet.sock"}},
        ):
            with self.subTest(override=override):
                self.assertNotEqual(default, checksum({**WATCHER, "gpuFaultWatcher": {**override}}))

    def test_watcher_account_carries_the_shared_pull_secrets(self):
        # The watcher runs the operator image, which the shared account pulls with these.
        secrets = [{"name": "mirror"}]
        shared = {**WATCHER, "commonServiceAccount": {"imagePullSecrets": secrets}}
        account = find(render(shared), "ServiceAccount", "union-node-agent")
        self.assertEqual(account["imagePullSecrets"], secrets)
        split = {**WATCHER, "commonServiceAccount": {"enabled": False, "imagePullSecrets": secrets}}
        account = find(render(split), "ServiceAccount", "union-node-agent")
        self.assertNotIn("imagePullSecrets", account)

    def test_existing_priority_class_is_used_and_not_created(self):
        docs = render({**WATCHER, "gpuFaultWatcher": {"priorityClassName": "node-low"}})
        pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
        self.assertEqual(pod["priorityClassName"], "node-low")
        self.assertEqual([d for d in watcher_docs(docs) if d["kind"] == "PriorityClass"], [])

    def test_pod_resources_mount_follows_the_socket(self):
        socket = "unix:///run/k3s/pod-resources/kubelet.sock"
        docs = render({**WATCHER, "gpuFaultWatcher": {"config": {"podResourcesSocket": socket}}})
        pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
        volume = next(v for v in pod["volumes"] if v["name"] == "pod-resources")
        self.assertEqual(volume["hostPath"]["path"], "/run/k3s/pod-resources")

    def test_state_dir_is_the_only_writable_host_mount(self):
        docs = render(WATCHER)
        pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
        container = pod["containers"][0]
        self.assertTrue(container["securityContext"]["readOnlyRootFilesystem"])
        host_volumes = {v["name"]: v["hostPath"] for v in pod["volumes"] if "hostPath" in v}
        self.assertEqual(
            host_volumes["gpu-state"],
            {"path": "/var/lib/union/gpufaultwatcher/union", "type": "DirectoryOrCreate"},
        )
        writable = [
            m["name"]
            for m in container["volumeMounts"]
            if m["name"] in host_volumes and not m.get("readOnly")
        ]
        self.assertEqual(writable, ["gpu-state"])
        mount = next(m for m in container["volumeMounts"] if m["name"] == "gpu-state")
        self.assertEqual(mount["mountPath"], "/var/lib/union/gpufaultwatcher/union")
        config = yaml.safe_load(find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"])
        self.assertEqual(
            config["gpuFaultWatcher"]["stateDir"], "/var/lib/union/gpufaultwatcher/union"
        )

    def test_state_dir_defaults_to_one_directory_per_release_namespace(self):
        # Two releases that watch the same node must not share a checkpoint.
        def state(values, namespace):
            docs = render(values, namespace=namespace)
            pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
            volume = next(v for v in pod["volumes"] if v["name"] == "gpu-state")
            mount = next(
                m for m in pod["containers"][0]["volumeMounts"] if m["name"] == "gpu-state"
            )
            config = yaml.safe_load(
                find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"]
            )
            paths = {
                volume["hostPath"]["path"],
                mount["mountPath"],
                config["gpuFaultWatcher"]["stateDir"],
            }
            self.assertEqual(len(paths), 1)
            return paths.pop()

        self.assertEqual(state(WATCHER, "team-a"), "/var/lib/union/gpufaultwatcher/team-a")
        self.assertEqual(state(WATCHER, "team-b"), "/var/lib/union/gpufaultwatcher/team-b")
        custom = {**WATCHER, "gpuFaultWatcher": {"config": {"stateDir": "/var/lib/custom"}}}
        for namespace in ("team-a", "team-b"):
            with self.subTest(namespace=namespace):
                self.assertEqual(state(custom, namespace), "/var/lib/custom")

    def test_priority_class_name_is_not_truncated(self):
        # Truncated to 63 characters, a 47-character namespace and a 63-character
        # namespace that ends in -gpufaultwatcher give the same name.
        short = "a" * 47
        names = set()
        for namespace in (short, short + "-gpufaultwatcher"):
            with self.subTest(namespace=namespace):
                docs = render(WATCHER, namespace=namespace)
                pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
                self.assertEqual(pod["priorityClassName"], namespace + "-gpufaultwatcher")
                self.assertIsNotNone(find(docs, "PriorityClass", pod["priorityClassName"]))
                names.add(pod["priorityClassName"])
        self.assertEqual(len(names), 2)

    def test_invalid_config_fails(self):
        for config, expected in [
            ({"metricsBindAddress": ":1234"}, "gpuFaultWatcher.metricsPort"),
            ({"podResourcesSocket": "kubelet.sock"}, "must be an absolute directory"),
            ({"podResourcesSocket": "unix:///kubelet.sock"}, "must be an absolute directory"),
            ({"stateDir": "var/lib/union"}, "gpuFaultWatcher.config.stateDir"),
            ({"stateDir": "/"}, "gpuFaultWatcher.config.stateDir"),
            ({"stateDir": "//"}, "gpuFaultWatcher.config.stateDir"),
        ]:
            with self.subTest(config=config):
                values = {**WATCHER, "gpuFaultWatcher": {"config": config}}
                self.assertIn(expected, render(values, success=False))

    def test_rbac_writes_node_status_but_never_cordons_or_taints(self):
        # The watcher records events on pods in every namespace, so its events rule
        # stays cluster-wide, with or without readiness.
        expected = [
            {"apiGroups": [""], "resources": ["events"], "verbs": ["create", "patch"]},
            {"apiGroups": ["events.k8s.io"], "resources": ["events"], "verbs": ["create", "patch"]},
            {"apiGroups": [""], "resources": ["pods"], "verbs": ["get", "list", "watch"]},
            {"apiGroups": [""], "resources": ["nodes"], "verbs": ["get"]},
            {"apiGroups": [""], "resources": ["nodes/status"], "verbs": ["patch"]},
        ]
        for values in (WATCHER, agent("readiness", "gpuFaultWatcher")):
            with self.subTest(values=values):
                role = find(render(values), "ClusterRole", "union-gpufaultwatcher")
                self.assertEqual(role["rules"], expected)

    def test_without_cluster_permissions_fails(self):
        # The watcher is privileged, in the host PID namespace and reads and writes
        # cluster-scoped objects, so an install without cluster permissions must not get
        # it silently, with or without its scrape, alerts and dashboard.
        monitoring = {
            "monitoring": {
                "serviceMonitors": {"enabled": True},
                "alerting": {"enabled": True},
                "dashboards": {"enabled": True},
            }
        }
        for values in (
            {"config": {"operator": {"disableClusterPermissions": True}}},
            {"config": {"configOverrides": {"operator": {"disableClusterPermissions": True}}}},
            {"config": {"operator": {"disableClusterPermissions": '{{ print "true" }}'}}},
            # A false explicit value does not hide a true override the operator reads.
            {
                "config": {
                    "operator": {"disableClusterPermissions": "false"},
                    "configOverrides": {"operator": {"disableClusterPermissions": True}},
                }
            },
            # The operator reads the overrides after templating, keys included.
            {
                "config": {
                    "configOverrides": {
                        "operator": {'{{ print "disableClusterPermissions" }}': True}
                    }
                }
            },
        ):
            for extra in ({}, monitoring):
                with self.subTest(values=values, extra=extra):
                    stderr = render({**WATCHER, **extra, **values}, success=False)
                    self.assertIn(
                        "unionNodeAgent.components.gpuFaultWatcher.enabled needs cluster permissions",
                        stderr,
                    )

    def test_values_from_a_chart_without_the_features_render(self):
        # helm upgrade --reuse-values from an older chart keeps values without these maps.
        values = {
            "gpuFaultWatcher": None,
            "unionNodeAgent": None,
            "config": {"gpuQuarantine": None},
        }
        for extra in ({}, {"singleNamespace": False, "proxy": {"gpuNodes": None}}):
            with self.subTest(extra=extra):
                docs = render({**values, **extra})
                self.assertIsNone(find(docs, "DaemonSet", "union-node-agent"))
                self.assertNotIn("gpuQuarantine", operator_config(docs))

    def test_disable_cluster_permissions_is_read_as_the_operator_reads_it(self):
        # A string is templated and read as a boolean, as for the operator's own RBAC.
        for value in ("false", '{{ print "false" }}'):
            with self.subTest(value=value):
                values = {**WATCHER, "config": {"operator": {"disableClusterPermissions": value}}}
                self.assertIsNotNone(find(render(values), "DaemonSet", "union-node-agent"))

    def test_null_operator_override_renders(self):
        # A null operator override reads as no override, as for the operator's own RBAC.
        overrides = {"configOverrides": {"operator": None}}
        for values in (
            {**WATCHER, "config": overrides},
            {**QUARANTINE, "config": {**QUARANTINE["config"], **overrides}},
        ):
            with self.subTest(values=values):
                self.assertIsNotNone(render(values))

    def test_switches_must_be_booleans(self):
        # A quoted "false" is truthy, so it would deploy the privileged watcher.
        for value in ("false", "true"):
            for values, key in (
                ({"unionNodeAgent": {**AGENT, "enabled": value}}, "unionNodeAgent.enabled"),
                (
                    {
                        "unionNodeAgent": {
                            "enabled": True,
                            "components": {"gpuFaultWatcher": {"enabled": value}},
                        }
                    },
                    "unionNodeAgent.components.gpuFaultWatcher.enabled",
                ),
                # Checked also with the agent off, before anyone turns it on.
                (
                    {
                        "unionNodeAgent": {
                            "enabled": False,
                            "components": {"broker": {"enabled": value}},
                        }
                    },
                    "unionNodeAgent.components.broker.enabled",
                ),
            ):
                with self.subTest(value=value, key=key):
                    stderr = render(values, success=False)
                    self.assertIn(f"{key} must be a YAML boolean", stderr)

    def test_the_standalone_switch_is_refused(self):
        # The chart has no standalone watcher, so its old switch must not pass silently.
        stderr = render({"gpuFaultWatcher": {"enabled": True}}, success=False)
        self.assertIn("gpuFaultWatcher.enabled is not supported", stderr)
        self.assertIn("unionNodeAgent.components.gpuFaultWatcher.enabled", stderr)
        # false spells out the old default and still renders.
        self.assertIsNone(
            find(render({"gpuFaultWatcher": {"enabled": False}}), "DaemonSet", "union-node-agent")
        )
        # A quoted "false" is truthy, so it is refused too.
        stderr = render({"gpuFaultWatcher": {"enabled": "false"}}, success=False)
        self.assertIn("gpuFaultWatcher.enabled must be a YAML boolean", stderr)

    def test_unset_agent_settings_fail_with_the_upgrade_fix(self):
        # helm upgrade --reuse-values from a release without these keys leaves them out,
        # and a null removes a default the same way. Each shape needs what it reads, and
        # a scalar may also not be empty.
        everything = agent("readiness", "broker", "gpuFaultWatcher")
        readiness = agent("readiness")["unionNodeAgent"]
        for values, path in (
            ({**WATCHER, "gpuFaultWatcher": None}, "gpuFaultWatcher.maxUnavailable"),
            ({**WATCHER, "gpuFaultWatcher": {"metricsPort": ""}}, "gpuFaultWatcher.metricsPort"),
            (
                {**WATCHER, "gpuFaultWatcher": {"config": {"kmsgPath": ""}}},
                "gpuFaultWatcher.config.kmsgPath",
            ),
            (
                {**WATCHER, "gpuFaultWatcher": {"startupFailureThreshold": ""}},
                "gpuFaultWatcher.startupFailureThreshold",
            ),
            (
                {**WATCHER, "gpuFaultWatcher": {"priorityClass": {"value": ""}}},
                "gpuFaultWatcher.priorityClass.value",
            ),
            ({**WATCHER, "gpuFaultWatcher": {"affinity": None}}, "gpuFaultWatcher.affinity"),
            ({**WATCHER, "gpuFaultWatcher": {"config": None}}, "gpuFaultWatcher.config.kmsgPath"),
            (
                agent(
                    "readiness",
                    unionNodeAgent={**readiness, "priorityClass": None},
                ),
                "unionNodeAgent.priorityClass.value",
            ),
            (
                {
                    **everything,
                    "unionNodeAgent": {**everything["unionNodeAgent"], "maxUnavailable": None},
                },
                "unionNodeAgent.maxUnavailable",
            ),
        ):
            with self.subTest(path=path):
                stderr = render(values, success=False)
                self.assertIn(f"{path} is unset", stderr)
                self.assertIn("--reset-then-reuse-values", stderr)
                # An empty list or map passes, so only a scalar can be "empty".
                scalar = not path.endswith(("affinity", "tolerations", "resources"))
                self.assertEqual(f"{path} is unset or empty" in stderr, scalar)
        # The watcher-only budget is not read next to other components, and the priority
        # value not when the values name an existing class. A null node cache is off.
        for values in (
            agent("broker", uvolMountBroker={"enabled": False, "nodeCache": None}),
            {**everything, "gpuFaultWatcher": {"maxUnavailable": None}},
            agent(
                "readiness",
                unionNodeAgent={
                    **readiness,
                    "priorityClassName": "system-node-critical",
                    "priorityClass": None,
                },
            ),
            {
                **WATCHER,
                "gpuFaultWatcher": {
                    "priorityClassName": "system-node-critical",
                    "priorityClass": None,
                },
            },
        ):
            with self.subTest(values=values):
                self.assertIsNotNone(find(render(values), "DaemonSet", "union-node-agent"))
        standalone = render({"uvolMountBroker": {"enabled": True, "nodeCache": None}})
        self.assertIsNotNone(find(standalone, "DaemonSet", "union-uvol-broker"))

    def test_watcher_alone_needs_a_required_node_selector_term(self):
        required = "requiredDuringSchedulingIgnoredDuringExecution"
        for affinity in (
            {"nodeAffinity": None},
            {"nodeAffinity": {required: None}},
            {"nodeAffinity": {required: {"nodeSelectorTerms": []}}},
            {"nodeAffinity": {required: {"nodeSelectorTerms": None}}},
        ):
            with self.subTest(affinity=affinity):
                stderr = render(
                    {**WATCHER, "gpuFaultWatcher": {"affinity": affinity}}, success=False
                )
                self.assertIn("gpuFaultWatcher.affinity needs at least one term", stderr)
        term = {"matchExpressions": [{"key": "gpu", "operator": "Exists"}]}
        custom = {"nodeAffinity": {required: {"nodeSelectorTerms": [term]}}}
        docs = render({**WATCHER, "gpuFaultWatcher": {"affinity": custom}})
        pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]["spec"]
        self.assertEqual(pod["affinity"]["nodeAffinity"][required]["nodeSelectorTerms"], [term])
        # Next to another component the watcher affinity is not read, and empty
        # tolerations and resources are allowed with the watcher alone.
        everything = agent("readiness", "gpuFaultWatcher")
        for values in (
            {**everything, "gpuFaultWatcher": {"affinity": {"nodeAffinity": None}}},
            {**WATCHER, "gpuFaultWatcher": {"tolerations": [], "resources": {}}},
        ):
            with self.subTest(values=values):
                self.assertIsNotNone(find(render(values), "DaemonSet", "union-node-agent"))

    def test_single_namespace_renders_no_watcher_objects(self):
        docs = render({"singleNamespace": True})
        self.assertEqual(watcher_docs(docs), [])
        for kind in ("DaemonSet", "ClusterRole", "ClusterRoleBinding"):
            self.assertIsNone(find(docs, kind, "union-gpufaultwatcher"))
        self.assertIsNone(find(docs, "PriorityClass", "gpu-test-gpufaultwatcher"))
        self.assertFalse(
            [
                d
                for d in docs
                if d["kind"].startswith("ValidatingAdmissionPolicy")
                and "own-node" in d["metadata"]["name"]
            ]
        )

    def test_global_pod_labels_reach_the_watcher_pods(self):
        docs = render({**WATCHER, "additionalPodLabels": {"team": "gpu", "cost-center": "ml"}})
        daemonset = find(docs, "DaemonSet", "union-node-agent")
        labels = daemonset["spec"]["template"]["metadata"]["labels"]
        self.assertEqual(labels["team"], "gpu")
        self.assertEqual(labels["cost-center"], "ml")
        self.assertTrue(daemonset["spec"]["selector"]["matchLabels"].items() <= labels.items())

    def test_admission_policies_hold_the_watcher_to_its_own_node_from_kubernetes_1_30(self):
        names = OWN_NODE_POLICIES
        opted_out = {"unionNodeAgent": {**AGENT, "restrictNodeWrites": False}}
        for docs in (
            render(WATCHER, "1.29.0"),
            render(WATCHER, "1.30.0", admission_policy_api=False),
            render(opted_out, "1.30.0"),
        ):
            for name in names:
                for kind in ("ValidatingAdmissionPolicy", "ValidatingAdmissionPolicyBinding"):
                    self.assertIsNone(find(docs, kind, name))
        docs = render(WATCHER, "1.30.0")
        for name in names:
            with self.subTest(name=name):
                policy = find(docs, "ValidatingAdmissionPolicy", name)
                self.assertIn(
                    "system:serviceaccount:union:union-node-agent",
                    policy["spec"]["matchConditions"][0]["expression"],
                )
                binding = find(docs, "ValidatingAdmissionPolicyBinding", name)
                self.assertEqual(binding["spec"]["policyName"], name)
                self.assertEqual(binding["spec"]["validationActions"], ["Deny"])
        events = find(docs, "ValidatingAdmissionPolicy", names[1])["spec"]
        self.assertEqual(events["matchConstraints"]["matchPolicy"], "Equivalent")
        self.assertEqual(events["matchConstraints"]["resourceRules"][0]["resources"], ["events"])
        validation = events["validations"][0]["expression"]
        for field in ("variables.instance", "variables.host"):
            self.assertIn(field, validation)
        # An update must also leave alone events reported from another node.
        update = events["validations"][1]["expression"]
        for field in ("variables.oldInstance", "variables.oldHost"):
            self.assertIn(field, update)
        # A token that names no node is refused, not let through.
        for name in names:
            with self.subTest(name=name):
                policy = find(docs, "ValidatingAdmissionPolicy", name)["spec"]
                self.assertEqual(policy["variables"][0]["name"], "node")
                self.assertTrue(
                    policy["validations"][0]["expression"].startswith('variables.node != ""')
                )
        role = find(docs, "ClusterRole", "union-gpufaultwatcher")
        self.assertEqual(rules_for(role, "events"), {"create", "patch"})

    def test_policies_can_be_installed_before_the_agent(self):
        preinstall = {"unionNodeAgent": {"preinstallAdmissionPolicies": True}}
        kinds = ("ValidatingAdmissionPolicy", "ValidatingAdmissionPolicyBinding")

        def policies(docs):
            return [d for d in docs if d["kind"] in kinds]

        # Off by default: the agent off renders no policies.
        self.assertEqual(policies(render({}, "1.30.0")), [])
        # On with the agent off: both policies and bindings, named by namespace, so two
        # releases in two namespaces do not collide.
        policy_names = [(kind, name) for kind in kinds for name in ("status", "events")]
        names = {}
        for namespace in ("team-a", "team-b"):
            docs = render(preinstall, "1.30.0", namespace=namespace)
            self.assertIsNone(find(docs, "DaemonSet", "union-node-agent"))
            names[namespace] = {(d["kind"], d["metadata"]["name"]) for d in policies(docs)}
            self.assertEqual(
                names[namespace],
                {(kind, f"{namespace}-node-agent-own-node-{name}") for kind, name in policy_names},
            )
        self.assertFalse(names["team-a"] & names["team-b"])

        # The value adds only the 2 policies and 2 bindings to the agent-off render.
        def objects(docs):
            return [(d["kind"], d["metadata"]["name"]) for d in docs]

        added = list(objects(render(preinstall, "1.30.0")))
        for item in objects(render({}, "1.30.0")):
            added.remove(item)
        self.assertCountEqual(
            added, [(kind, f"union-node-agent-own-node-{name}") for kind, name in policy_names]
        )
        # The pre-installed node policy holds the agent as it does with the agent on.
        status = find(
            render(preinstall, "1.30.0"), "ValidatingAdmissionPolicy", OWN_NODE_POLICIES[0]
        )["spec"]
        self.assertTrue(node_write_allowed(status, "n1", "uid-1", "n1", "uid-1"))
        self.assertFalse(node_write_allowed(status, "n1", "uid-1", "n1", "uid-2"))
        # With the agent on the value changes nothing.
        on = {**WATCHER, "unionNodeAgent": {**AGENT, "preinstallAdmissionPolicies": True}}
        self.assertEqual(policies(render(on, "1.30.0")), policies(render(WATCHER, "1.30.0")))
        # It has no effect with restrictNodeWrites false or where the API is not served,
        # and the render does not fail.
        opted_out = {
            "unionNodeAgent": {"preinstallAdmissionPolicies": True, "restrictNodeWrites": False}
        }
        for label, docs in (
            ("restrictNodeWrites false", render(opted_out, "1.30.0")),
            ("no API", render(preinstall, "1.30.0", admission_policy_api=False)),
            ("Kubernetes 1.29", render(preinstall, "1.29.0")),
        ):
            with self.subTest(case=label):
                self.assertEqual(policies(docs), [])
        # A quoted value is refused, as for restrictNodeWrites.
        stderr = render({"unionNodeAgent": {"preinstallAdmissionPolicies": "true"}}, success=False)
        self.assertIn("unionNodeAgent.preinstallAdmissionPolicies must be a YAML boolean", stderr)

    def test_preinstalled_policies_refuse_another_workload_on_the_agent_account(self):
        # The policies match the agent's account, so another workload on it would have its
        # node and event writes held, as the quarantine operator's node patches would be.
        pod = {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": "custom"}}
        pod["spec"] = {"serviceAccountName": "union-node-agent", "containers": [{"name": "c"}]}
        operator = {**QUARANTINE, "operator": {"serviceAccount": {"name": "union-node-agent"}}}
        preinstall = {"unionNodeAgent": {"preinstallAdmissionPolicies": True}}
        for label, values, sharer in (
            (
                "extraObjects",
                {"extraObjects": [pod]},
                "extraObjects Pod custom at spec.serviceAccountName",
            ),
            ("quarantine operator", operator, "the operator"),
        ):
            with self.subTest(case=label):
                stderr = render({**values, **preinstall}, "1.30.0", success=False)
                self.assertIn(
                    f"{sharer} also runs as union-node-agent, the service account of the "
                    "Union node agent, and the agent's admission policies would hold its node "
                    "and event writes",
                    stderr,
                )
                # Without the value, nothing new is refused.
                self.assertIsNotNone(render(values, "1.30.0"))

    def test_node_policy_refuses_a_replacement_node_with_the_same_name(self):
        # Kubernetes does not check a pod-bound token's node claims against the Node, so
        # a token from a deleted node must not write a new node with its name.
        docs = render(WATCHER, "1.30.0")
        policy = find(docs, "ValidatingAdmissionPolicy", OWN_NODE_POLICIES[0])["spec"]
        for label, token_node, token_uid, node, uid, allowed in (
            ("own node", "n1", "uid-1", "n1", "uid-1", True),
            ("replacement with the same name", "n1", "uid-1", "n1", "uid-2", False),
            ("another node", "n1", "uid-1", "n2", "uid-1", False),
            ("token without a UID", "n1", None, "n1", "uid-1", False),
            ("token without a node", None, None, "n1", "uid-1", False),
        ):
            with self.subTest(case=label):
                self.assertEqual(
                    node_write_allowed(policy, token_node, token_uid, node, uid), allowed
                )

    def test_admission_policy_holds_readiness_node_updates_to_its_own_node(self):
        # Readiness shares the account and updates its node to remove a startup taint.
        docs = render(agent("readiness", "gpuFaultWatcher"), "1.30.0")
        role = find(docs, "ClusterRole", "union-node-agent-cluster-write")
        self.assertEqual(rules_for(role, "nodes"), {"update"})
        status = find(docs, "ValidatingAdmissionPolicy", "union-node-agent-own-node-status")
        rule = status["spec"]["matchConstraints"]["resourceRules"][0]
        self.assertEqual(rule["operations"], ["UPDATE"])
        self.assertEqual(rule["resources"], ["nodes", "nodes/status"])
        self.assertEqual(
            status["spec"]["validations"][0]["expression"],
            'variables.node != "" && variables.node == object.metadata.name',
        )

    def test_admission_policies_hold_readiness_alone(self):
        # Readiness updates its node and records events on it, so it gets the policies
        # without the watcher.
        readiness = agent("readiness")
        opted_out = agent("readiness")
        opted_out["unionNodeAgent"]["restrictNodeWrites"] = False
        docs = render(readiness, "1.30.0")
        for name in OWN_NODE_POLICIES:
            with self.subTest(name=name):
                policy = find(docs, "ValidatingAdmissionPolicy", name)
                self.assertEqual(
                    policy["metadata"]["labels"]["app.kubernetes.io/name"], "union-node-agent"
                )
                self.assertEqual(
                    policy["spec"]["matchConditions"],
                    [
                        {
                            "name": "node-agent-service-account",
                            "expression": "request.userInfo.username == "
                            '"system:serviceaccount:union:union-node-agent"',
                        }
                    ],
                )
                self.assertNotIn("watcher", json.dumps(policy["spec"]["validations"]))
                binding = find(docs, "ValidatingAdmissionPolicyBinding", name)
                self.assertEqual(binding["spec"]["policyName"], name)
        # Readiness updates its own node to remove the startup taint.
        status = find(docs, "ValidatingAdmissionPolicy", OWN_NODE_POLICIES[0])["spec"]
        rule = status["matchConstraints"]["resourceRules"][0]
        self.assertEqual(rule["operations"], ["UPDATE"])
        self.assertEqual(rule["resources"], ["nodes", "nodes/status"])
        # Readiness creates events on its node with source.host set to the node and no
        # reportingInstance, which the reporter rule accepts.
        events = find(docs, "ValidatingAdmissionPolicy", OWN_NODE_POLICIES[1])["spec"]
        self.assertEqual(
            events["matchConstraints"]["resourceRules"][0]["operations"], ["CREATE", "UPDATE"]
        )
        self.assertEqual(events["validations"][0]["expression"], EVENT_REPORTER_RULE)
        # The policies are left out where they cannot render or are turned off, and the
        # render does not fail, also with singleNamespace.
        for label, values, kube_version, api in (
            ("no API", readiness, "1.30.0", False),
            ("Kubernetes 1.29", readiness, "1.29.0", True),
            ("opted out", opted_out, "1.30.0", True),
            ("singleNamespace, no API", agent("readiness", singleNamespace=True), "1.30.0", False),
            ("singleNamespace, opted out", {**opted_out, "singleNamespace": True}, "1.30.0", True),
            ("broker alone", agent("broker"), "1.30.0", True),
        ):
            with self.subTest(case=label):
                docs = render(values, kube_version, admission_policy_api=api)
                self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))
                for name in OWN_NODE_POLICIES:
                    for kind in ("ValidatingAdmissionPolicy", "ValidatingAdmissionPolicyBinding"):
                        self.assertIsNone(find(docs, kind, name))
        docs = render(agent("readiness", singleNamespace=True))
        for name in OWN_NODE_POLICIES:
            self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicy", name))
        # With singleNamespace in default, readiness gets no event grant there, and the
        # events policy still refuses events about a node.
        docs = render(agent("readiness", singleNamespace=True), namespace="default")
        self.assertEqual(
            default_namespace_events(docs, "default-node-agent-node-events"), (None, None)
        )
        events = find(docs, "ValidatingAdmissionPolicy", "default-node-agent-own-node-events")
        self.assertIn(NO_NODE_EVENTS_RULE, [v["expression"] for v in events["spec"]["validations"]])

    def test_events_policy_holds_node_events_to_the_own_node(self):
        # The reporter fields alone let a token from one node record an event about
        # another node, so an event about a node must name the token's node.
        for label, values in (
            ("watcher", {"singleNamespace": False, **WATCHER}),
            ("readiness", agent("readiness")),
            ("watcher with singleNamespace", {"singleNamespace": True, **WATCHER}),
        ):
            with self.subTest(case=label):
                events = find(render(values), "ValidatingAdmissionPolicy", OWN_NODE_POLICIES[1])
                variables = {v["name"]: v["expression"] for v in events["spec"]["variables"]}
                self.assertIn("object.involvedObject.name", variables["targetName"])
                self.assertIn("oldObject.involvedObject.name", variables["oldTargetName"])
                rule = [
                    v for v in events["spec"]["validations"] if v["expression"] == NODE_EVENT_RULE
                ]
                self.assertEqual(len(rule), 1)
                self.assertEqual(rule[0]["reason"], "Forbidden")

    def test_all_components_outside_single_namespace(self):
        docs = render(agent("readiness", "broker", "gpuFaultWatcher"), "1.30.0")
        for name in OWN_NODE_POLICIES:
            self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicy", name))
            self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicyBinding", name))
        role = find(docs, "ClusterRole", "union-gpufaultwatcher")
        self.assertEqual(rules_for(role, "events"), {"create", "patch"})
        self.assertEqual(
            default_namespace_events(docs, "union-node-agent-node-events"), (None, None)
        )

    def test_restrict_node_writes_is_on_unless_set_to_false(self):
        names = OWN_NODE_POLICIES
        # A release upgraded with --reuse-values from a chart without the key has no
        # value at all, and a null removes the default.
        with tempfile.TemporaryDirectory() as directory:
            chart = Path(directory) / "dataplane"
            shutil.copytree(CHART, chart)
            defaults = chart / "values.yaml"
            text = defaults.read_text()
            self.assertEqual(text.count("  restrictNodeWrites: true\n"), 1)
            defaults.write_text(text.replace("  restrictNodeWrites: true\n", ""))
            missing = render(WATCHER, "1.30.0", chart=chart)
        null = render({"unionNodeAgent": {**AGENT, "restrictNodeWrites": None}}, "1.30.0")
        opted_out = render({"unionNodeAgent": {**AGENT, "restrictNodeWrites": False}}, "1.30.0")
        for name in names:
            with self.subTest(name=name):
                for docs in (missing, null):
                    self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicy", name))
                    self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicyBinding", name))
                self.assertIsNone(find(opted_out, "ValidatingAdmissionPolicy", name))

    def test_restrict_node_writes_must_be_a_boolean(self):
        # A quoted "false" is truthy, so it would keep the policies it means to remove.
        for value in ("false", "true"):
            with self.subTest(value=value):
                for label, values in (
                    ("watcher", {"unionNodeAgent": {**AGENT, "restrictNodeWrites": value}}),
                    ("readiness", agent("readiness")),
                    ("broker", agent("broker")),
                    ("agent off", {"unionNodeAgent": {"restrictNodeWrites": value}}),
                ):
                    with self.subTest(case=label):
                        values["unionNodeAgent"]["restrictNodeWrites"] = value
                        stderr = render(values, "1.30.0", success=False)
                        self.assertIn(
                            "unionNodeAgent.restrictNodeWrites must be a YAML boolean", stderr
                        )
        # A missing unionNodeAgent map, as after --reuse-values from an older chart,
        # still renders.
        with tempfile.TemporaryDirectory() as directory:
            chart = Path(directory) / "dataplane"
            shutil.copytree(CHART, chart)
            defaults = chart / "values.yaml"
            text = defaults.read_text()
            start = text.index("\nunionNodeAgent:\n")
            end = text.index("\n# -- GPU fault watcher settings.")
            defaults.write_text(text[:start] + text[end:])
            docs = render(chart=chart)
        self.assertIsNone(find(docs, "DaemonSet", "union-node-agent"))


class GpuFaultWatcherSingleNamespaceTest(unittest.TestCase):
    SINGLE = {"singleNamespace": True, **WATCHER}

    def test_renders_with_narrow_grants_and_no_broad_cluster_role(self):
        docs = render(self.SINGLE)
        self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))
        self.assertIsNone(find(docs, "ClusterRole", "union-gpufaultwatcher"))
        self.assertIsNone(find(docs, "ClusterRoleBinding", "union-gpufaultwatcher"))
        read = find(docs, "ClusterRole", "union-node-agent-cluster-read")
        self.assertEqual(rules_for(read, "nodes"), {"get"})
        self.assertEqual(rules_for(read, "pods"), {"list", "watch"})
        self.assertEqual(
            {r for rule in read["rules"] for r in rule["resources"]}, {"nodes", "pods"}
        )
        write = find(docs, "ClusterRole", "union-node-agent-cluster-write")
        self.assertEqual(
            write["rules"], [{"apiGroups": [""], "resources": ["nodes/status"], "verbs": ["patch"]}]
        )
        for name in ("union-node-agent-cluster-read", "union-node-agent-cluster-write"):
            with self.subTest(name=name):
                binding = find(docs, "ClusterRoleBinding", name)
                self.assertEqual(
                    [(s["name"], s["namespace"]) for s in binding["subjects"]],
                    [("union-node-agent", "union")],
                )
        # Events are written only in the release namespace. The watcher gets no grant in
        # default, where Kubernetes keeps the events of a node, and records none there.
        events = [
            d
            for d in docs
            if d["kind"] == "Role"
            and "events" in {r for rule in d["rules"] for r in rule["resources"]}
            and "node-agent" in d["metadata"]["name"]
        ]
        self.assertEqual(
            sorted((d["metadata"]["namespace"], d["metadata"]["name"]) for d in events),
            [("union", "union-node-agent-comp-ns-write")],
        )
        self.assertEqual(rules_for(events[0], "events"), {"create", "patch"})
        self.assertEqual(
            [d for d in watcher_docs(docs) if d["metadata"].get("namespace") == "default"], []
        )

    def test_node_events_are_off(self):
        env = watcher_env(render(self.SINGLE))
        self.assertEqual(env.get("GPU_FAULT_WATCHER_NODE_EVENTS"), "false")
        # The other mode keeps its node events.
        env = watcher_env(render({"singleNamespace": False, **WATCHER}))
        self.assertNotIn("GPU_FAULT_WATCHER_NODE_EVENTS", env)

    def test_events_policy_refuses_events_on_nodes(self):
        # An older watcher ignores GPU_FAULT_WATCHER_NODE_EVENTS, and in default its event
        # grant meets the events of nodes, so the policy refuses events about a node.
        for namespace in ("union", "default"):
            with self.subTest(namespace=namespace):
                docs = render(self.SINGLE, namespace=namespace)
                events = find(
                    docs,
                    "ValidatingAdmissionPolicy",
                    f"{namespace}-node-agent-own-node-events",
                )["spec"]
                variables = {v["name"]: v["expression"] for v in events["variables"]}
                self.assertIn("object.involvedObject.kind", variables["target"])
                self.assertIn("oldObject.involvedObject.kind", variables["oldTarget"])
                self.assertIn(
                    'variables.target != "Node" && variables.oldTarget != "Node"',
                    [v["expression"] for v in events["validations"]],
                )
        # The other mode records node events on its own node, so its policy does not
        # refuse them all.
        docs = render({"singleNamespace": False, **WATCHER})
        events = find(docs, "ValidatingAdmissionPolicy", "union-node-agent-own-node-events")
        self.assertNotIn(
            NO_NODE_EVENTS_RULE, [v["expression"] for v in events["spec"]["validations"]]
        )

    def test_admission_policies_always_render(self):
        names = OWN_NODE_POLICIES
        # The API alone decides in this mode, since a cluster that serves it runs 1.30 or
        # later.
        for kube_version in ("1.30.0", "1.29.0"):
            docs = render(self.SINGLE, kube_version)
            for name in names:
                with self.subTest(kube_version=kube_version, name=name):
                    self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicy", name))
                    self.assertIsNotNone(find(docs, "ValidatingAdmissionPolicyBinding", name))

    def test_without_the_admission_policy_api_fails(self):
        # The policies hold the node writes of the watcher to its own node, so this mode
        # does not go without them.
        stderr = render(self.SINGLE, "1.30.0", success=False, admission_policy_api=False)
        self.assertIn(
            "unionNodeAgent.components.gpuFaultWatcher.enabled with singleNamespace needs a cluster that serves "
            "admissionregistration.k8s.io/v1 ValidatingAdmissionPolicy",
            stderr,
        )
        # The other mode still renders the watcher without them.
        docs = render({"singleNamespace": False, **WATCHER}, admission_policy_api=False)
        self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))
        self.assertIsNone(
            find(docs, "ValidatingAdmissionPolicy", "union-node-agent-own-node-status")
        )

    def test_restrict_node_writes_false_fails(self):
        values = {"singleNamespace": True, "unionNodeAgent": {**AGENT, "restrictNodeWrites": False}}
        stderr = render(values, success=False)
        self.assertIn(
            "unionNodeAgent.restrictNodeWrites: false is not allowed with singleNamespace", stderr
        )
        # A null means the default, true.
        values["unionNodeAgent"]["restrictNodeWrites"] = None
        self.assertIsNotNone(find(render(values), "DaemonSet", "union-node-agent"))

    def test_low_privilege_is_the_same_mode(self):
        docs = render({"singleNamespace": None, "low_privilege": True, **WATCHER})
        self.assertIsNone(find(docs, "ClusterRole", "union-gpufaultwatcher"))
        self.assertIsNotNone(find(docs, "ClusterRole", "union-node-agent-cluster-write"))

    def test_quarantine_still_fails(self):
        for on in (True, False):
            with self.subTest(watcher=on):
                values = {
                    **QUARANTINE,
                    **(WATCHER if on else {}),
                    "singleNamespace": True,
                }
                stderr = render(values, success=False)
                self.assertIn(
                    "config.gpuQuarantine.enabled needs the operator's cluster permissions", stderr
                )


def daemonset_containers(docs):
    for d in docs:
        if d["kind"] == "DaemonSet":
            for container in d["spec"]["template"]["spec"]["containers"]:
                yield d["metadata"]["name"], d["spec"]["template"]["spec"], container


TOKEN_MOUNT = {
    "name": "the service account token",
    "mountPath": "/var/run/secrets/kubernetes.io/serviceaccount",
}


def nested_in_bidirectional(pod, container):
    """The mounts of a container, the token Kubernetes adds included, that sit inside
    one of its Bidirectional mounts."""
    nested = []
    mounts = container.get("volumeMounts", [])
    if pod.get("automountServiceAccountToken") is not False:
        mounts = [*mounts, TOKEN_MOUNT]
    for outer in mounts:
        if outer.get("mountPropagation") != "Bidirectional":
            continue
        root = outer["mountPath"].rstrip("/")
        for inner in mounts:
            path = inner["mountPath"].rstrip("/")
            if inner is not outer and (path == root or path.startswith(root + "/")):
                nested.append((inner["name"], outer["name"]))
    return nested


def agent_pod(docs):
    daemonset = find(docs, "DaemonSet", "union-node-agent")
    return daemonset["spec"]["template"]["spec"] if daemonset else None


# Every agent shape the tests render, and the default chart.
AGENT_SHAPES = {
    "default": {},
    "watcher only": agent("gpuFaultWatcher"),
    "broker only": agent("broker"),
    "readiness only": agent("readiness"),
    "readiness and broker": agent("readiness", "broker"),
    "readiness and watcher": agent("readiness", "gpuFaultWatcher"),
    "broker and watcher": agent("broker", "gpuFaultWatcher"),
    "readiness, broker and watcher": agent("readiness", "broker", "gpuFaultWatcher"),
    "broker and watcher, socket outside the kubelet dir": agent(
        "broker",
        "gpuFaultWatcher",
        gpuFaultWatcher={
            "config": {"podResourcesSocket": "unix:///run/pod-resources/kubelet.sock"}
        },
    ),
    "broker and watcher, relocated kubelet dir": agent(
        "broker",
        "gpuFaultWatcher",
        uvolMountBroker={"enabled": False, "kubeletDir": "/var/lib/k0s/kubelet"},
        gpuFaultWatcher={
            "config": {
                "podResourcesSocket": "unix:///var/lib/k0s/kubelet/pod-resources/kubelet.sock"
            }
        },
    ),
}


class NodeAgentTest(unittest.TestCase):
    def test_off_by_default(self):
        docs = render()
        self.assertIsNone(find(docs, "DaemonSet", "union-node-agent"))
        self.assertIsNone(find(docs, "ConfigMap", "union-node-agent"))
        self.assertIsNone(find(docs, "ServiceAccount", "union-node-agent"))
        # The standalone broker keeps its default.
        self.assertIsNotNone(find(docs, "DaemonSet", "union-uvol-broker"))

    def test_no_mount_is_nested_in_a_bidirectional_mount(self):
        # A mount inside a Bidirectional mount propagates back to the host and is copied
        # onto every earlier copy on each container start. On a dogfood node this reached
        # 32767 stacked pod-resources mounts and stopped containerd (unionai/cloud#20167).
        for shape, values in AGENT_SHAPES.items():
            docs = render(values)
            for name, pod, container in daemonset_containers(docs):
                with self.subTest(shape=shape, daemonset=name):
                    self.assertEqual(nested_in_bidirectional(pod, container), [])

    def test_broker_and_watcher_share_the_kubelet_mount(self):
        for shape in ("broker and watcher", "readiness, broker and watcher"):
            with self.subTest(shape=shape):
                docs = render(AGENT_SHAPES[shape])
                pod = agent_pod(docs)
                container = pod["containers"][0]
                names = {m["name"] for m in container["volumeMounts"]}
                self.assertNotIn("pod-resources", names)
                self.assertNotIn("pod-resources", {v["name"] for v in pod["volumes"]})
                kubelet = next(m for m in container["volumeMounts"] if m["name"] == "kubelet-dir")
                self.assertEqual(kubelet["mountPropagation"], "Bidirectional")
                config = yaml.safe_load(
                    find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"]
                )
                socket = config["gpuFaultWatcher"]["podResourcesSocket"].removeprefix("unix://")
                self.assertTrue(socket.startswith(kubelet["mountPath"] + "/"))

    def test_watcher_keeps_its_own_read_only_pod_resources_mount(self):
        for shape, path in (
            ("watcher only", "/var/lib/kubelet/pod-resources"),
            ("broker and watcher, socket outside the kubelet dir", "/run/pod-resources"),
        ):
            with self.subTest(shape=shape):
                container = agent_pod(render(AGENT_SHAPES[shape]))["containers"][0]
                mount = next(m for m in container["volumeMounts"] if m["name"] == "pod-resources")
                self.assertEqual(mount["mountPath"], path)
                self.assertTrue(mount["readOnly"])
                self.assertNotIn("mountPropagation", mount)

    def test_privileges_follow_the_components(self):
        for shape, values in AGENT_SHAPES.items():
            if shape == "default":
                continue
            components = values["unionNodeAgent"]["components"]
            with self.subTest(shape=shape):
                pod = agent_pod(render(values))
                security = pod["containers"][0]["securityContext"]
                self.assertEqual(pod.get("hostPID", False), "gpuFaultWatcher" in components)
                self.assertEqual(
                    security.get("privileged", False),
                    "broker" in components or "gpuFaultWatcher" in components,
                )
                self.assertTrue(security["readOnlyRootFilesystem"])
                # Only the broker and the watcher open root-owned devices. Readiness alone
                # runs as the image's non-root user (65532).
                if security.get("privileged"):
                    self.assertEqual(security["runAsUser"], 0)
                    self.assertNotIn("runAsNonRoot", security)
                else:
                    # The restricted Pod Security level.
                    self.assertIs(security["runAsNonRoot"], True)
                    self.assertIs(security["allowPrivilegeEscalation"], False)
                    self.assertEqual(security["capabilities"], {"drop": ["ALL"]})
                    for context in (security, pod.get("securityContext", {})):
                        self.assertNotIn("runAsUser", context)
                if set(components) == {"readiness"}:
                    self.assertEqual([v for v in pod["volumes"] if "hostPath" in v], [])

    def test_readiness_probe_follows_the_components(self):
        # With the watcher, its /readyz also includes the broker's registration, so a
        # watcher whose informer never syncs keeps the pod not ready in every shape.
        for shape, port in (
            ("watcher only", "gpu-metrics"),
            ("broker and watcher", "gpu-metrics"),
            ("readiness and watcher", "gpu-metrics"),
            ("readiness, broker and watcher", "gpu-metrics"),
            ("broker only", "metrics"),
            ("readiness and broker", "metrics"),
            ("readiness only", None),
        ):
            with self.subTest(shape=shape):
                container = agent_pod(render(AGENT_SHAPES[shape]))["containers"][0]
                probe = container.get("readinessProbe")
                if port is None:
                    self.assertIsNone(probe)
                else:
                    self.assertEqual(probe["httpGet"], {"path": "/readyz", "port": port})

    def test_watcher_only_takes_the_watcher_placement(self):
        pod = agent_pod(render(AGENT_SHAPES["watcher only"]))
        self.assertIn("nodeAffinity", pod["affinity"])
        mixed = agent_pod(render(AGENT_SHAPES["broker and watcher"]))
        self.assertNotIn("affinity", mixed)
        self.assertEqual(mixed["tolerations"], [{"operator": "Exists"}])
        self.assertEqual(mixed["priorityClassName"], "union-union-node-agent")
        self.assertNotIn("livenessProbe", mixed["containers"][0])

    def test_more_invalid_shapes_fail(self):
        for values, expected in (
            # A typo must not turn a watcher-only agent into a mixed one on CPU nodes.
            (
                {
                    "unionNodeAgent": {
                        **AGENT,
                        "components": {**AGENT["components"], "borker": {"enabled": True}},
                    }
                },
                "unionNodeAgent.components.borker is not a component",
            ),
            (
                agent("broker", "gpuFaultWatcher", gpuFaultWatcher={"metricsPort": 10254}),
                "uvolMountBroker.profilerPort and gpuFaultWatcher.metricsPort are both 10254",
            ),
            # Without the broker, readiness serves its profiler on 10254 by default.
            (
                agent("readiness", "gpuFaultWatcher", gpuFaultWatcher={"metricsPort": 10254}),
                "nodeobserver.config.profilerPort and gpuFaultWatcher.metricsPort are both 10254",
            ),
            (
                agent(
                    "readiness",
                    "gpuFaultWatcher",
                    nodeobserver={"config": {"profilerPort": 9096}},
                ),
                "nodeobserver.config.profilerPort and gpuFaultWatcher.metricsPort are both 9096",
            ),
            (
                agent(
                    "broker", uvolMountBroker={"enabled": False, "kubeletDir": "var/lib/kubelet"}
                ),
                "uvolMountBroker.kubeletDir must be an absolute directory",
            ),
            (
                agent("broker", uvolMountBroker={"enabled": False, "kubeletDir": "/"}),
                "uvolMountBroker.kubeletDir must be an absolute directory",
            ),
            (
                agent("broker", uvolMountBroker={"enabled": False, "socketDir": "uvol"}),
                "uvolMountBroker.socketDir must be an absolute directory",
            ),
            (
                agent("broker", uvolMountBroker={"enabled": False, "socketDir": "/"}),
                "uvolMountBroker.socketDir must be an absolute directory",
            ),
            (
                agent("broker", uvolMountBroker={"enabled": False, "stateDir": "/"}),
                "uvolMountBroker.stateDir must be an absolute directory",
            ),
            # The standalone broker has the same host directories.
            (
                {"uvolMountBroker": {"enabled": True, "stateDir": "/var/lib/kubelet/uvol"}},
                "the union-uvol-broker mount uvol-state (uvolMountBroker.stateDir, "
                "/var/lib/kubelet/uvol) is inside the Bidirectional mount kubelet-dir "
                "(uvolMountBroker.kubeletDir, /var/lib/kubelet)",
            ),
            (
                {"uvolMountBroker": {"enabled": True, "stateDir": "/"}},
                "uvolMountBroker.stateDir must be an absolute directory",
            ),
            # /var/run links to /run in most images, so the two name one directory.
            (
                {
                    "uvolMountBroker": {
                        "enabled": True,
                        "kubeletDir": "/run/kubelet",
                        "stateDir": "/var/run/kubelet/uvol",
                    }
                },
                "the union-uvol-broker mount uvol-state (uvolMountBroker.stateDir, "
                "/var/run/kubelet/uvol) is inside the Bidirectional mount kubelet-dir",
            ),
            (
                {
                    "uvolMountBroker": {
                        "enabled": True,
                        "kubeletDir": "/var/run/kubelet",
                        "socketDir": "/run/kubelet/uvol",
                    }
                },
                "the union-uvol-broker mount uvol-sockets (uvolMountBroker.socketDir, "
                "/run/kubelet/uvol) is inside the Bidirectional mount kubelet-dir",
            ),
            (
                {
                    "uvolMountBroker": {
                        "enabled": True,
                        "kubeletDir": "/run/kubelet/x",
                        "socketDir": "/var/run/kubelet",
                    }
                },
                "the union-uvol-broker mount kubelet-dir (uvolMountBroker.kubeletDir, "
                "/run/kubelet/x) is inside the mount uvol-sockets (uvolMountBroker.socketDir, "
                "/var/run/kubelet) only through the /var/run link to /run",
            ),
            # The same holds between its other host directories.
            (
                {
                    "uvolMountBroker": {
                        "enabled": True,
                        "socketDir": "/run/uvol/s",
                        "stateDir": "/var/run/uvol",
                    }
                },
                "the union-uvol-broker mount uvol-sockets (uvolMountBroker.socketDir, "
                "/run/uvol/s) is inside the mount uvol-state (uvolMountBroker.stateDir, "
                "/var/run/uvol) only through the /var/run link to /run",
            ),
            # Its fixed mounts count too.
            (
                {"uvolMountBroker": {"enabled": True, "kubeletDir": "/etc"}},
                "the union-uvol-broker mount config (/etc/union) is inside the Bidirectional "
                "mount kubelet-dir (uvolMountBroker.kubeletDir, /etc)",
            ),
            (
                {"uvolMountBroker": {"enabled": True, "kubeletDir": "/etc/union"}},
                "the union-uvol-broker mounts config and kubelet-dir "
                "(uvolMountBroker.kubeletDir) both use /etc/union. Kubernetes",
            ),
            (
                {"uvolMountBroker": {"enabled": True, "kubeletDir": "/dev"}},
                "the union-uvol-broker mount dev-fuse (/dev/fuse) is inside the Bidirectional mount",
            ),
            (
                {"uvolMountBroker": {"enabled": True, "kubeletDir": "/dev/fuse"}},
                "the union-uvol-broker mounts kubelet-dir (uvolMountBroker.kubeletDir) and "
                "dev-fuse both use /dev/fuse. Kubernetes",
            ),
            (
                {
                    "uvolMountBroker": {
                        "enabled": True,
                        "nodeCache": {"enabled": True, "hostPath": "cache"},
                    }
                },
                "uvolMountBroker.nodeCache.hostPath must be an absolute directory",
            ),
            (
                agent(
                    "broker",
                    uvolMountBroker={
                        "enabled": False,
                        "nodeCache": {"enabled": True, "hostPath": "/"},
                    },
                ),
                "uvolMountBroker.nodeCache.hostPath must be an absolute directory",
            ),
            (
                agent(
                    "broker",
                    unionNodeAgent={
                        **agent("broker")["unionNodeAgent"],
                        "nodeSelector": {"kubernetes.io/os": "windows"},
                    },
                ),
                "unionNodeAgent.nodeSelector sets kubernetes.io/os",
            ),
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, render(values, success=False))
        # Ports that differ, and readiness next to the broker, which binds no port then.
        for values in (
            agent(
                "readiness",
                "gpuFaultWatcher",
                nodeobserver={"config": {"profilerPort": 0}},
                gpuFaultWatcher={"metricsPort": 10254},
            ),
            agent(
                "readiness",
                "broker",
                "gpuFaultWatcher",
                uvolMountBroker={"enabled": False, "profilerPort": 10300},
                gpuFaultWatcher={"metricsPort": 10254},
            ),
        ):
            with self.subTest(values=values):
                self.assertIsNotNone(find(render(values), "DaemonSet", "union-node-agent"))

    def test_agent_account_and_reserved_keys(self):
        shared = {
            "commonServiceAccount": {"enabled": False},
            "proxy": {"serviceAccount": {"name": "union-node-agent"}},
        }
        for values, expected in (
            (agent("readiness", **shared), "the operator proxy also runs as union-node-agent"),
            # The broker alone calls no API, but it still creates the account.
            (agent("broker", **shared), "the operator proxy also runs as union-node-agent"),
            # Fluent Bit runs as the account its own values name, also with common accounts.
            (
                agent(
                    "readiness",
                    commonServiceAccount={"enabled": True},
                    fluentbit={"enabled": True, "serviceAccount": {"name": "union-node-agent"}},
                ),
                "Fluent Bit also runs as union-node-agent",
            ),
            (
                agent("gpuFaultWatcher", singleNamespace=True, **shared),
                "the operator proxy also runs as union-node-agent",
            ),
            (
                agent(
                    "readiness",
                    extraObjects=[
                        {
                            "apiVersion": "v1",
                            "kind": "Pod",
                            "metadata": {"name": "custom"},
                            "spec": {
                                "serviceAccountName": "union-node-agent",
                                "containers": [{"name": "c"}],
                            },
                        }
                    ],
                ),
                "extraObjects Pod custom at spec.serviceAccountName also runs as union-node-agent",
            ),
            (
                agent(
                    "readiness",
                    commonServiceAccount={"enabled": False},
                    operator={"serviceAccount": {"name": "union-node-agent"}},
                ),
                "the operator also runs as union-node-agent",
            ),
            (
                agent("readiness", nodeobserver={"config": {"enabled": False}}),
                "nodeobserver.config sets enabled",
            ),
            (
                agent("broker", uvolMountBroker={"enabled": False, "config": {"enabled": False}}),
                "uvolMountBroker.config sets enabled",
            ),
            # The probe, the scrape and the port check follow uvolMountBroker.profilerPort.
            (
                agent("broker", uvolMountBroker={"enabled": False, "config": {"profilerPort": 1}}),
                "uvolMountBroker.config sets profilerPort, which the chart writes from "
                "uvolMountBroker.profilerPort",
            ),
            (
                agent("broker", uvolMountBroker={"enabled": False, "config": {"blockAllow": []}}),
                "uvolMountBroker.config sets blockAllow, which the chart writes from "
                "uvolMountBroker.block.allow",
            ),
            (watcher(config={"enabled": False}), "gpuFaultWatcher.config sets enabled"),
            (
                watcher(config={"stateDir": "/var/lib/kubelet/pod-resources"}),
                "both use /var/lib/kubelet/pod-resources",
            ),
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, render(values, success=False))

    def test_readiness_may_not_wait_for_the_moved_broker(self):
        wait = {
            "criticalDaemonSets": [
                {"name": "union-uvol-broker", "namespace": "{{ .Release.Namespace }}"}
            ]
        }
        for values in (
            agent("readiness", "broker", nodeobserver={"config": wait}),
            agent("broker", nodeobserver={"enabled": True, "config": wait}),
        ):
            with self.subTest(values=values):
                self.assertIn("lists union-uvol-broker", render(values, success=False))
        # The standalone broker still exists, so the wait stays valid there.
        self.assertIsNotNone(render(agent("readiness", nodeobserver={"config": wait})))

    def test_shapes_without_the_watcher_ignore_its_settings(self):
        for components in (("broker",), ("readiness",)):
            with self.subTest(components=components):
                docs = render(agent(*components, gpuFaultWatcher=None))
                self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))
        docs = render(agent("broker", gpuFaultWatcher={"config": {"metricsBindAddress": ":1"}}))
        self.assertIsNotNone(find(docs, "DaemonSet", "union-node-agent"))

    def test_node_selector_is_one_map_with_linux(self):
        values = agent("broker")
        values["unionNodeAgent"]["nodeSelector"] = {"kubernetes.io/os": "linux", "pool": "a"}
        pod = agent_pod(render(values))
        self.assertEqual(pod["nodeSelector"], {"kubernetes.io/os": "linux", "pool": "a"})

    def test_component_label_is_one_the_operator_knows(self):
        # The operator has no id for the agent, so it reports the main component.
        for components, expected in (
            (("gpuFaultWatcher",), "gpu-fault-watcher"),
            (("readiness", "broker", "gpuFaultWatcher"), "gpu-fault-watcher"),
            (("readiness", "broker"), "uvol-broker"),
            (("readiness",), "node-observer"),
        ):
            with self.subTest(components=components):
                daemonset = find(render(agent(*components)), "DaemonSet", "union-node-agent")
                label = "platform.union.ai/component"
                self.assertEqual(daemonset["metadata"]["labels"][label], expected)
                self.assertEqual(
                    daemonset["spec"]["template"]["metadata"]["labels"][label], expected
                )

    def test_broker_in_the_agent_replaces_the_standalone_broker(self):
        docs = render(agent("broker"))
        self.assertIsNone(find(docs, "DaemonSet", "union-uvol-broker"))
        self.assertIsNotNone(find(docs, "CSIDriver", "volumes.union.ai"))
        pod = agent_pod(docs)
        # The broker never calls the Kubernetes API.
        self.assertFalse(pod["automountServiceAccountToken"])
        self.assertEqual(
            [
                d
                for d in docs
                if d["kind"] in ("ClusterRole", "Role") and "node-agent" in d["metadata"]["name"]
            ],
            [],
        )
        config = yaml.safe_load(find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"])
        self.assertTrue(config["uvolBroker"]["enabled"])
        self.assertEqual(config["uvolBroker"]["driverName"], "volumes.union.ai")

    def test_interpolated_values_stay_strings(self):
        # A namespace or setting such as "on" or "yes" reads as a boolean when it is a
        # bare YAML scalar, so the templates quote what they interpolate.
        values = agent("readiness", "broker", "gpuFaultWatcher", **ALERTING)
        values["uvolMountBroker"]["metricsScope"] = "yes"
        values["unionNodeAgent"]["maxUnavailable"] = "25%"
        docs = render(values, namespace="on")
        config = yaml.safe_load(find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"])
        self.assertEqual(config["uvolBroker"]["metricsScope"], "yes")
        self.assertEqual(config["uvolBroker"]["profilerPort"], 10254)
        agent_docs = [d for d in docs if "node-agent" in d["metadata"]["name"]]
        self.assertTrue(agent_docs)
        for doc in agent_docs:
            metadata = doc["metadata"]
            self.assertIn(metadata.get("namespace", "on"), ("on", "default"), metadata["name"])
            if "labels" in metadata:
                self.assertEqual(metadata["labels"]["app.kubernetes.io/instance"], "gpu-test")
        for subject in find(docs, "ClusterRoleBinding", "on-gpufaultwatcher")["subjects"]:
            self.assertEqual(subject["namespace"], "on")
        daemonset = find(docs, "DaemonSet", "union-node-agent")
        self.assertEqual(
            daemonset["spec"]["updateStrategy"]["rollingUpdate"]["maxUnavailable"], "25%"
        )
        self.assertEqual(
            {
                r["labels"]["namespace"]
                for r in gpu_alerts(docs).values()
                if "namespace" in r["labels"]
            },
            {"on"},
        )
        standalone = render({"uvolMountBroker": {"enabled": True, "metricsScope": "yes"}})
        config = yaml.safe_load(
            find(standalone, "ConfigMap", "union-uvol-broker")["data"]["broker.yaml"]
        )
        self.assertEqual(config["uvolBroker"]["metricsScope"], "yes")

    def test_readiness_reads_the_observer_config_and_grants(self):
        values = agent(
            "readiness",
            nodeobserver={"config": {"criticalDaemonSets": [{"name": "x", "namespace": "union"}]}},
        )
        docs = render(values)
        config = yaml.safe_load(find(docs, "ConfigMap", "union-node-agent")["data"]["agent.yaml"])
        self.assertEqual(
            config["nodeReadiness"],
            {"enabled": True, "criticalDaemonSets": [{"name": "x", "namespace": "union"}]},
        )
        write = find(docs, "ClusterRole", "union-node-agent-cluster-write")
        self.assertEqual(rules_for(write, "nodes"), {"update"})
        self.assertIsNone(find(docs, "DaemonSet", "union-nodeobserver"))
        # A Warning event on its node when the MIG layout fails. Node events go to
        # default, so the grant is a Role there, never a cluster-wide one. With
        # singleNamespace there is no grant and the event is only logged. With the
        # watcher, its ClusterRole has the grant.
        for components, single, role_in_default in (
            (("readiness",), False, True),
            (("readiness",), True, False),
            (("readiness", "gpuFaultWatcher"), False, False),
        ):
            with self.subTest(components=components, singleNamespace=single):
                docs = render(agent(*components, singleNamespace=single))
                write = find(docs, "ClusterRole", "union-node-agent-cluster-write")
                self.assertEqual(rules_for(write, "events"), set())
                role, binding = default_namespace_events(docs, "union-node-agent-node-events")
                self.assertEqual(role is not None, role_in_default)
                self.assertEqual(binding is not None, role_in_default)
        docs = render(agent("readiness", "gpuFaultWatcher", singleNamespace=False))
        self.assertIn(
            "create", rules_for(find(docs, "ClusterRole", "union-gpufaultwatcher"), "events")
        )

    def test_readiness_records_node_events_through_a_role_in_default(self):
        for namespace in ("union", "default"):
            with self.subTest(namespace=namespace):
                docs = render(agent("readiness", singleNamespace=False), namespace=namespace)
                name = f"{namespace}-node-agent-node-events"
                role, binding = default_namespace_events(docs, name)
                self.assertEqual(
                    role["rules"],
                    [{"apiGroups": [""], "resources": ["events"], "verbs": ["create"]}],
                )
                self.assertEqual(
                    binding["roleRef"],
                    {"apiGroup": "rbac.authorization.k8s.io", "kind": "Role", "name": name},
                )
                self.assertEqual(
                    binding["subjects"],
                    [
                        {
                            "kind": "ServiceAccount",
                            "name": "union-node-agent",
                            "namespace": namespace,
                        }
                    ],
                )
                self.assertEqual(cluster_events_rules(docs, "union-node-agent"), set())

    def test_invalid_shapes_fail(self):
        for values, expected in (
            ({"unionNodeAgent": {"enabled": True}}, "no component is"),
            (
                agent("broker", uvolMountBroker={"enabled": True}),
                "uvolMountBroker.enabled and unionNodeAgent.components.broker.enabled are both true",
            ),
            (
                agent("readiness", nodeobserver={"enabled": True}),
                "nodeobserver.enabled and unionNodeAgent.components.readiness.enabled are both true",
            ),
            (
                agent(
                    "broker",
                    "gpuFaultWatcher",
                    gpuFaultWatcher={"config": {"stateDir": "/var/lib/kubelet/gpu-state"}},
                ),
                "mount gpu-state (/var/lib/kubelet/gpu-state) is inside the Bidirectional mount",
            ),
            # /var/run links to /run in most images, in either direction. The broker
            # does not reuse its kubelet mount for a socket under the other name, since
            # the host may not have the link, and the nesting check refuses it.
            (
                agent(
                    "broker",
                    uvolMountBroker={
                        "enabled": False,
                        "kubeletDir": "/var/run/kubelet",
                        "socketDir": "/run/kubelet/uvol",
                    },
                ),
                "mount uvol-sockets (/run/kubelet/uvol) is inside the Bidirectional mount kubelet-dir (/var/run/kubelet)",
            ),
            (
                agent(
                    "broker",
                    uvolMountBroker={
                        "enabled": False,
                        "kubeletDir": "/run/kubelet",
                        "socketDir": "/var/run/kubelet/uvol",
                    },
                ),
                "mount uvol-sockets (/var/run/kubelet/uvol) is inside the Bidirectional mount kubelet-dir (/run/kubelet)",
            ),
            (
                agent(
                    "readiness",
                    nodeobserver={
                        "additionalVolumes": [
                            {"name": "a", "hostPath": {"path": "/opt/a"}},
                            {"name": "b", "hostPath": {"path": "/opt/b"}},
                        ],
                        "additionalVolumeMounts": [
                            {"name": "a", "mountPath": "/var/run/x"},
                            {"name": "b", "mountPath": "/run/x/"},
                        ],
                    },
                ),
                "the union-node-agent mounts a and b both use /run/x (/var/run links to /run",
            ),
            # A mount that breaks the token check and the nesting check reports the token.
            (
                agent(
                    "readiness",
                    "broker",
                    uvolMountBroker={"enabled": False, "kubeletDir": "/var/run/secrets/x"},
                    nodeobserver={
                        "additionalVolumes": [{"name": "a", "hostPath": {"path": "/opt/a"}}],
                        "additionalVolumeMounts": [
                            {"name": "a", "mountPath": "/run/secrets", "readOnly": True}
                        ],
                    },
                ),
                "the union-node-agent mount a (/run/secrets) is read-only and holds the service "
                "account token path",
            ),
            # A parent through the link may be mounted last and hide the kubelet mount.
            (
                agent(
                    "readiness",
                    "broker",
                    uvolMountBroker={"enabled": False, "kubeletDir": "/run/kubelet"},
                    nodeobserver={
                        "additionalVolumes": [{"name": "a", "hostPath": {"path": "/opt/a"}}],
                        "additionalVolumeMounts": [{"name": "a", "mountPath": "/var/run"}],
                    },
                ),
                "the union-node-agent mount kubelet-dir (/run/kubelet) is inside the mount a "
                "(/var/run) only through the /var/run link to /run",
            ),
            # The watcher's pod-resources socket under the other name of the broker's
            # Bidirectional kubelet mount.
            (
                agent(
                    "broker",
                    "gpuFaultWatcher",
                    uvolMountBroker={"enabled": False, "kubeletDir": "/run/kubelet"},
                    gpuFaultWatcher={
                        "config": {
                            "podResourcesSocket": "/var/run/kubelet/pod-resources/kubelet.sock"
                        }
                    },
                ),
                "(/var/run/kubelet/pod-resources) is inside the Bidirectional mount kubelet-dir "
                "(/run/kubelet)",
            ),
            (
                agent(
                    "broker",
                    uvolMountBroker={"enabled": False, "socketDir": "/var/lib/kubelet/uvol"},
                ),
                "is inside the Bidirectional mount kubelet-dir",
            ),
            # Kubernetes adds the token mount when the pod calls the API.
            (
                agent(
                    "readiness",
                    "broker",
                    uvolMountBroker={"enabled": False, "kubeletDir": "/var/run/secrets"},
                ),
                "the union-node-agent mount kubelet-dir (/var/run/secrets) is Bidirectional and "
                "holds the service account token path /var/run/secrets/kubernetes.io/serviceaccount",
            ),
            # A path counts as below another as written or with /var/run read as /run,
            # since an image may have a real /var/run. In every shape the broker runs in,
            # and for the token path.
            (
                {
                    "uvolMountBroker": {
                        "enabled": True,
                        "kubeletDir": "/var",
                        "socketDir": "/var/run/x",
                        "stateDir": "/opt/uvol",
                    }
                },
                "the union-uvol-broker mount uvol-sockets (uvolMountBroker.socketDir, "
                "/var/run/x) is inside the Bidirectional mount kubelet-dir "
                "(uvolMountBroker.kubeletDir, /var)",
            ),
            *[
                (
                    agent(
                        "broker",
                        uvolMountBroker={
                            "enabled": False,
                            "kubeletDir": kubelet,
                            "socketDir": socket,
                            "stateDir": "/opt/uvol",
                        },
                    ),
                    f"mount uvol-sockets ({socket}) is inside the Bidirectional mount "
                    f"kubelet-dir ({kubelet})",
                )
                for kubelet, socket in (
                    ("/var", "/var/run/x"),
                    ("/run", "/var/run/x"),
                    ("/var/run", "/run/x"),
                )
            ],
            (
                agent(
                    "readiness",
                    "broker",
                    uvolMountBroker={
                        "enabled": False,
                        "kubeletDir": "/var",
                        "socketDir": "/opt/s",
                        "stateDir": "/opt/uvol",
                    },
                ),
                "the union-node-agent mount kubelet-dir (/var) is Bidirectional and holds the "
                "service account token path",
            ),
        ):
            with self.subTest(expected=expected):
                self.assertIn(expected, render(values, success=False))
        # The broker alone has no token, so nothing is nested.
        values = agent(
            "broker", uvolMountBroker={"enabled": False, "kubeletDir": "/var/run/secrets"}
        )
        self.assertFalse(agent_pod(render(values))["automountServiceAccountToken"])
        # Unrelated paths, and a name that only starts like another, are not nested.
        for kubelet, socket in (("/var/lib/k", "/var/run/uvol"), ("/var/runner", "/run/x")):
            values = agent(
                "readiness",
                "broker",
                uvolMountBroker={"enabled": False, "kubeletDir": kubelet, "socketDir": socket},
            )
            with self.subTest(kubelet=kubelet):
                self.assertIsNotNone(render(values))

    def test_no_mount_hides_the_token_path_when_the_agent_uses_the_api(self):
        # Kubernetes does not add the token to a container that mounts its path, and
        # /var/run links to /run in most images.
        def readiness(**mount):
            return agent(
                "readiness",
                nodeobserver={
                    "additionalVolumes": [{"name": "extra", "hostPath": {"path": "/opt/extra"}}],
                    "additionalVolumeMounts": [{"name": "extra", **mount}],
                },
            )

        token = "/var/run/secrets/kubernetes.io/serviceaccount"
        for path in (
            token,
            "/run/secrets/kubernetes.io/serviceaccount",
            "/run//secrets/kubernetes.io/serviceaccount/",
        ):
            for mount_path in (path, f"{path}/extra"):
                with self.subTest(mount_path=mount_path):
                    self.assertIn(
                        f"the union-node-agent mount extra ({mount_path}) is at or below the "
                        f"service account token path {token}",
                        render(readiness(mountPath=mount_path), success=False),
                    )
        # A parent mount is fine unless it is read-only or Bidirectional.
        for parent in ("/var/run", "/run", "/run/secrets", "/var/run/secrets"):
            for mount, expected in (
                ({"readOnly": True}, "is read-only and holds"),
                ({"mountPropagation": "Bidirectional"}, "is Bidirectional and holds"),
            ):
                with self.subTest(parent=parent, mount=mount):
                    self.assertIn(
                        f"the union-node-agent mount extra ({parent}) {expected} the service "
                        f"account token path {token}",
                        render(readiness(mountPath=parent, **mount), success=False),
                    )
        for mount_path in ("/var/run", "/run", "/var", "/var/run/extra", "/runner/secrets"):
            with self.subTest(mount_path=mount_path):
                self.assertIsNotNone(agent_pod(render(readiness(mountPath=mount_path))))
        # readOnly must be a YAML boolean: a quoted "false" is truthy, so it would read as
        # read-only and hide the Bidirectional error.
        for value in ("false", "true"):
            with self.subTest(readOnly=value):
                stderr = render(
                    readiness(mountPath="/run", readOnly=value, mountPropagation="Bidirectional"),
                    success=False,
                )
                self.assertIn(
                    "readOnly of the union-node-agent mount extra must be a YAML boolean", stderr
                )
        # The watcher alone calls the API too.
        state = f"{token}/gpu-state"
        values = {**WATCHER, "gpuFaultWatcher": {"config": {"stateDir": state}}}
        self.assertIn(
            f"the union-node-agent mount gpu-state ({state}) is at or below",
            render(values, success=False),
        )

    def test_readiness_takes_the_observer_mounts(self):
        sentinel = "/home/kubernetes/union-node-bootstrap"
        observer = {
            "config": {"waitForFiles": [f"{sentinel}/node-ready"]},
            "additionalVolumes": [
                {"name": "bootstrap", "hostPath": {"path": sentinel, "type": "DirectoryOrCreate"}}
            ],
            "additionalVolumeMounts": [
                {"name": "bootstrap", "mountPath": '{{ "' + sentinel + '" }}', "readOnly": True}
            ],
        }
        container = agent_pod(render(agent("readiness", nodeobserver=observer)))["containers"][0]
        self.assertIn(
            {"name": "bootstrap", "mountPath": sentinel, "readOnly": True},
            container["volumeMounts"],
        )
        # Without readiness the observer's mounts stay out of the agent.
        pod = agent_pod(render(agent("broker", nodeobserver=observer)))
        self.assertNotIn("bootstrap", {v["name"] for v in pod["volumes"]})
        # The mount guards hold for them too.
        for mount_path, expected in (
            ("/etc/union", "both use /etc/union"),
            ("/var/lib/kubelet/bootstrap", "is inside the Bidirectional mount kubelet-dir"),
        ):
            with self.subTest(mount_path=mount_path):
                mounts = [{"name": "bootstrap", "mountPath": mount_path}]
                values = agent(
                    "readiness",
                    "broker",
                    nodeobserver={**observer, "additionalVolumeMounts": mounts},
                )
                self.assertIn(expected, render(values, success=False))
        # A mount that takes the name of the Bidirectional mount is still checked.
        mounts = [
            {
                "name": "kubelet-dir",
                "mountPath": "/var/lib/kubelet/plugins/extra",
                "subPath": "plugins",
            }
        ]
        values = agent("readiness", "broker", nodeobserver={"additionalVolumeMounts": mounts})
        self.assertIn(
            "the union-node-agent mount kubelet-dir (/var/lib/kubelet/plugins/extra) is inside "
            "the Bidirectional mount kubelet-dir",
            render(values, success=False),
        )
        # A volume may not take the name of one of the agent's own volumes.
        volumes = [{"name": "config", "emptyDir": {}}]
        values = agent("readiness", nodeobserver={"additionalVolumes": volumes})
        self.assertIn(
            "the union-node-agent has two volumes named config", render(values, success=False)
        )


class GpuQuarantineTest(unittest.TestCase):
    def test_off_by_default(self):
        docs = render({"singleNamespace": False})
        self.assertNotIn("gpuQuarantine", operator_config(docs))
        self.assertIsNone(find(docs, "ClusterRole", "union-operator-cluster-write"))
        role = find(docs, "Role", "union-operator-comp-ns-write")
        self.assertEqual(rules_for(role, "leases") if role else set(), set())

    def test_enabled_renders_the_section_in_dry_run(self):
        docs = render(QUARANTINE)
        self.assertEqual(
            operator_config(docs)["gpuQuarantine"],
            {
                "enabled": True,
                "dryRun": True,
                "cordon": True,
                "maxQuarantinedNodes": 5,
                "resyncPeriod": "10m",
                "faultHistory": {"enabled": True},
            },
        )
        enforcing = {**QUARANTINE, "config": {"gpuQuarantine": {"enabled": True, "dryRun": False}}}
        self.assertFalse(operator_config(render(enforcing))["gpuQuarantine"]["dryRun"])
        # helm upgrade --reuse-values from an older chart leaves dryRun out, and the
        # operator's own default is not dry run, so the chart default is filled in.
        missing = {**QUARANTINE, "config": {"gpuQuarantine": {"enabled": True, "dryRun": None}}}
        self.assertTrue(operator_config(render(missing))["gpuQuarantine"]["dryRun"])

    def test_settings_must_have_their_documented_types(self):
        # The operator decodes weakly, so "" would reach it as dry run off or no cap.
        def quarantine(**settings):
            return {**QUARANTINE, "config": {"gpuQuarantine": {"enabled": True, **settings}}}

        for settings, expected in (
            ({"dryRun": ""}, "config.gpuQuarantine.dryRun must be a YAML boolean"),
            ({"cordon": "true"}, "config.gpuQuarantine.cordon must be a YAML boolean"),
            ({"faultHistory": {"enabled": "false"}}, "faultHistory.enabled must be a YAML boolean"),
            (
                {"faultHistory": True},
                'faultHistory must be a map such as {enabled: true}, not "true"',
            ),
            ({"maxQuarantinedNodes": ""}, "maxQuarantinedNodes must be a whole number"),
            ({"maxQuarantinedNodes": "05"}, "maxQuarantinedNodes must be a whole number"),
            ({"maxQuarantinedNodes": 1.5}, "maxQuarantinedNodes must be a whole number"),
            ({"maxQuarantinedNodes": -1}, "maxQuarantinedNodes must be a whole number"),
            # A whole float past the int range would not survive the cast.
            ({"maxQuarantinedNodes": 1e20}, "maxQuarantinedNodes must be a whole number"),
            ({"maxQuarantinedNodes": 2147483648}, "maxQuarantinedNodes must be a whole number"),
            ({"resyncPeriod": ""}, "resyncPeriod must be a duration string"),
            ({"resyncPeriod": 600}, "resyncPeriod must be a duration string"),
            ({"resyncPeriod": "10 minutes"}, "resyncPeriod must be a duration string"),
        ):
            with self.subTest(settings=settings):
                self.assertIn(expected, render(quarantine(**settings), success=False))
        # A values file gives whole numbers as float64; a large one must stay whole.
        # A quoted whole number becomes an integer.
        for cap in (1000000, "1000000"):
            config = operator_config(render(quarantine(maxQuarantinedNodes=cap)))
            self.assertEqual(config["gpuQuarantine"]["maxQuarantinedNodes"], 1000000)
        config = operator_config(
            render(quarantine(maxQuarantinedNodes=0, resyncPeriod="1h30m", cordon=False))
        )["gpuQuarantine"]
        self.assertEqual(
            (config["maxQuarantinedNodes"], config["resyncPeriod"], config["cordon"]),
            (0, "1h30m", False),
        )
        # Missing settings take the operator's default, which is the chart's.
        missing = quarantine(
            cordon=None, maxQuarantinedNodes=None, resyncPeriod=None, faultHistory=None
        )
        self.assertEqual(
            operator_config(render(missing))["gpuQuarantine"], {"enabled": True, "dryRun": True}
        )

    def test_enabled_grants_node_patches_and_the_lease(self):
        docs = render(QUARANTINE)
        self.assertTrue(
            {"get", "list", "watch"}
            <= rules_for(find(docs, "ClusterRole", "union-operator-cluster-read"), "nodes")
        )
        cluster_role = find(docs, "ClusterRole", "union-operator-cluster-write")
        self.assertEqual(rules_for(cluster_role, "nodes"), {"patch"})
        self.assertEqual(rules_for(cluster_role, "nodes/status"), {"patch"})
        # Its events go to default, through operator-node-events.
        self.assertEqual(rules_for(cluster_role, "events"), set())
        role = find(docs, "Role", "union-operator-comp-ns-write")
        self.assertEqual(rules_for(role, "leases"), {"get", "create", "update"})

    def test_events_on_nodes_are_granted_in_default_only(self):
        # The controller records events only on nodes, which client-go puts in default.
        for namespace in ("union", "default"):
            with self.subTest(namespace=namespace):
                docs = render(QUARANTINE, namespace=namespace)
                name = f"{namespace}-operator-node-events"
                role, binding = default_namespace_events(docs, name)
                self.assertEqual(
                    role["rules"],
                    [{"apiGroups": [""], "resources": ["events"], "verbs": ["create", "patch"]}],
                )
                self.assertEqual(
                    binding["roleRef"],
                    {"apiGroup": "rbac.authorization.k8s.io", "kind": "Role", "name": name},
                )
                self.assertEqual(
                    binding["subjects"],
                    [{"kind": "ServiceAccount", "name": "operator-system", "namespace": namespace}],
                )
                self.assertEqual(cluster_events_rules(docs, "operator-system"), set())
        custom = render({**QUARANTINE, "operator": {"serviceAccount": {"name": "gpu-operator"}}})
        _, binding = default_namespace_events(custom, "union-operator-node-events")
        self.assertEqual(
            binding["subjects"],
            [{"kind": "ServiceAccount", "name": "gpu-operator", "namespace": "union"}],
        )
        off = render({"singleNamespace": False})
        self.assertEqual(default_namespace_events(off, "union-operator-node-events"), (None, None))
        # Without its service account the chart creates none of the operator's RBAC.
        byo = render({**QUARANTINE, "operator": {"serviceAccount": {"create": False}}})
        self.assertEqual(default_namespace_events(byo, "union-operator-node-events"), (None, None))

    def test_operator_knows_its_pod_for_the_lease(self):
        operator = find(render(QUARANTINE), "Deployment", "union-operator")
        env = {e["name"]: e for e in operator["spec"]["template"]["spec"]["containers"][0]["env"]}
        self.assertEqual(env["POD_NAME"]["valueFrom"]["fieldRef"]["fieldPath"], "metadata.name")
        self.assertEqual(
            env["POD_NAMESPACE"]["valueFrom"]["fieldRef"]["fieldPath"], "metadata.namespace"
        )

    def test_without_cluster_permissions_fails(self):
        for values in (
            {"singleNamespace": True},
            {"singleNamespace": False, "config": {"operator": {"disableClusterPermissions": True}}},
            {
                "singleNamespace": False,
                "config": {"configOverrides": {"operator": {"disableClusterPermissions": True}}},
            },
        ):
            with self.subTest(values=values):
                values = {
                    **QUARANTINE,
                    **values,
                    "config": {**values.get("config", {}), **QUARANTINE["config"]},
                }
                self.assertIn("cluster permissions", render(values, success=False))

    def test_enabled_must_be_a_boolean(self):
        for value in ("false", "true"):
            with self.subTest(value=value):
                values = {**QUARANTINE, "config": {"gpuQuarantine": {"enabled": value}}}
                stderr = render(values, success=False)
                self.assertIn("config.gpuQuarantine.enabled must be a YAML boolean", stderr)

    def test_shared_service_account_fails_and_the_writes_bind_to_the_operator(self):
        shared = {**QUARANTINE, "commonServiceAccount": {"enabled": True}}
        # Rules granted by hand would land on the shared account too, so that fails.
        byo = {"operator": {"serviceAccount": {"create": False}}}
        for values in (shared, {**shared, **byo}):
            with self.subTest(values=values):
                stderr = render(values, success=False)
                self.assertIn("needs the operator on its own service account", stderr)
        self.assertIn("gpuQuarantine", operator_config(render({**QUARANTINE, **byo})))
        docs = render(QUARANTINE)
        bindings = [
            d
            for d in docs
            if d["kind"] == "ClusterRoleBinding"
            and d["roleRef"]["name"] == "union-operator-cluster-write"
        ]
        self.assertEqual(len(bindings), 1)
        self.assertEqual(
            bindings[0]["subjects"],
            [{"kind": "ServiceAccount", "name": "operator-system", "namespace": "union"}],
        )

    def test_operator_account_shared_with_legacy_knative_fails(self):
        # The legacy subchart's accounts have fixed names and, by default, the release
        # namespace.
        legacy = {"zero_trust": {"enabled": False}, "gateway": {"enabled": False}}
        for account in ("knative-operator", "operator-webhook"):
            with self.subTest(account=account):
                values = {
                    **QUARANTINE,
                    **legacy,
                    "knative-operator": {"enabled": True},
                    "operator": {"serviceAccount": {"name": account}},
                }
                self.assertIn(f"the legacy Knative {account}", render(values, success=False))
        # The KnativeServing that the chart renders runs upstream Serving in the release
        # namespace: activator as activator, the rest as controller.
        for account in ("controller", "activator"):
            with self.subTest(account=account):
                values = {**QUARANTINE, **legacy, "operator": {"serviceAccount": {"name": account}}}
                self.assertIn(f"Knative Serving {account}", render(values, success=False))
        # Its net-kourier controller runs as net-kourier.
        values = {**QUARANTINE, **legacy, "operator": {"serviceAccount": {"name": "net-kourier"}}}
        self.assertIn("the Knative net-kourier controller", render(values, success=False))
        # In a namespace of its own the account is another one.
        values = {
            **QUARANTINE,
            **legacy,
            "knative-operator": {"enabled": True, "namespaceOverride": "knative-operator"},
            "operator": {"serviceAccount": {"name": "knative-operator"}},
        }
        self.assertIsNotNone(find(render(values), "Deployment", "union-operator"))

    def test_operator_account_shared_with_an_extra_object_fails(self):
        def workload(
            kind="Deployment",
            namespace=None,
            field="serviceAccountName",
            account="operator-system",
        ):
            api_version, path = ACCOUNT_PATHS[kind]
            metadata = {"name": "custom"}
            if namespace:
                metadata["namespace"] = namespace
            node = {field: account, "containers": [{"name": "c"}]}
            for step in reversed(path):
                node = [node] if isinstance(step, int) else {step: node}
            return {"apiVersion": api_version, "kind": kind, "metadata": metadata, **node}

        def refused(kind, field="serviceAccountName"):
            path = "".join(
                f"[{step}]" if isinstance(step, int) else f".{step}"
                for step in ACCOUNT_PATHS[kind][1]
            )
            return f"extraObjects {kind} custom at {path[1:]}.{field} also runs as operator-system"

        # Every kind that runs pods: refused with the operator's account, rendered with
        # another one.
        for kind in ACCOUNT_PATHS:
            with self.subTest(kind=kind):
                self.assertIn(
                    refused(kind),
                    render({**QUARANTINE, "extraObjects": [workload(kind)]}, success=False),
                )
        others = [workload(kind, account="app") for kind in ACCOUNT_PATHS]
        self.assertIsNotNone(render({**QUARANTINE, "extraObjects": others}))
        other = {"apiVersion": "v1", "kind": "ConfigMap", "metadata": {"name": "other"}}
        for objects, expected in (
            # The deprecated pod field still sets the account.
            ([workload(field="serviceAccount")], refused("Deployment", "serviceAccount")),
            # Every document of a string and every item of a list counts.
            (
                [yaml.safe_dump(other) + "--- # next\n" + yaml.safe_dump(workload())],
                refused("Deployment"),
            ),
            # Helm also splits where the next document starts on the separator line.
            ([yaml.safe_dump(other) + "---" + yaml.safe_dump(workload())], refused("Deployment")),
            (
                [{"apiVersion": "v1", "kind": "List", "items": [other, workload("Pod")]}],
                refused("Pod"),
            ),
            (
                [{"apiVersion": "apps/v1", "kind": "DeploymentList", "items": [workload()]}],
                refused("Deployment"),
            ),
        ):
            with self.subTest(objects=objects):
                self.assertIn(
                    expected, render({**QUARANTINE, "extraObjects": objects}, success=False)
                )
        # Free-form values with the same key are not accounts: an annotation, also in a
        # pod template, a status, a ConfigMap entry, and a map in place of a name, as in a
        # chart's values.
        annotated = workload(account="app")
        annotated["metadata"]["annotations"] = {"serviceAccountName": "operator-system"}
        annotated["spec"]["template"]["metadata"] = dict(annotated["metadata"])
        annotated["status"] = {"serviceAccountName": "operator-system"}
        data = {**other, "data": {"serviceAccountName": "operator-system"}}
        values = {"apiVersion": "example.com/v1", "kind": "Release", "metadata": {"name": "r"}}
        values["spec"] = {"values": {"serviceAccount": {"name": "operator-system"}}}
        self.assertIsNotNone(render({**QUARANTINE, "extraObjects": [annotated, data, values]}))
        # The walk has a depth limit and fails past it rather than pass unchecked.
        deep = {"name": "end"}
        for _ in range(32):
            deep = {"next": deep}
        deep = {"apiVersion": "example.com/v1", "kind": "Deep", "metadata": {"name": "d"}, **deep}
        stderr = render({**QUARANTINE, "extraObjects": [deep]}, success=False)
        self.assertIn("extraObjects Deep d nests deeper than 32 levels", stderr)
        self.assertIsNotNone(
            render({**QUARANTINE, "extraObjects": [workload(namespace="elsewhere")]})
        )
        # A list in a list fails rather than pass unchecked. A custom kind whose name ends
        # in List but holds no items is an ordinary object, in a list or on its own.
        custom = {"apiVersion": "resources.teleport.dev/v1", "kind": "TeleportAccessList"}
        custom.update({"metadata": {"name": "x"}, "spec": {"title": "x"}})
        listed = {"apiVersion": "v1", "kind": "List", "items": [custom]}
        self.assertIsNotNone(render({**QUARANTINE, "extraObjects": [listed]}))
        allow = {"apiVersion": "example.com/v1", "kind": "AllowList", "metadata": {"name": "a"}}
        allow["spec"] = {"template": {"spec": {"serviceAccountName": "operator-system"}}}
        self.assertIn(
            "extraObjects AllowList a at spec.template.spec.serviceAccountName also runs",
            render({**QUARANTINE, "extraObjects": [allow]}, success=False),
        )
        # An object without a name is named by its kind alone.
        unnamed = workload("Pod")
        del unnamed["metadata"]
        self.assertIn(
            "extraObjects Pod at spec.serviceAccountName also runs",
            render({**QUARANTINE, "extraObjects": [unnamed]}, success=False),
        )
        nested = {
            "apiVersion": "v1",
            "kind": "List",
            "items": [{"apiVersion": "v1", "kind": "List", "items": [workload()]}],
        }
        stderr = render({**QUARANTINE, "extraObjects": [nested]}, success=False)
        self.assertIn("an extraObjects list holds another list", stderr)
        # A document the check cannot read fails rather than pass unchecked.
        stderr = render({**QUARANTINE, "extraObjects": ["- not\n- an object\n"]}, success=False)
        self.assertIn("an extraObjects document does not parse", stderr)

    def test_service_account_in_additional_pod_spec_fails(self):
        # It replaces the operator's account in its pod and every other Union pod's.
        # An empty name renders after the pod's own and wins, so the pods run as default.
        for key in ("serviceAccountName", "serviceAccount"):
            for name in ("custom", ""):
                with self.subTest(key=key, name=name):
                    values = {**QUARANTINE, "additionalPodSpec": {key: name}}
                    stderr = render(values, success=False)
                    self.assertIn("a service account in additionalPodSpec", stderr)
        # The node agent's account is checked the same way.
        values = agent("readiness", additionalPodSpec={"serviceAccountName": "union-node-agent"})
        self.assertIn(
            "every Union pod, through additionalPodSpec, also runs as union-node-agent",
            render(values, success=False),
        )

    def test_operator_on_the_default_account_fails(self):
        # Every pod that names no account, a Helm test pod for example, runs as default.
        values = {**QUARANTINE, "operator": {"serviceAccount": {"name": "default"}}}
        stderr = render(values, success=False)
        self.assertIn("needs the operator on its own service account, not default", stderr)

    def test_operator_account_shared_with_another_workload_fails(self):
        # Without commonServiceAccount the accounts are separate by default, but a name in
        # the values can still give the operator's account to another workload, which
        # would then get the controller's node patch.
        for extra, workload in (
            ({"proxy": {"serviceAccount": {"name": "operator-system"}}}, "the operator proxy"),
            (
                {"nodeobserver": {"enabled": True, "serviceAccount": {"name": "operator-system"}}},
                "the node observer",
            ),
            ({"operator": {"serviceAccount": {"name": "union-webhook-system"}}}, "the webhook"),
        ):
            with self.subTest(workload=workload):
                stderr = render({**QUARANTINE, **extra}, success=False)
                self.assertIn("config.gpuQuarantine.enabled needs the operator on its own", stderr)
                self.assertIn(workload, stderr)
        for extra, workload in (
            (
                {"fluentbit": {"enabled": True, "serviceAccount": {"name": "operator-system"}}},
                "Fluent Bit",
            ),
            (
                {"prometheus": {"serviceAccounts": {"server": {"name": "operator-system"}}}},
                "the Prometheus server",
            ),
            (
                {"opencost": {"enabled": True, "serviceAccount": {"name": "operator-system"}}},
                "opencost",
            ),
            (
                {
                    "monitoring": {
                        "enabled": True,
                        "prometheusOperator": {"serviceAccount": {"name": "operator-system"}},
                    }
                },
                "monitoring.prometheusOperator",
            ),
            # Names that the subcharts generate count too.
            (
                {
                    "prometheus": {
                        "alertmanager": {
                            "enabled": True,
                            "serviceAccount": {"create": False, "name": "operator-system"},
                        }
                    }
                },
                "prometheus.alertmanager",
            ),
            (
                {
                    "prometheus": {
                        "prometheus-pushgateway": {
                            "enabled": True,
                            "serviceAccount": {"create": False, "name": "operator-system"},
                        }
                    }
                },
                "prometheus.prometheus-pushgateway",
            ),
            (
                {
                    "prometheus": {
                        "prometheus-node-exporter": {
                            "enabled": True,
                            "fullnameOverride": "operator-system",
                        }
                    }
                },
                "prometheus.prometheus-node-exporter",
            ),
            ({"opencost": {"enabled": True, "fullnameOverride": "operator-system"}}, "opencost"),
            (
                {
                    "monitoring": {"enabled": True},
                    "operator": {"serviceAccount": {"name": "gpu-test-grafana-test"}},
                },
                "the monitoring.grafana test pod",
            ),
            # With the alias as the chart name, as Helm renders the stack.
            (
                {
                    "monitoring": {"enabled": True, "fullnameOverride": "", "nameOverride": ""},
                    "operator": {"serviceAccount": {"name": "gpu-test-monitoring-operator"}},
                },
                "monitoring.prometheusOperator",
            ),
            (
                {
                    "monitoring": {"enabled": True, "fullnameOverride": "", "nameOverride": ""},
                    "operator": {"serviceAccount": {"name": "gpu-test-monitoring-admission"}},
                },
                "the monitoring admission hook",
            ),
            (
                {
                    "metrics-server": {"enabled": True},
                    "operator": {"serviceAccount": {"name": "gpu-test-metrics-server"}},
                },
                "metrics-server",
            ),
            (
                {
                    "monitoring": {"enabled": True},
                    "operator": {"serviceAccount": {"name": "monitoring-admission"}},
                },
                "the monitoring admission hook",
            ),
            (
                {
                    "monitoring": {"enabled": True},
                    "operator": {"serviceAccount": {"name": "monitoring-kube-state-metrics"}},
                },
                "monitoring.kube-state-metrics",
            ),
            (
                {
                    "monitoring": {"enabled": True},
                    "operator": {"serviceAccount": {"name": "gpu-test-grafana"}},
                },
                "monitoring.grafana",
            ),
            (
                {"operator": {"serviceAccount": {"name": "gpu-test-kube-state-metrics"}}},
                "prometheus.kube-state-metrics",
            ),
            # Subchart pods and hooks with accounts of their own.
            (
                {
                    "ingress-nginx": {
                        "enabled": True,
                        "controller": {
                            "admissionWebhooks": {"enabled": True, "patch": {"enabled": True}}
                        },
                    },
                    "operator": {"serviceAccount": {"name": "dataplane-nginx-admission"}},
                },
                "the ingress-nginx admission Jobs",
            ),
            (
                {
                    "ingress-nginx": {"enabled": True, "defaultBackend": {"enabled": True}},
                    "operator": {"serviceAccount": {"name": "dataplane-nginx-backend"}},
                },
                "the ingress-nginx default backend",
            ),
            (
                {
                    "monitoring": {
                        "enabled": True,
                        "prometheusOperator": {
                            "admissionWebhooks": {"deployment": {"enabled": True}}
                        },
                    },
                    "operator": {"serviceAccount": {"name": "monitoring-operator-webhook"}},
                },
                "the monitoring admission webhook Deployment",
            ),
            (
                {
                    "monitoring": {
                        "enabled": True,
                        "crds": {"enabled": True, "upgradeJob": {"enabled": True}},
                    },
                    "operator": {"serviceAccount": {"name": "gpu-test-crds-upgrade"}},
                },
                "the monitoring CRD upgrade Job",
            ),
            (
                {
                    "monitoring": {"enabled": True, "windowsMonitoring": {"enabled": True}},
                    "operator": {
                        "serviceAccount": {"name": "gpu-test-prometheus-windows-exporter"}
                    },
                },
                "monitoring.prometheus-windows-exporter",
            ),
            (
                {
                    "monitoring": {
                        "enabled": True,
                        "grafana": {
                            "imageRenderer": {"enabled": True, "serviceAccountName": "renderer"}
                        },
                    },
                    "operator": {"serviceAccount": {"name": "renderer"}},
                },
                "the monitoring.grafana image renderer",
            ),
            # A hook account that the chart names itself.
            (
                {"operator": {"serviceAccount": {"name": "flyte-webhook-cleanup"}}},
                "the webhook cleanup hook",
            ),
        ):
            with self.subTest(workload=workload):
                stderr = render({**QUARANTINE, **extra}, success=False)
                self.assertIn(workload, stderr)
        # A proxy account with a name of its own passes.
        self.assertIsNotNone(
            render({**QUARANTINE, "proxy": {"serviceAccount": {"name": "proxy-own"}}})
        )
        # Workloads that do not render do not count.
        for extra in (
            {
                "prometheus": {"kube-state-metrics": {"enabled": False}},
                "operator": {"serviceAccount": {"name": "gpu-test-kube-state-metrics"}},
            },
            {
                "ingress-nginx": {
                    "enabled": True,
                    "controller": {
                        "admissionWebhooks": {
                            "enabled": True,
                            "patch": {"enabled": True},
                            "certManager": {"enabled": True},
                        }
                    },
                },
                "operator": {"serviceAccount": {"name": "dataplane-nginx-admission"}},
            },
            {
                "monitoring": {"enabled": True, "crds": {"enabled": True}},
                "operator": {"serviceAccount": {"name": "gpu-test-crds-upgrade"}},
            },
        ):
            with self.subTest(extra=extra):
                self.assertIsNotNone(render({**QUARANTINE, **extra}))

    def test_section_in_config_overrides_fails(self):
        # The operator also reads config.configOverrides, where the section would skip
        # the version and permission checks and the controller's RBAC.
        for gpu_quarantine in ({"enabled": True}, {"enabled": False}):
            with self.subTest(gpu_quarantine=gpu_quarantine):
                values = {"config": {"configOverrides": {"gpuQuarantine": gpu_quarantine}}}
                stderr = render(values, success=False)
                self.assertIn("config.configOverrides.gpuQuarantine is not supported", stderr)
        # The ConfigMap templates the overrides, so a key that templating produces counts.
        templated = {"config": {"configOverrides": {'{{ print "gpuQuarantine" }}': {}}}}
        stderr = render(templated, success=False)
        self.assertIn("config.configOverrides.gpuQuarantine is not supported", stderr)

    def test_notes_warn_when_the_chart_grants_the_operator_no_rbac(self):
        byo = {**QUARANTINE, "operator": {"serviceAccount": {"create": False}}}
        self.assertIn("grants the operator no RBAC", install_notes(byo))
        self.assertNotIn("RBAC", install_notes(QUARANTINE))
        without_quarantine = {"singleNamespace": False, "operator": byo["operator"]}
        self.assertNotIn("RBAC", install_notes(without_quarantine))

    def test_operator_release_without_the_controller_fails(self):
        for tag in (
            "2026.9.7",
            "v2026.9.7",
            "2026.9.7-beta.1",
            "2026.10.0",
            "2026.11.2-2",
            "2026.12.2",
        ):
            with self.subTest(tag=tag):
                values = {**QUARANTINE, "image": {"union": {"tag": tag}}}
                self.assertIn(
                    f"needs union operator {QUARANTINE_RELEASE} or later: operator {tag}",
                    render(values, success=False),
                )

    def test_release_with_the_controller_or_build_tags_pass(self):
        for tag in (
            QUARANTINE_RELEASE,
            f"{QUARANTINE_RELEASE}-beta.0",
            "v2026.12.3",
            "2026.12.4",
            "6caf8646",
        ):
            with self.subTest(tag=tag):
                values = {**QUARANTINE, "image": {"union": {"tag": tag}}}
                self.assertIn("gpuQuarantine", operator_config(render(values)))

    def test_tags_that_are_not_semver_are_not_checked(self):
        # Legal image tags that are not SemVer 2.0.0 would abort semverCompare, so they
        # are skipped like commit tags.
        for tag in (
            "2026.12.3-internal_build",
            "2026.12.2-rc_1",
            "2026.12.2-01",
            "2026.12.2-a..b",
        ):
            with self.subTest(tag=tag):
                values = {**QUARANTINE, "image": {"union": {"tag": tag}}}
                self.assertIn("gpuQuarantine", operator_config(render(values)))


class GpuMonitoringTest(unittest.TestCase):
    def test_nothing_without_the_features(self):
        docs = render(ALERTING)
        self.assertEqual(gpu_alerts(docs), {})
        self.assertIsNone(find(docs, "ServiceMonitor", "union-gpufaultwatcher"))
        self.assertIsNone(dashboard(docs))

    def test_watcher_alerts_need_alerting(self):
        self.assertEqual(gpu_alerts(render(WATCHER)), {})
        self.assertEqual(
            set(gpu_alerts(render({**WATCHER, **ALERTING}))),
            {
                "UnionDPGPUFaultDetected",
                "UnionDPGPUFaultUnresolved",
                "UnionDPGPUFaultWatcherUnavailable",
            },
        )

    def test_quarantine_alone_keeps_the_unresolved_alert(self):
        # The controller acts on a GPUXidCritical condition that is already set, and
        # the unresolved alert reads only kube-state-metrics.
        self.assertEqual(
            set(gpu_alerts(render({**QUARANTINE, **ALERTING}))),
            {"UnionDPGPUFaultUnresolved", "UnionDPGPUQuarantineHeld"},
        )

    def test_quarantine_adds_the_held_alert_and_the_release_instruction(self):
        alerts = gpu_alerts(render({**WATCHER, **QUARANTINE, **ALERTING}))
        self.assertIn("UnionDPGPUQuarantineHeld", alerts)
        release = "union.ai/gpu-quarantine-release"
        self.assertIn(release, alerts["UnionDPGPUFaultUnresolved"]["annotations"]["description"])
        unresolved = gpu_alerts(render({**WATCHER, **ALERTING}))["UnionDPGPUFaultUnresolved"]
        self.assertNotIn(release, unresolved["annotations"]["description"])

    def test_watcher_scrape_labels_the_node_and_drops_the_watcher_pod(self):
        # Pods, not a Service: one Endpoints object lists at most 1000 pods.
        docs = render(WATCHER)
        self.assertIsNone(find(docs, "Service", "union-gpufaultwatcher"))
        self.assertIsNone(find(docs, "ServiceMonitor", "union-gpufaultwatcher"))
        monitor = find(docs, "PodMonitor", "union-gpufaultwatcher")
        endpoint = monitor["spec"]["podMetricsEndpoints"][0]
        self.assertTrue(endpoint["honorLabels"])
        self.assertIn(
            {"sourceLabels": ["__meta_kubernetes_pod_node_name"], "targetLabel": "node"},
            endpoint["relabelings"],
        )
        self.assertIn({"action": "labeldrop", "regex": "pod"}, endpoint["relabelings"])
        pod = find(docs, "DaemonSet", "union-node-agent")["spec"]["template"]
        self.assertTrue(
            monitor["spec"]["selector"]["matchLabels"].items() <= pod["metadata"]["labels"].items()
        )
        ports = {p["name"] for c in pod["spec"]["containers"] for p in c.get("ports", [])}
        self.assertIn(endpoint["port"], ports)

        off = render({**WATCHER, "monitoring": {"serviceMonitors": {"enabled": False}}})
        self.assertIsNone(find(off, "PodMonitor", "union-gpufaultwatcher"))
        # Prometheus Operator may serve ServiceMonitor without the PodMonitor CRD.
        docs = render(WATCHER, pod_monitor_api=False)
        self.assertIsNone(find(docs, "PodMonitor", "union-gpufaultwatcher"))
        self.assertIsNotNone(find(docs, "ServiceMonitor", "union-service-monitor"))

    def test_embedded_prometheus_scrapes_the_watcher_only_when_enabled(self):
        def scrape_jobs(values):
            config = find(render(values), "ConfigMap", "gpu-test-prometheus")
            if config is None:
                return None
            prometheus = yaml.safe_load(config["data"]["prometheus.yml"])
            return {job["job_name"]: job for job in prometheus["scrape_configs"]}

        self.assertNotIn("union-gpufaultwatcher", scrape_jobs({}))
        job = scrape_jobs(WATCHER)["union-gpufaultwatcher"]
        self.assertTrue(job["honor_labels"])
        self.assertIn(
            {"source_labels": ["__meta_kubernetes_pod_node_name"], "target_label": "node"},
            job["relabel_configs"],
        )
        discovery = job["kubernetes_sd_configs"][0]
        self.assertEqual(discovery["role"], "pod")
        self.assertEqual(
            discovery["selectors"][0]["label"],
            "app.kubernetes.io/name=union-node-agent,app.kubernetes.io/instance=gpu-test",
        )
        self.assertEqual(job["relabel_configs"][0]["regex"], "gpu-metrics")
        self.assertIsNone(scrape_jobs({**WATCHER, "prometheus": {"enabled": False}}))
        # Without the GPU features the value renders as written.
        config = find(render({}), "ConfigMap", "gpu-test-prometheus")["data"]["prometheus.yml"]
        self.assertIn("\n- job_name: 'kube-state-metrics'", config)

    def test_gpu_scrape_settings_survive_an_older_scrape_value(self):
        # helm upgrade --reuse-values keeps the older chart's extraScrapeConfigs, and a
        # user may set their own. The chart adds the GPU parts to it either way.
        older = """
- job_name: kube-state-metrics
  metric_relabel_configs:
    - source_labels: [__name__]
      regex: "kube_pod_info|kube_node_info"
      action: keep
- job_name: union-services
"""
        values = {**WATCHER, **QUARANTINE, "prometheus": {"extraScrapeConfigs": older}}
        config = find(render(values), "ConfigMap", "gpu-test-prometheus")
        jobs = {
            j["job_name"]: j
            for j in yaml.safe_load(config["data"]["prometheus.yml"])["scrape_configs"]
        }
        self.assertIn(
            "kube_pod_status_ready",
            jobs["kube-state-metrics"]["metric_relabel_configs"][0]["regex"],
        )
        self.assertIn("union-gpufaultwatcher", jobs)
        self.assertEqual(
            jobs["union-services"]["metric_relabel_configs"][0]["target_label"], "namespace"
        )
        # A job of that name in the value is kept as it is, not added twice. The older
        # gpufaultwatcher job, which scraped a Service the chart no longer renders, does
        # not stop the chart's own.
        for name, count in (("union-gpufaultwatcher", 1), ("gpufaultwatcher", 2)):
            with self.subTest(job=name):
                own = older + f"- job_name: {name}\n  static_configs: []\n"
                values["prometheus"]["extraScrapeConfigs"] = own
                config = find(render(values), "ConfigMap", "gpu-test-prometheus")
                jobs = yaml.safe_load(config["data"]["prometheus.yml"])["scrape_configs"]
                self.assertEqual(
                    len([j for j in jobs if "gpufaultwatcher" in j["job_name"]]), count
                )
        # An empty value still gets the watcher job, and with quarantine alone nothing.
        for extra, expected in ((WATCHER, ["union-gpufaultwatcher"]), (QUARANTINE, [])):
            with self.subTest(empty=expected):
                values = {**extra, "prometheus": {"extraScrapeConfigs": ""}}
                config = find(render(values), "ConfigMap", "gpu-test-prometheus")
                jobs = yaml.safe_load(config["data"]["prometheus.yml"])["scrape_configs"]
                self.assertEqual([j["job_name"] for j in jobs][1:], expected)
        values = {**WATCHER, **QUARANTINE, "prometheus": {"extraScrapeConfigs": older}}
        values["prometheus"]["extraScrapeConfigs"] = "a: b"
        self.assertIn("is not a YAML list of scrape jobs", render(values, success=False))

    def test_embedded_prometheus_keeps_the_kube_state_metrics_the_dashboard_and_alerts_read(self):
        def kube_state_metrics_job(values):
            config = find(render(values), "ConfigMap", "gpu-test-prometheus")
            jobs = yaml.safe_load(config["data"]["prometheus.yml"])["scrape_configs"]
            return next(j for j in jobs if j["job_name"] == "kube-state-metrics")

        own = """
- job_name: kube-state-metrics
  metric_relabel_configs:
    - source_labels: [__name__]
      regex: "kube_pod_info"
      action: keep
"""
        on = {**WATCHER, **QUARANTINE, **ALERTING}
        docs = render(on)
        exprs = [
            target["expr"]
            for panel in dashboard(docs)["panels"]
            for target in panel.get("targets", [])
        ]
        exprs += [rule["expr"] for rule in gpu_alerts(docs).values()]
        metrics = {m for expr in exprs for m in re.findall(r"\bkube_[a-z_]+", expr)}
        self.assertTrue(
            {
                "kube_daemonset_status_number_unavailable",
                "kube_daemonset_status_number_ready",
                "kube_node_created",
                "kube_node_status_condition",
                "kube_pod_deletion_timestamp",
            }
            <= metrics
        )
        # A chain of keep rules: each one is extended, and the second still drops the
        # other series the first keeps. Prometheus reads the action in any case.
        chain = (
            own
            + """    - source_labels: [__name__]
      regex: "kube_pod_info|other_metric"
      action: keep
    - source_labels: [__name__]
      regex: "kube_pod_info"
      action: Keep
"""
        )
        for name, value in (("default", None), ("own", own), ("chain", chain)):
            extra = {"prometheus": {"extraScrapeConfigs": value}} if value else {}
            rules = kube_state_metrics_job({**on, **extra})["metric_relabel_configs"]
            keeps = [
                r
                for r in rules
                if r["action"].lower() == "keep" and r["source_labels"] == ["__name__"]
            ]
            for keep in keeps:
                for metric in metrics:
                    with self.subTest(value=name, metric=metric):
                        self.assertRegex(metric, f"^(?:{keep['regex']})$")
                # Names the regex already keeps are not added again.
                self.assertEqual(keep["regex"].count("kube_pod_info"), 1)
        self.assertEqual(len(keeps), 3)
        self.assertRegex("other_metric", f"^(?:{keeps[1]['regex']})$")
        self.assertNotRegex("other_metric", f"^(?:{keeps[2]['regex']})$")
        # A keep rule without a regex keeps every series, so it stays as written.
        no_regex = own.replace('      regex: "kube_pod_info"\n', "")
        job = kube_state_metrics_job({**on, "prometheus": {"extraScrapeConfigs": no_regex}})
        self.assertEqual(
            job["metric_relabel_configs"], [{"source_labels": ["__name__"], "action": "keep"}]
        )

    def test_embedded_prometheus_labels_operator_metrics_with_the_namespace_for_quarantine(self):
        # The dashboard's quarantine panels filter on namespace.
        def union_services(values):
            config = find(render(values), "ConfigMap", "gpu-test-prometheus")
            prometheus = yaml.safe_load(config["data"]["prometheus.yml"])
            return next(
                j for j in prometheus["scrape_configs"] if j["job_name"] == "union-services"
            )

        # Only GPU quarantine series that lack a namespace get one, so the operator's
        # other series keep their labels.
        relabel = {
            "source_labels": ["__name__", "namespace"],
            "regex": "union_gpuquarantine_.+;",
            "target_label": "namespace",
            "replacement": "union",
        }
        self.assertIn(relabel, union_services(QUARANTINE)["metric_relabel_configs"])
        self.assertNotIn("metric_relabel_configs", union_services(WATCHER))
        # A namespace such as "on" stays a string in prometheus.yml.
        config = find(render(QUARANTINE, namespace="on"), "ConfigMap", "gpu-test-prometheus")
        jobs = yaml.safe_load(config["data"]["prometheus.yml"])["scrape_configs"]
        job = next(j for j in jobs if j["job_name"] == "union-services")
        self.assertEqual(job["metric_relabel_configs"][-1]["replacement"], "on")

    def test_scrape_config_renders_in_the_prometheus_subchart_context(self):
        # With configMapOverrideName cleared the subchart renders extraScrapeConfigs in its
        # own context, which has none of this chart's values.
        values = {**WATCHER, **QUARANTINE, "prometheus": {"server": {"configMapOverrideName": ""}}}
        self.assertTrue(render(values))

    def test_operator_metrics_port_is_scraped_for_quarantine(self):
        docs = render(QUARANTINE)
        monitor = find(docs, "ServiceMonitor", "union-service-monitor")
        service = find(docs, "Service", "union-operator")
        selector = monitor["spec"]["selector"]["matchLabels"]
        self.assertTrue(selector.items() <= service["metadata"]["labels"].items())
        ports = {port["name"]: port["port"] for port in service["spec"]["ports"]}
        self.assertEqual(ports[monitor["spec"]["endpoints"][0]["port"]], 10254)

    def test_dashboard_ships_with_either_feature(self):
        for values in (WATCHER, QUARANTINE):
            with self.subTest(values=values):
                board = dashboard(render(values))
                self.assertEqual(board["uid"], dashboard_uid("union", "gpu-test"))
                self.assertEqual(
                    board["title"], "Union Dataplane: GPU Fault Handling (union/gpu-test)"
                )
                namespace = board["templating"]["list"][1]["current"]["value"]
                self.assertEqual(namespace, "union")
        self.assertIsNone(
            dashboard(render({**WATCHER, "monitoring": {"dashboards": {"enabled": False}}}))
        )

    def test_dashboard_shows_one_release_and_current_stats(self):
        board = dashboard(render({**WATCHER, **QUARANTINE}))
        # The availability panels take one maximum, so releases must not mix.
        namespace = board["templating"]["list"][1]
        self.assertFalse(namespace["multi"])
        self.assertFalse(namespace["includeAll"])
        stats = {p["id"]: p for p in board["panels"] if p["type"] == "stat"}
        self.assertEqual(len(stats), 3)
        for panel in stats.values():
            with self.subTest(title=panel["title"]):
                # The current value, not the last point of the time range.
                for target in panel["targets"]:
                    self.assertTrue(target["instant"])
                    self.assertFalse(target["range"])
                self.assertNotEqual(panel["fieldConfig"]["defaults"].get("noValue"), "0")
        # A deleted agent DaemonSet shows as unavailable, not as zero.
        watcher = next(p for p in stats.values() if "node agent" in p["title"])
        self.assertEqual(watcher["fieldConfig"]["defaults"]["noValue"], "Unavailable")

    def test_dashboard_fault_counts_are_rounded_estimates(self):
        panels = dashboard(render(WATCHER))["panels"]
        table = next(p for p in panels if p["title"] == "Critical GPU faults in the time range")
        self.assertEqual(table["fieldConfig"]["defaults"]["decimals"], 0)
        names = table["transformations"][0]["options"]["renameByName"]
        self.assertEqual(names["Value"], "Faults (estimate)")
        self.assertIn("The counts are estimates", table["description"])

    def test_dashboard_shows_agent_panels_only_with_the_watcher(self):
        # Without the watcher the agent may run readiness or the broker, and its pods
        # must not show as ready fault watchers.
        agent_titles = {"Nodes without a ready node agent", "Fault watcher availability"}

        def titles(board):
            return {p["title"] for p in board["panels"]}

        def exprs(panels):
            for panel in panels:
                yield from (t.get("expr", "") for t in panel.get("targets", []))
                yield from exprs(panel.get("panels", []))

        agent_query = 'daemonset="union-node-agent"'
        for values in (WATCHER, {**WATCHER, **QUARANTINE}):
            with self.subTest(values=values):
                self.assertTrue(agent_titles <= titles(dashboard(render(values))))
        for label, values in (
            ("quarantine", QUARANTINE),
            ("quarantine and readiness", {**agent("readiness"), **QUARANTINE}),
            ("quarantine and the broker", {**agent("broker"), **QUARANTINE}),
        ):
            with self.subTest(case=label):
                board = dashboard(render(values))
                shown = titles(board)
                self.assertFalse(agent_titles & shown)
                self.assertIn("Quarantined GPU nodes", shown)
                # The fault table reads a watcher metric.
                self.assertNotIn("Critical GPU faults in the time range", shown)
                self.assertFalse(
                    [
                        e
                        for e in exprs(board["panels"])
                        if agent_query in e or "union_gpufaultwatcher_" in e
                    ]
                )
        # Without quarantine, as in the watcher-only shape, its panels would stay empty.
        board = dashboard(render(WATCHER))
        self.assertFalse([e for e in exprs(board["panels"]) if "union_gpuquarantine_" in e])
        self.assertTrue({"Critical GPU faults in the time range", *agent_titles} <= titles(board))
        # A collapsed row keeps its panels in its own list, and a target may have no
        # expr. The agent panels go from the row, and the others stay.
        with tempfile.TemporaryDirectory() as directory:
            chart = Path(directory) / "dataplane"
            shutil.copytree(CHART, chart)
            path = chart / "files/dashboards/union-dataplane-gpu-faults.json"
            board = json.loads(path.read_text())
            other = "Quarantined GPU nodes"
            moved = agent_titles | {other}
            row = next(p for p in board["panels"] if p["type"] == "row")
            row["collapsed"] = True
            row["panels"] = [p for p in board["panels"] if p["title"] in moved]
            row["targets"] = [{"refId": "A"}]
            board["panels"] = [p for p in board["panels"] if p["title"] not in moved]
            path.write_text(json.dumps(board))
            shown = dashboard(render(QUARANTINE, chart=chart))
        row = next(p for p in shown["panels"] if p["type"] == "row")
        self.assertEqual([p["title"] for p in row["panels"]], [other])
        self.assertFalse([e for e in exprs(shown["panels"]) if agent_query in e])

    def test_dashboard_with_both_features_is_the_source_file(self):
        _, data = dashboard_data(render({**WATCHER, **QUARANTINE}))
        source = (CHART / "files/dashboards/union-dataplane-gpu-faults.json").read_text()
        expected = (
            source.replace("__NAMESPACE__", "union")
            .replace("__DASHBOARD_UID__", dashboard_uid("union", "gpu-test"))
            .replace("__RELEASE__", "union/gpu-test")
        )
        # The |- block scalar drops the file's final newline.
        self.assertEqual(data, expected.rstrip("\n"))

    def test_dashboard_is_unique_to_its_release(self):
        # One Grafana can load several releases: the same release name in two namespaces,
        # a release name too long for a 40-character UID, one that is cut at "-", and one
        # with a "." that a UID cannot have.
        cases = [
            ("union", "gpu-test"),
            ("other", "gpu-test"),
            ("union", "dataplane-" + "x" * 43),
            ("union", "abcdefghijklmnopqr--stuvwxyz"),
            ("union", "team.gpu"),
        ]
        seen = set()
        for namespace, release in cases:
            with self.subTest(namespace=namespace, release=release):
                docs = render({**WATCHER, **QUARANTINE}, namespace=namespace, release=release)
                key, text = dashboard_data(docs)
                board = json.loads(text)
                uid = board["uid"]
                self.assertEqual(uid, dashboard_uid(namespace, release))
                self.assertLessEqual(len(uid), 40)
                self.assertRegex(uid, r"^[a-zA-Z0-9-]+$")
                self.assertNotIn("--", uid)
                self.assertEqual(key, f"union-dataplane-{uid}.json")
                self.assertEqual(
                    board["title"], f"Union Dataplane: GPU Fault Handling ({namespace}/{release})"
                )
                seen.add((key, uid, board["title"]))
        self.assertEqual(len({key for key, _, _ in seen}), len(cases))
        self.assertEqual(len({uid for _, uid, _ in seen}), len(cases))
        self.assertEqual(len({title for _, _, title in seen}), len(cases))


def proxy_cluster_reads(docs, resources=None):
    """Verbs by (apiGroup, resource) that ClusterRoleBindings give the proxy's account,
    or by resource for the core resources named in resources."""
    proxy = next(
        d
        for d in docs
        if d["kind"] == "Deployment" and d["metadata"]["name"] == "union-operator-proxy"
    )
    account = proxy["spec"]["template"]["spec"]["serviceAccountName"]
    roles = {d["metadata"]["name"]: d for d in docs if d["kind"] == "ClusterRole"}
    verbs = {r: set() for r in resources} if resources else {}
    for binding in (d for d in docs if d["kind"] == "ClusterRoleBinding"):
        if not any(
            s.get("kind") == "ServiceAccount"
            and s["name"] == account
            and s.get("namespace") == "union"
            for s in binding.get("subjects") or []
        ):
            continue
        for rule in roles[binding["roleRef"]["name"]].get("rules") or []:
            groups = rule.get("apiGroups") or ["-"]
            names = rule.get("resources") or rule.get("nonResourceURLs") or []
            if resources:
                if not {"", "*"} & set(groups):
                    continue
                for resource in verbs:
                    if {resource, "*"} & set(names):
                        verbs[resource] |= set(rule["verbs"])
                continue
            for group in groups:
                for name in names:
                    key = (group, name, tuple(rule.get("resourceNames") or []))
                    verbs[key] = verbs.get(key, set()) | set(rule["verbs"])
    return verbs


class GpuNodesApiTest(unittest.TestCase):
    def test_proxy_lists_and_watches_nodes_and_pods(self):
        docs = render({"singleNamespace": False})
        role = find(docs, "ClusterRole", "union-proxy-cluster-read")
        self.assertEqual(rules_for(role, "nodes"), {"list", "watch"})
        pods = find(docs, "ClusterRole", "union-proxy-work-ns-cluster-read")
        self.assertTrue({"list", "watch"} <= rules_for(pods, "pods"))

    def test_proxy_node_rule_can_be_turned_off(self):
        values = {"singleNamespace": False, "proxy": {"gpuNodes": {"enabled": False}}}
        docs = render(values)
        self.assertIsNone(find(docs, "ClusterRole", "union-proxy-cluster-read"))
        pods = find(docs, "ClusterRole", "union-proxy-work-ns-cluster-read")
        self.assertTrue({"list", "watch"} <= rules_for(pods, "pods"))

    def test_proxy_node_rule_is_on_when_the_flag_is_missing(self):
        # helm upgrade --reuse-values from an older chart leaves the flag out.
        for gpu_nodes in (None, {"enabled": None}):
            with self.subTest(gpu_nodes=gpu_nodes):
                docs = render({"singleNamespace": False, "proxy": {"gpuNodes": gpu_nodes}})
                role = find(docs, "ClusterRole", "union-proxy-cluster-read")
                self.assertEqual(rules_for(role, "nodes"), {"list", "watch"})

    def test_proxy_node_rule_flag_must_be_a_boolean(self):
        values = {"singleNamespace": False, "proxy": {"gpuNodes": {"enabled": "false"}}}
        self.assertIn(
            "proxy.gpuNodes.enabled must be a YAML boolean", render(values, success=False)
        )

    def test_proxy_account_reads_nodes_and_pods_cluster_wide_in_every_setup(self):
        # The GPUs tab needs both reads. Each setup gets them through the cluster-wide
        # bindings of the proxy's account.
        apps_off = {"apps": {"enabled": False}, "knative-operator": {"enabled": False}}
        setups = {
            "default": {"singleNamespace": True},
            "singleNamespace false": {"singleNamespace": False},
            "per-component-sa": {
                "singleNamespace": True,
                "commonServiceAccount": {"enabled": False},
            },
            "apps-disabled": {
                "singleNamespace": True,
                "zero_trust": {"enabled": False},
                **apps_off,
            },
            "apps-disabled with clusterWidePods": {
                "singleNamespace": True,
                "zero_trust": {"enabled": False},
                **apps_off,
                "config": {
                    "operator": {
                        "clusterHealth": {
                            "nodeCapacity": {"enabled": True, "clusterWidePods": True}
                        }
                    }
                },
            },
            "zero-trust-apps-disabled": {
                "singleNamespace": True,
                "zero_trust": {"enabled": True},
                **apps_off,
            },
        }

        for name, values in setups.items():
            with self.subTest(setup=name):
                verbs = proxy_cluster_reads(render(values), {"nodes", "pods"})
                self.assertTrue({"list", "watch"} <= verbs["nodes"], verbs)
                self.assertTrue({"list", "watch"} <= verbs["pods"], verbs)
                off = render({**values, "proxy": {"gpuNodes": {"enabled": False}}})
                self.assertIsNone(find(off, "ClusterRole", "union-proxy-cluster-read"))
                self.assertFalse(
                    [
                        b
                        for b in off
                        if b["kind"] == "ClusterRoleBinding"
                        and b["roleRef"]["name"] == "union-proxy-cluster-read"
                    ]
                )
        # With split accounts and singleNamespace nothing else gives proxy-system these
        # reads, so with the switch off it has neither.
        off = render(
            {
                **setups["per-component-sa"],
                "proxy": {"gpuNodes": {"enabled": False}},
            }
        )
        self.assertEqual(
            proxy_cluster_reads(off, {"nodes", "pods"}), {"nodes": set(), "pods": set()}
        )

    def test_shared_account_with_apps_on_gains_nothing(self):
        # Other roles on union-system already grant the reads, so its cluster-wide
        # rules are the same with the switch on and off.
        for mode in (True, False):
            with self.subTest(singleNamespace=mode):
                on = proxy_cluster_reads(render({"singleNamespace": mode}))
                off = proxy_cluster_reads(
                    render({"singleNamespace": mode, "proxy": {"gpuNodes": {"enabled": False}}})
                )
                self.assertEqual(on, off)

    def test_shared_account_gains_the_node_read_when_the_operator_has_none(self):
        # Without node capacity reporting, the operator reads nodes only with cluster
        # permissions and billing or usage collection on, so union-system gains it.
        no_node_read = {
            "cluster permissions off": {"operator": {"disableClusterPermissions": True}},
            "billing and usages off": {
                "operator": {"billing": {"model": "None"}, "collectUsages": {"enabled": False}}
            },
        }
        for name, config in no_node_read.items():
            with self.subTest(setup=name):
                values = {"singleNamespace": False, "config": config}
                on = proxy_cluster_reads(render(values), {"nodes"})
                off = proxy_cluster_reads(
                    render({**values, "proxy": {"gpuNodes": {"enabled": False}}}), {"nodes"}
                )
                self.assertEqual((on["nodes"], off["nodes"]), ({"list", "watch"}, set()))

    def test_proxy_reads_nothing_more_in_single_namespace(self):
        docs = render({"singleNamespace": True})
        role = find(docs, "ClusterRole", "union-proxy-cluster-read")
        self.assertEqual(
            role["rules"],
            [
                {"apiGroups": [""], "resources": ["nodes"], "verbs": ["list", "watch"]},
                {"apiGroups": [""], "resources": ["pods"], "verbs": ["list", "watch"]},
            ],
        )

    def test_proxy_gpu_nodes_must_be_a_map(self):
        for gpu_nodes in (True, False, "true"):
            with self.subTest(gpu_nodes=gpu_nodes):
                self.assertIn(
                    "proxy.gpuNodes must be a map",
                    render({"proxy": {"gpuNodes": gpu_nodes}}, success=False),
                )


def watcher_series(
    metric, node, values, gpu="0", kind="xid", instance="watcher-a", namespace="union"
):
    labels = (
        f'severity="critical", node="{node}", kind="{kind}", code="79", gpu="{gpu}", '
        f'namespace="{namespace}", instance="{instance}"'
    )
    return {"series": f"{metric}{{{labels}}}", "values": values}


def faults(node, values, **labels):
    return watcher_series("union_gpufaultwatcher_faults_total", node, values, **labels)


def last_fault(node, values, **labels):
    return watcher_series(
        "union_gpufaultwatcher_last_fault_timestamp_seconds", node, values, **labels
    )


DAY = 86400


def agent_pod_metrics(
    pod,
    node="",
    created=-DAY,
    phases=None,
    ready=None,
    deleted=None,
    present="1x90",
    **labels,
):
    """kube-state-metrics series of an agent pod: info, creation time, phases, Ready.
    present is the info series' values, for a pod that comes and goes."""
    selector = ", ".join(
        f'{k}="{v}"' for k, v in {"namespace": "union", "pod": pod, **labels}.items()
    )
    series = [
        {
            "series": (
                f'kube_pod_info{{{selector}, node="{node}", '
                'created_by_kind="DaemonSet", created_by_name="union-node-agent"}'
            ),
            "values": present,
        },
        {
            "series": f"kube_pod_created{{{selector}}}",
            "values": re.sub(r"\b1x", f"{created}x", present),
        },
    ]
    for phase, values in (phases or {"Running": present}).items():
        series.append(
            {"series": f'kube_pod_status_phase{{{selector}, phase="{phase}"}}', "values": values}
        )
    if ready is not None:
        series.append(
            {"series": f'kube_pod_status_ready{{{selector}, condition="true"}}', "values": ready}
        )
    if deleted is not None:
        series.append({"series": f"kube_pod_deletion_timestamp{{{selector}}}", "values": deleted})
    return series


def node_metrics(node, created=-DAY, present="1x90", **labels):
    """kube-state-metrics series of a node: info and creation time."""
    selector = ", ".join(f'{k}="{v}"' for k, v in {"node": node, **labels}.items())
    return [
        {"series": f"kube_node_info{{{selector}}}", "values": present},
        {
            "series": f"kube_node_created{{{selector}}}",
            "values": re.sub(r"\b1x", f"{created}x", present),
        },
    ]


def quarantine_taint(node, values, **labels):
    """kube-state-metrics series of the quarantine taint on a node."""
    selector = ", ".join(
        f'{k}="{v}"' for k, v in {"node": node, "key": "union.ai/gpu-quarantine", **labels}.items()
    )
    return {
        "series": f'kube_node_spec_taint{{{selector}, value="Xid79", effect="NoSchedule"}}',
        "values": values,
    }


def agent_daemonset(unavailable, desired="1x90", current="1x90", **labels):
    """kube-state-metrics series of the agent DaemonSet."""
    selector = ", ".join(
        f'{k}="{v}"'
        for k, v in {"namespace": "union", "daemonset": "union-node-agent", **labels}.items()
    )
    return [
        {
            "series": f"kube_daemonset_status_number_unavailable{{{selector}}}",
            "values": unavailable,
        },
        {
            "series": f"kube_daemonset_status_desired_number_scheduled{{{selector}}}",
            "values": desired,
        },
        {
            "series": f"kube_daemonset_status_current_number_scheduled{{{selector}}}",
            "values": current,
        },
    ]


def fault_until(minute, replaced):
    """Node n's GPUXidCritical true on kube-state-metrics shard a until minute, when n is
    deleted and a reports no node, or, with replaced, a restarts as a2 and reports the
    condition cleared. Shard b keeps reporting node m."""
    condition = 'kube_node_status_condition{condition="GPUXidCritical", status="true", '
    series = [
        {"series": f'{condition}node="n", instance="a"}}', "values": f"1x{minute - 1} stale"},
        {"series": 'kube_node_info{node="n", instance="a"}', "values": f"1x{minute - 1} stale"},
        {"series": f'{condition}node="m", instance="b"}}', "values": "0x90"},
        {"series": 'kube_node_info{node="m", instance="b"}', "values": "1x90"},
    ]
    if replaced:
        series += [
            {"series": f'{condition}node="n", instance="a2"}}', "values": f"_x{minute} 0x30"},
            {"series": 'kube_node_info{node="n", instance="a2"}', "values": f"_x{minute} 1x30"},
        ]
    return series


def fired(**labels):
    return {"exp_labels": {"severity": "warning", "namespace": "union", **labels}}


# Each case is (input series, [(eval time, alert, expected alerts)]), on a one-minute grid.
UNAVAILABLE = "UnionDPGPUFaultWatcherUnavailable"


def gap(minutes):
    """Missing samples for the first minutes of a series."""
    return f"_x{minutes} " if minutes else ""


def growing_fleet(arrivals, stuck=False, lag=0):
    """An old node with a Ready agent pod, a GPU node joining at each minute in arrivals
    whose pod exists at once and is Ready a minute later, and with stuck an old node
    the DaemonSet never creates a pod for. The DaemonSet status counts each new pod lag
    minutes after its node."""
    old = 2 if stuck else 1

    def samples(count):
        return " ".join(str(count(t)) for t in range(90))

    series = [
        *agent_daemonset(
            samples(lambda t: old - 1 + sum(a <= t < a + 1 + lag for a in arrivals)),
            desired=samples(lambda t: old + sum(a <= t for a in arrivals)),
            current=samples(lambda t: 1 + sum(a + lag <= t for a in arrivals)),
        ),
        *node_metrics("old"),
        *agent_pod_metrics("agent-old", node="old", ready="1x90"),
        *(node_metrics("stuck") if stuck else []),
    ]
    for k, a in enumerate(arrivals):
        series += node_metrics(f"n-{k}", created=60 * a, present=f"{gap(a)}1x{90 - a}")
        series += agent_pod_metrics(
            f"agent-{k}",
            node=f"n-{k}",
            created=60 * a,
            present=f"{gap(a)}1x{90 - a}",
            ready=f"{gap(a)}0 1x{89 - a}",
        )
    return series


PROMTOOL_CASES = [
    # The last fault gauge holds the fault's Unix time; the test clock starts at 0.
    (
        [
            last_fault("new", "_x20 1200x20"),
            last_fault("repeat", f"{-DAY}x30 1800x30"),
            # A new fault on GPU 1 while GPU 0 still reports one from yesterday.
            last_fault("second-gpu", f"{-DAY}x60"),
            last_fault("second-gpu", "_x30 1800x30", gpu="1"),
            # Yesterday's fault reappears after a scrape gap without moving.
            last_fault("scrape-gap", f"{-DAY}x20 _x15 {-DAY}x25"),
        ],
        [
            (
                "25m",
                "UnionDPGPUFaultDetected",
                [fired(node="new", kind="xid", code="79")],
            ),
            (
                "35m",
                "UnionDPGPUFaultDetected",
                [
                    fired(node="repeat", kind="xid", code="79"),
                    fired(node="second-gpu", kind="xid", code="79"),
                ],
            ),
            ("45m", "UnionDPGPUFaultDetected", []),
        ],
    ),
    # A second dataplane on the same Prometheus reports a new fault from its own
    # namespace. This release does not alert on it.
    (
        [last_fault("other-release", "_x10 600x30", namespace="other")],
        [("15m", "UnionDPGPUFaultDetected", [])],
    ),
    # The watcher was down and reports a fault 12 minutes late, with the fault's own
    # time. Prometheus scraped this watcher in the hour before, so the new series fires.
    (
        [
            last_fault("late", "_x20 480x20"),
            {
                "series": 'union_gpufaultwatcher_events_dropped_total{namespace="union", node="late"}',
                "values": "0x5 _x15 0x20",
            },
        ],
        [("25m", "UnionDPGPUFaultDetected", [fired(node="late", kind="xid", code="79")])],
    ),
    # The same late fault on a node whose watcher Prometheus never scraped before, as
    # after Prometheus restarted with empty storage: nothing fires, and the
    # GPUXidCritical condition raises UnionDPGPUFaultUnresolved after an hour.
    (
        [last_fault("late", "_x20 480x20")],
        [("25m", "UnionDPGPUFaultDetected", [])],
    ),
    # A later fault on a GPU that faulted before, reported 20 minutes late: its time is
    # newer than any in the hour before, so it fires.
    (
        [last_fault("repeat-late", "60x30 600x30")],
        [
            ("35m", "UnionDPGPUFaultDetected", [fired(node="repeat-late", kind="xid", code="79")]),
            ("45m", "UnionDPGPUFaultDetected", []),
        ],
    ),
    # The watcher restarts and reports a fault Prometheus already has: same time, no
    # alert.
    (
        [
            last_fault("replayed", "600x20 stale _x10 600x30"),
            {
                "series": 'union_gpufaultwatcher_events_dropped_total{namespace="union", node="replayed"}',
                "values": "0x20 stale _x10 0x30",
            },
        ],
        [("35m", "UnionDPGPUFaultDetected", []), ("45m", "UnionDPGPUFaultDetected", [])],
    ),
    # Prometheus restarted with empty storage while the watcher kept a fault from
    # yesterday: the counter looks new, the gauge has not moved, and nothing fires.
    (
        [faults("old", "1x30"), last_fault("old", f"{-DAY}x30")],
        [("2m", "UnionDPGPUFaultDetected", []), ("20m", "UnionDPGPUFaultDetected", [])],
    ),
    # A fault at 10m, then the watcher restarts at 12m and comes back without the gauge.
    # The lookback still holds the fault until it is 10 minutes old.
    (
        [last_fault("restarted", f"{-DAY}x9 600x1 stale")],
        [
            ("15m", "UnionDPGPUFaultDetected", [fired(node="restarted", kind="xid", code="79")]),
            ("21m", "UnionDPGPUFaultDetected", []),
        ],
    ),
    # The watcher restarts in place at 20m, so its counter and gauge go stale, and the
    # same GPU faults again at 26m with the same labels.
    (
        [faults("node", "1x20 stale _x5 1x20"), last_fault("node", f"{-DAY}x20 stale _x5 1560x20")],
        [
            ("24m", "UnionDPGPUFaultDetected", []),
            ("28m", "UnionDPGPUFaultDetected", [fired(node="node", kind="xid", code="79")]),
        ],
    ),
    (
        [
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="faulted", instance="ksm-a"}',
                "values": "1x40 stale",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="faulted", instance="ksm-b"}',
                "values": "_x40 1x40",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="released"}',
                "values": "1x30 0x50",
            },
        ],
        [
            ("55m", "UnionDPGPUFaultUnresolved", []),
            ("65m", "UnionDPGPUFaultUnresolved", [fired(node="faulted")]),
        ],
    ),
    # UnionDPGPUFaultWatcherUnavailable, one case per pod and node state. An "old" node
    # or pod was created a day ago, a "new" one during the test. A node down from 10m
    # makes the alert fire after 40m.
    # A new node whose pod is not created yet: no pod is bound for 3 of every 5 minutes
    # while nodes keep coming, which never lasts 30m.
    (
        agent_daemonset("1x90", current=" ".join(["0 0 0 1 1"] * 18)),
        [("45m", UNAVAILABLE, []), ("85m", UNAVAILABLE, [])],
    ),
    # A new node's pod Pending without a node, then Pending on its node, then Running
    # and Ready 9 minutes after it was created.
    (
        [
            *agent_daemonset("0x10 1x9 0x71"),
            *node_metrics("new", created=600, present="_x10 1x80"),
            *agent_pod_metrics(
                "new",
                node="",
                created=600,
                present="_x10 1x4 stale",
                phases={"Pending": "_x10 1x4 stale"},
            ),
            *agent_pod_metrics(
                "new",
                node="new",
                created=600,
                present="_x15 1x75",
                phases={"Pending": "_x15 1x3 0x71", "Running": "_x15 0x3 1x71"},
                ready="_x15 0x3 1x71",
            ),
        ],
        [("45m", UNAVAILABLE, [])],
    ),
    # A new node's pod Running but never Ready: quiet while the node is new, then down
    # from when the node is 10 minutes old.
    (
        [
            *agent_daemonset("0x10 1x80"),
            *node_metrics("new", created=600, present="_x10 1x80"),
            *agent_pod_metrics(
                "slow", node="new", created=600, present="_x10 1x80", ready="_x10 0x80"
            ),
        ],
        [("45m", UNAVAILABLE, []), ("55m", UNAVAILABLE, [fired(node="new")])],
    ),
    # An old node with no agent pod from 10m: the DaemonSet cannot create one. The
    # DaemonSet lacks the pod at every minute from 10m to 19m, then the timer runs.
    (
        [*agent_daemonset("0x10 1x80", current="1x10 0x80"), *node_metrics("old")],
        [("45m", UNAVAILABLE, []), ("52m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # The DaemonSet lacks a pod from the first scrape. The window needs 10 samples, so
    # the timer starts at 9m, not at 0m.
    (
        [*agent_daemonset("1x90", current="0x90"), *node_metrics("old")],
        [("38m", UNAVAILABLE, []), ("40m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # An old node never gets an agent pod while a new GPU node joins every 3 to 8
    # minutes and gets its pod at once. The new nodes do not hide the old one.
    (
        growing_fleet([5, 8, 13, 21, 25, 31, 38, 41, 46, 54, 58, 64, 71, 74, 79, 87], stuck=True),
        [("25m", UNAVAILABLE, []), ("40m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # A new GPU node joins every 3 to 8 minutes, and the DaemonSet status counts its pod
    # a minute after the node. The DaemonSet is short only for that minute.
    (
        growing_fleet([5, 8, 13, 21, 25, 31, 38, 41, 46, 54, 58, 64, 71, 74, 79, 87], lag=1),
        [("45m", UNAVAILABLE, []), ("85m", UNAVAILABLE, [])],
    ),
    # A new GPU node joins every 2 minutes, and the DaemonSet status counts its pod 2
    # minutes after the node, so the status is always one short. The counts cannot tell
    # this from a node that never gets a pod, so it fires.
    (
        growing_fleet(list(range(5, 88, 2)), lag=2),
        [("40m", UNAVAILABLE, []), ("50m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # An agent pod Pending without a node, as at a full node's pod limit, while other
    # pools keep adding nodes. Only the pod's age counts.
    (
        [
            *agent_daemonset("0x10 1x80"),
            *node_metrics("old"),
            *[
                s
                for k in range(45)
                for s in node_metrics(
                    f"cpu-{k}", created=120 * k, present=f"{gap(2 * k)}1x{90 - 2 * k}"
                )
            ],
            *agent_pod_metrics(
                "full", node="", created=600, present="_x10 1x80", phases={"Pending": "_x10 1x80"}
            ),
        ],
        [("45m", UNAVAILABLE, []), ("55m", UNAVAILABLE, [fired(pod="full")])],
    ),
    # An old agent pod Pending without a node is bound to its node at 28m, just before
    # its timer ends, and stays Pending while its image is pulled. The current sample
    # with the node ends the unbound pod's timer at once, and the node starts its own.
    (
        [
            *agent_daemonset("1x90"),
            *node_metrics("n"),
            *agent_pod_metrics(
                "p",
                uid="u1",
                phases={"Pending": "1x60"},
                ready="0x60",
                present="1x27 stale",
            ),
            {
                "series": 'kube_pod_info{namespace="union", pod="p", uid="u1", node="n", '
                'created_by_kind="DaemonSet", created_by_name="union-node-agent"}',
                "values": "_x28 1x32",
            },
        ],
        [("31m", UNAVAILABLE, []), ("59m", UNAVAILABLE, [fired(node="n")])],
    ),
    # An agent pod Pending without a node from 0m is deleted at 37m, 3 minutes before
    # its timer ends. Its last values carry it over 5 minutes, so it fires once at 41m.
    # This is the accepted cost of carrying inputs over scrape gaps.
    (
        [
            *agent_daemonset("0x90"),
            *node_metrics("n"),
            *agent_pod_metrics(
                "p", created=0, phases={"Pending": "1x37 stale"}, present="1x37 stale"
            ),
        ],
        [
            ("39m", UNAVAILABLE, []),
            ("41m", UNAVAILABLE, [fired(pod="p")]),
            ("43m", UNAVAILABLE, []),
        ],
    ),
    # An old pod Pending on its node, as when its image cannot be pulled.
    (
        [
            *agent_daemonset("1x90"),
            *node_metrics("old"),
            *agent_pod_metrics("pull", node="old", phases={"Pending": "1x90"}, ready="0x90"),
        ],
        [("25m", UNAVAILABLE, []), ("35m", UNAVAILABLE, [fired(node="old")])],
    ),
    # An old pod Running but not Ready from 10m, as in a crash loop.
    (
        [
            *agent_daemonset("0x10 1x80"),
            *node_metrics("old"),
            *agent_pod_metrics("crash", node="old", ready="1x10 0x80"),
        ],
        [("38m", UNAVAILABLE, []), ("45m", UNAVAILABLE, [fired(node="old")])],
    ),
    # Prometheus starts with no history and an agent already down: the alert still
    # waits the full 30 minutes.
    (
        [
            *agent_daemonset("1x40"),
            *node_metrics("old", present="1x40"),
            *agent_pod_metrics("down", node="old", present="1x40", ready="0x40"),
        ],
        [("25m", UNAVAILABLE, []), ("35m", UNAVAILABLE, [fired(node="old")])],
    ),
    # An old Ready pod, and one that is not Ready for 5 minutes now and then.
    (
        [
            *agent_daemonset("0x10 1x5 0x5 1x5 0x65"),
            *node_metrics("a"),
            *node_metrics("b"),
            *agent_pod_metrics("ready", node="a", ready="1x90"),
            *agent_pod_metrics("blip", node="b", ready="1x10 0x5 1x5 0x5 1x65"),
        ],
        [("40m", UNAVAILABLE, []), ("85m", UNAVAILABLE, [])],
    ),
    # An evicted pod stays listed as Failed next to its Ready replacement on the same
    # node.
    (
        [
            *agent_daemonset("0x10 1x80"),
            *node_metrics("old"),
            *agent_pod_metrics(
                "evicted",
                node="old",
                phases={"Running": "1x10 0x80", "Failed": "0x10 1x80"},
                ready="1x10 0x80",
            ),
            *agent_pod_metrics(
                "replacement", node="old", created=660, present="_x11 1x79", ready="_x11 1x79"
            ),
        ],
        [("45m", UNAVAILABLE, []), ("85m", UNAVAILABLE, [])],
    ),
    # Each new agent pod on an old node is evicted 5 minutes after it starts, and the
    # failed pod stays listed for 8 minutes more, without the Failed phase series,
    # which the embedded Prometheus drops.
    (
        [
            *agent_daemonset("1x90"),
            *node_metrics("old"),
            *[
                series
                for k in range(11)
                for series in agent_pod_metrics(
                    f"evicted-{k}",
                    node="old",
                    created=480 * k,
                    present=f"{gap(8 * k)}1x12 stale",
                    phases={"Running": f"{gap(8 * k)}1x4 0x7 stale"},
                    ready=f"{gap(8 * k)}0x12 stale",
                )
            ],
        ],
        [("25m", UNAVAILABLE, []), ("35m", UNAVAILABLE, [fired(node="old")])],
    ),
    # The same churn, but each failed pod is gone before the next scrape and its
    # replacement comes a minute later, so no failed pod is ever seen.
    (
        [
            *agent_daemonset("1x90"),
            *node_metrics("old"),
            *[
                series
                for k in range(18)
                for series in agent_pod_metrics(
                    f"churn-{k}",
                    node="old",
                    created=300 * k,
                    present=f"{gap(5 * k)}1x3 stale",
                    ready=f"{gap(5 * k)}0x3 stale",
                )
            ],
        ],
        [("25m", UNAVAILABLE, []), ("35m", UNAVAILABLE, [fired(node="old")])],
    ),
    # New nodes keep coming, one every 2 minutes, and each gets a pod at once that is
    # Ready a minute later, but the DaemonSet always lacks one pod. The DaemonSet counts
    # cannot tell which node lacks the pod. With pods created at once the status is
    # never one short at every minute, so a deficit that persists is a fault.
    (
        [
            *agent_daemonset("1x90", current="0x90"),
            *[
                series
                for k in range(45)
                for series in [
                    *node_metrics(f"n-{k}", created=120 * k, present=f"{gap(2 * k)}1x{90 - 2 * k}"),
                    *agent_pod_metrics(
                        f"agent-{k}",
                        node=f"n-{k}",
                        created=120 * k,
                        present=f"{gap(2 * k)}1x{90 - 2 * k}",
                        ready=f"{gap(2 * k)}0 1x{89 - 2 * k}",
                    ),
                ]
            ],
        ],
        [
            ("45m", UNAVAILABLE, [fired(daemonset="union-node-agent")]),
            ("85m", UNAVAILABLE, [fired(daemonset="union-node-agent")]),
        ],
    ),
    # A node is deleted at 10m while its pod terminates for 40 minutes, not Ready.
    (
        [
            *agent_daemonset("0x90", desired="1x10 0x80", current="1x10 0x80"),
            *node_metrics("deleted", present="1x10 stale"),
            *agent_pod_metrics("gone", node="deleted", ready="1x10 0x80", deleted="_x10 600x80"),
        ],
        [("45m", UNAVAILABLE, []), ("85m", UNAVAILABLE, [])],
    ),
    # A node whose agent is down from 10m is deleted at 38m, just before its timer
    # ends, while kube-state-metrics keeps reporting another node. The deleted node
    # leaves at once, not 5 minutes later.
    (
        [
            *agent_daemonset("0x10 1x28 0x52"),
            *node_metrics("kept"),
            *agent_pod_metrics("ready", node="kept", ready="1x90"),
            *node_metrics("deleted", present="1x38 stale"),
            *agent_pod_metrics(
                "crash", node="deleted", present="1x38 stale", ready="1x10 0x28 stale"
            ),
        ],
        [("39m", UNAVAILABLE, []), ("42m", UNAVAILABLE, [])],
    ),
    # A new node joins every 2 minutes and the DaemonSet creates its pod only 8 minutes
    # later, so 4 nodes always lack a pod and only 1 new node has one. The DaemonSet
    # counts a node only once its pod can run there, so this is pod creation failing.
    (
        [
            *agent_daemonset("4x90", desired="4x90", current="0x90"),
            *[
                series
                for k in range(45)
                for spec in (
                    node_metrics(f"n-{k}", created=120 * k, present=f"{gap(2 * k)}1x{90 - 2 * k}"),
                    agent_pod_metrics(
                        f"late-{k}",
                        node=f"n-{k}",
                        created=120 * k + 480,
                        present=f"{gap(2 * k + 8)}1x{max(82 - 2 * k, 0)}",
                        ready=f"{gap(2 * k + 8)}0 1x{max(81 - 2 * k, 0)}",
                    ),
                )
                for series in spec
                if "x0" not in series["values"]
            ],
        ],
        [("25m", UNAVAILABLE, []), ("40m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # A node stops qualifying for the agent at 10m, and the DaemonSet deletes its pod,
    # while a new GPU node starts every 4 minutes and its pod is not ready for the first
    # 2, so the DaemonSet always reports a pod unavailable. The node leaves the 20m of
    # nodes that had a pod before 30m pass.
    (
        [
            *agent_daemonset("1x90"),
            *node_metrics("relabeled"),
            *agent_pod_metrics(
                "removed", node="relabeled", present="1x10 stale", ready="1x10 stale"
            ),
            *[
                series
                for k in range(23)
                for spec in (
                    node_metrics(
                        f"gpu-{k}", created=240 * k, present=f"{gap(4 * k)}1x{90 - 4 * k}"
                    ),
                    agent_pod_metrics(
                        f"agent-{k}",
                        node=f"gpu-{k}",
                        created=240 * k,
                        present=f"{gap(4 * k)}1x{90 - 4 * k}",
                        ready=f"{gap(4 * k)}0x2 1x{88 - 4 * k}",
                    ),
                )
                for series in spec
            ],
        ],
        [("35m", UNAVAILABLE, []), ("45m", UNAVAILABLE, []), ("85m", UNAVAILABLE, [])],
    ),
    # An old node's agent is not Ready from 10m, and the node stops qualifying for the
    # agent at 22m or at 19m, so the DaemonSet deletes the pod. kube-state-metrics does
    # not report which nodes qualify, so the pod's 20m window keeps the node. After 12
    # minutes not Ready it fires once at 40m. After 9 minutes it stays quiet.
    *[
        (
            [
                *agent_daemonset("1x90"),
                *node_metrics("old"),
                *agent_pod_metrics(
                    "p",
                    node="old",
                    present=f"1x{end - 1} stale",
                    ready=f"1x9 0x{end - 11} stale",
                ),
            ],
            [("40m", UNAVAILABLE, expected), ("42m", UNAVAILABLE, [])],
        )
        for end, expected in ((22, [fired(node="old")]), (19, []))
    ],
    # The watcher alone runs on GPU nodes only. One GPU node never gets a pod while a
    # CPU node, which runs no agent, arrives every 8 minutes.
    (
        [
            *agent_daemonset("1x90", current="0x90"),
            *node_metrics("gpu"),
            *[
                series
                for k in range(12)
                for series in node_metrics(
                    f"cpu-{k}", created=480 * k, present=f"{gap(8 * k)}1x{90 - 8 * k}"
                )
            ],
        ],
        [("25m", UNAVAILABLE, []), ("40m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # kube-state-metrics restarts at 30m: its series stop for 2 minutes and come back
    # from a new instance. The agent is down from 10m, and the timer does not restart.
    (
        [
            *agent_daemonset("0x10 1x20 stale", instance="ksm-a"),
            *agent_daemonset(
                "_x32 1x58", desired="_x32 1x58", current="_x32 1x58", instance="ksm-b"
            ),
            *node_metrics("old", present="1x30 stale", instance="ksm-a"),
            *node_metrics("old", present="_x32 1x58", instance="ksm-b"),
            *agent_pod_metrics(
                "crash", node="old", present="1x30 stale", ready="1x10 0x20 stale", instance="ksm-a"
            ),
            *agent_pod_metrics(
                "crash", node="old", present="_x32 1x58", ready="_x32 0x58", instance="ksm-b"
            ),
        ],
        [("45m", UNAVAILABLE, [fired(node="old")])],
    ),
    # kube-state-metrics restarts at 30m while the DaemonSet lacks a pod from the first
    # scrape. The new instance has fewer than 10 samples, but the window counts the
    # DaemonSet across instances, so the timer does not restart.
    (
        [
            *agent_daemonset(
                "0x30 stale", desired="1x30 stale", current="0x30 stale", instance="ksm-a"
            ),
            *agent_daemonset(
                "_x32 0x58", desired="_x32 1x58", current="_x32 0x58", instance="ksm-b"
            ),
            *node_metrics("old"),
        ],
        [
            ("38m", UNAVAILABLE, []),
            ("40m", UNAVAILABLE, [fired(daemonset="union-node-agent")]),
            ("45m", UNAVAILABLE, [fired(daemonset="union-node-agent")]),
        ],
    ),
    # Two kube-state-metrics targets: one still reports the pod not Ready, the other
    # Ready, so the node is covered. When both report it not Ready, the alert fires
    # once.
    (
        [
            *agent_daemonset("1x90", instance="ksm-a"),
            *agent_daemonset("1x90", instance="ksm-b"),
            *node_metrics("a", instance="ksm-a"),
            *node_metrics("a", instance="ksm-b"),
            *agent_pod_metrics("split", node="a", ready="0x90", instance="ksm-a"),
            *agent_pod_metrics("split", node="a", ready="1x90", instance="ksm-b"),
        ],
        [("45m", UNAVAILABLE, [])],
    ),
    (
        [
            *agent_daemonset("1x90", instance="ksm-a"),
            *agent_daemonset("1x90", instance="ksm-b"),
            *node_metrics("a", instance="ksm-a"),
            *node_metrics("a", instance="ksm-b"),
            *agent_pod_metrics("down", node="a", ready="0x90", instance="ksm-a"),
            *agent_pod_metrics("down", node="a", ready="0x90", instance="ksm-b"),
        ],
        [("45m", UNAVAILABLE, [fired(node="a")])],
    ),
    # A second release on the same Prometheus has a down agent. This release's agents
    # are fine, so its alert stays quiet.
    (
        [
            *agent_daemonset("0x90"),
            *agent_daemonset("1x90", namespace="other"),
            *node_metrics("a"),
            *agent_pod_metrics("down", node="a", ready="0x90", namespace="other"),
        ],
        [("45m", UNAVAILABLE, [])],
    ),
    # kube-state-metrics reports no agent DaemonSet, as after it was deleted.
    (
        node_metrics("old", present="1x40"),
        [("25m", UNAVAILABLE, []), ("35m", UNAVAILABLE, [fired(daemonset="union-node-agent")])],
    ),
    # UnionDPGPUFaultUnresolved: kube-state-metrics restarts at 30m and the condition
    # is missing for 2 minutes. The 1h timer does not restart.
    (
        [
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="n", instance="ksm-a"}',
                "values": "1x30 stale",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="n", instance="ksm-b"}',
                "values": "_x32 1x80",
            },
        ],
        [
            ("55m", "UnionDPGPUFaultUnresolved", []),
            ("65m", "UnionDPGPUFaultUnresolved", [fired(node="n")]),
        ],
    ),
    # UnionDPGPUFaultUnresolved: the faulted node is deleted at 58m, just before the 1h
    # timer ends, while kube-state-metrics keeps reporting another node.
    (
        [
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="gone"}',
                "values": "1x58 stale",
            },
            {"series": 'kube_node_info{node="gone"}', "values": "1x58 stale"},
            {"series": 'kube_node_info{node="kept"}', "values": "1x90"},
        ],
        [("61m", "UnionDPGPUFaultUnresolved", [])],
    ),
    # Sharded kube-state-metrics: the shard that reports the faulted node restarts at
    # 30m and is back 2 minutes later, while another shard keeps reporting its node.
    # The 1h timer does not restart.
    (
        [
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="n", instance="a"}',
                "values": "1x30 stale",
            },
            {"series": 'kube_node_info{node="n", instance="a"}', "values": "1x30 stale"},
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="n", instance="a2"}',
                "values": "_x32 1x100",
            },
            {"series": 'kube_node_info{node="n", instance="a2"}', "values": "_x32 1x100"},
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="m", instance="b"}',
                "values": "0x130",
            },
            {"series": 'kube_node_info{node="m", instance="b"}', "values": "1x130"},
        ],
        [("61m", "UnionDPGPUFaultUnresolved", [fired(node="n")])],
    ),
    # Sharded kube-state-metrics: the faulted node's shard fails one scrape in 10.
    (
        [
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="n", instance="a"}',
                "values": " ".join((["1"] * 9 + ["stale"]) * 13),
            },
            {
                "series": 'kube_node_info{node="n", instance="a"}',
                "values": " ".join((["1"] * 9 + ["stale"]) * 13),
            },
            {"series": 'kube_node_info{node="m", instance="b"}', "values": "1x130"},
        ],
        [
            ("61m", "UnionDPGPUFaultUnresolved", [fired(node="n")]),
            ("100m", "UnionDPGPUFaultUnresolved", [fired(node="n")]),
        ],
    ),
    # Scrape gaps bound: the faulted node clears 3 minutes before the 1h timer ends, when
    # its shard loses its last node or is replaced by a new target. The cached value of
    # the old target holds for up to 5 minutes, so the alert fires once. A clear 6
    # minutes before the end stays quiet.
    *[
        (fault_until(minute, replaced), [("60m", "UnionDPGPUFaultUnresolved", expected)])
        for replaced in (False, True)
        for minute, expected in ((57, [fired(node="n")]), (54, []))
    ],
    # Sharded kube-state-metrics: the shard that reports node old restarts at 30m while
    # the agent pod on old is not ready, and another shard reports the pod.
    (
        [
            *agent_daemonset("1x130", desired="1x130", current="1x130", instance="b"),
            *node_metrics("old", present="1x30 stale", instance="a"),
            *node_metrics("old", present="_x32 1x98", instance="a2"),
            *node_metrics("cpu", present="1x130", instance="b"),
            *agent_pod_metrics("p", node="old", ready="1x10 0x120", present="1x130", instance="b"),
        ],
        [("41m", UNAVAILABLE, [fired(node="old")])],
    ),
    # UnionDPGPUQuarantineHeld: the operator leader changes at 30m, and the new leader
    # reports the held node 2 minutes later. The 1h timer does not restart.
    (
        [
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="op-a", node="h", reason="Xid79"}',
                "values": "1x30 stale",
            },
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="op-b", node="h", reason="Xid79"}',
                "values": "_x32 1x80",
            },
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="op-a"}',
                "values": "1x30 stale",
            },
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="op-b"}',
                "values": "_x32 1x80",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="h"}',
                "values": "0x110",
            },
            {"series": 'kube_node_info{node="h"}', "values": "1x110"},
            quarantine_taint("h", "1x110"),
        ],
        [
            ("55m", "UnionDPGPUQuarantineHeld", []),
            ("65m", "UnionDPGPUQuarantineHeld", [fired(node="h")]),
        ],
    ),
    # Sharded kube-state-metrics: the shard that reports held node h restarts at 40m.
    (
        [
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="op", node="h", reason="Xid79"}',
                "values": "1x130",
            },
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="op"}',
                "values": "1x130",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="h", instance="a"}',
                "values": "0x40 stale",
            },
            {"series": 'kube_node_info{node="h", instance="a"}', "values": "1x40 stale"},
            quarantine_taint("h", "1x40 stale", instance="a"),
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="h", instance="a2"}',
                "values": "_x42 0x88",
            },
            {"series": 'kube_node_info{node="h", instance="a2"}', "values": "_x42 1x88"},
            quarantine_taint("h", "_x42 1x88", instance="a2"),
            {"series": 'kube_node_info{node="m", instance="b"}', "values": "1x130"},
        ],
        [("61m", "UnionDPGPUQuarantineHeld", [fired(node="h")])],
    ),
    # Node a is held from 11m until its release at 51m, and node b from 42m. The
    # namespace always has a held node after 11m, but neither node was held for an hour
    # until b is at 102m.
    (
        [
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="leader", node="a", reason="Xid79"}',
                "values": "1x50 stale",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="a"}',
                "values": "1x10 0x120",
            },
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="leader", node="b", reason="Xid79"}',
                "values": "_x30 1x100",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="b"}',
                "values": "_x30 1x11 0x89",
            },
            {"series": 'kube_node_info{node="a"}', "values": "1x130"},
            {"series": 'kube_node_info{node="b"}', "values": "_x30 1x100"},
            quarantine_taint("a", "1x50 stale"),
            quarantine_taint("b", "_x30 1x100"),
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="leader"}',
                "values": "0x10 1x30 2x9 1x80",
            },
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="follower"}',
                "values": "0x130",
            },
        ],
        [
            ("75m", "UnionDPGPUQuarantineHeld", []),
            ("100m", "UnionDPGPUQuarantineHeld", []),
            ("105m", "UnionDPGPUQuarantineHeld", [fired(node="b")]),
        ],
    ),
    # Node a is released at 59m, just before its 1h timer ends, while node b stays held.
    # The taint is gone from a at once, so only b fires.
    (
        [
            *[
                {
                    "series": 'union_gpuquarantine_node_quarantined{namespace="union", '
                    f'pod="leader", node="{node}", reason="Xid79"}}',
                    "values": values,
                }
                for node, values in (("a", "1x58 stale"), ("b", "1x90"))
            ],
            *[
                {
                    "series": 'kube_node_status_condition{condition="GPUXidCritical", '
                    f'status="true", node="{node}"}}',
                    "values": "0x90",
                }
                for node in "ab"
            ],
            {"series": 'kube_node_info{node="a"}', "values": "1x90"},
            {"series": 'kube_node_info{node="b"}', "values": "1x90"},
            quarantine_taint("a", "1x58 stale"),
            quarantine_taint("b", "1x90"),
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="leader"}',
                "values": "2x58 1x31",
            },
        ],
        [("61m", "UnionDPGPUQuarantineHeld", [fired(node="b")])],
    ),
    # kube-state-metrics stops reporting node c, whose fault is still current, while
    # node d is held. Only d fires: c's missing condition is no evidence it cleared.
    (
        [
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="leader", node="c", reason="Xid79"}',
                "values": "1x90",
            },
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="leader", node="d", reason="Xid79"}',
                "values": "1x90",
            },
            {
                "series": 'kube_node_status_condition{condition="GPUXidCritical", status="true", node="d"}',
                "values": "0x90",
            },
            {"series": 'kube_node_info{node="d"}', "values": "1x90"},
            quarantine_taint("d", "1x90"),
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="leader"}',
                "values": "1x90",
            },
        ],
        [("75m", "UnionDPGPUQuarantineHeld", [fired(node="d")])],
    ),
    # The operator counts no held node, so a node kube-state-metrics reports without a
    # true condition does not fire either.
    (
        [
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="union", pod="leader", node="e", reason="Xid79"}',
                "values": "1x90",
            },
            {"series": 'kube_node_info{node="e"}', "values": "1x90"},
            quarantine_taint("e", "1x90"),
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="leader"}',
                "values": "0x90",
            },
        ],
        [("75m", "UnionDPGPUQuarantineHeld", [])],
    ),
    # A second dataplane on the same Prometheus holds node f, and its operator counts
    # it. This release holds no node, so its alert stays quiet.
    (
        [
            {
                "series": 'union_gpuquarantine_node_quarantined{namespace="other", pod="leader", node="f", reason="Xid79"}',
                "values": "1x90",
            },
            {"series": 'kube_node_info{node="f"}', "values": "1x90"},
            quarantine_taint("f", "1x90"),
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="other", pod="leader"}',
                "values": "1x90",
            },
            {
                "series": 'union_gpuquarantine_held_nodes{namespace="union", pod="leader"}',
                "values": "0x90",
            },
        ],
        [("75m", "UnionDPGPUQuarantineHeld", [])],
    ),
]


# At 150m over a 1h range: a fault from long before, one on a node replaced within
# the range, a new one, one more on an old series, Xid and SXid faults with the same
# code, a new series that never counted a fault, a new series that counts five
# faults, restarts in place and counts one more with the same labels, a new series
# scraped once before its node went, an old series whose scrapes stopped for 20
# minutes over the start of the range, an old series at 6 whose watcher restarts
# in place at the start of the range and counts one new fault, an old series at 6
# that counts one more fault in the first scrape of the range, the same with only that
# scrape in the range, and one that also restarts in place within the range.
FAULT_TABLE_SERIES = [
    faults("old", "1x180"),
    faults("replaced", "_x100 1x10 stale"),
    faults("new", "_x120 1x60"),
    faults("bumped", "1x100 2x80"),
    faults("both-kinds", "_x120 1x60"),
    faults("both-kinds", "_x120 1x60", kind="sxid"),
    faults("zero", "_x120 0x60"),
    faults("restarted", "_x100 1+1x4 5x5 stale _x4 1x40"),
    faults("single-scrape", "_x140 1 stale"),
    faults("gap", "1x80 _x20 1x50"),
    faults("boundary-restart", "6x85 _x5 1x60"),
    faults("boundary-step", "6x90 7x60"),
    faults("boundary-step-single", "6x90 7 stale"),
    faults("boundary-step-reset", "6x90 7x10 1x49"),
]
FAULT_TABLE_ROWS = [
    ("replaced", "xid", 1),
    ("new", "xid", 1),
    # increase() extrapolates 59 minutes of samples to the 60 minute range.
    ("bumped", "xid", 60 / 59),
    ("both-kinds", "xid", 1),
    ("both-kinds", "sxid", 1),
    # The last count plus the five before the restart, which increase() extrapolates
    # by half a scrape interval over the 50 minutes the series was sampled.
    ("restarted", "xid", 1 + 5 * 91 / 90),
    ("single-scrape", "xid", 1),
    # increase() sees only the flat 1s after the restart, so the first value counts.
    ("boundary-restart", "xid", 1),
    # increase() sees only the flat 7s, so the step from the 6 before the range counts.
    ("boundary-step", "xid", 1),
    ("boundary-step-single", "xid", 1),
    # With a reset in the range the first value is not known, so only the fault after
    # the restart counts, extrapolated like bumped. The rise at the start is lost.
    ("boundary-step-reset", "xid", 60 / 59),
]


class GpuPromtoolTest(unittest.TestCase):
    def setUp(self):
        if shutil.which(PROMTOOL):
            return
        if os.environ.get("CI"):
            self.fail("promtool is not installed, and CI must run these checks")
        self.skipTest("promtool is not installed")

    def promtool_test(self, rules, tests):
        with tempfile.TemporaryDirectory() as directory:
            rule_file = Path(directory) / "rules.yaml"
            rule_file.write_text(yaml.safe_dump({"groups": [{"name": "gpu", "rules": rules}]}))
            test_file = Path(directory) / "tests.yaml"
            test_file.write_text(yaml.safe_dump({"rule_files": [str(rule_file)], "tests": tests}))
            result = subprocess.run(
                [PROMTOOL, "test", "rules", str(test_file)], text=True, capture_output=True
            )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_alerts_fire_as_documented(self):
        rules = list(gpu_alerts(render({**WATCHER, **QUARANTINE, **ALERTING})).values())
        # promtool compares annotations too; these cases check the expressions.
        for rule in rules:
            rule.pop("annotations")
        tests = [
            {
                "interval": "1m",
                "input_series": series,
                "alert_rule_test": [
                    {"eval_time": at, "alertname": alert, "exp_alerts": expected}
                    for at, alert, expected in checks
                ],
            }
            for series, checks in PROMTOOL_CASES
        ]
        self.promtool_test(rules, tests)

    def test_dashboard_fault_table_counts_faults_in_the_range(self):
        panels = dashboard(render(WATCHER))["panels"]
        table = next(p for p in panels if p["title"] == "Critical GPU faults in the time range")
        expr = table["targets"][0]["expr"]
        expr = expr.replace("$namespace", "union").replace("$__range", "1h")
        rows = [
            {
                "labels": f'{{node="{node}", gpu="0", kind="{kind}", code="79"}}',
                "value": value,
            }
            for node, kind, value in FAULT_TABLE_ROWS
        ]
        test = {
            "interval": "1m",
            "input_series": FAULT_TABLE_SERIES,
            "promql_expr_test": [{"expr": expr, "eval_time": "150m", "exp_samples": rows}],
        }
        self.promtool_test([], [test])


if __name__ == "__main__":
    unittest.main()
