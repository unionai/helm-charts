#!/usr/bin/env python3
"""The operator config this chart renders for Radar has only keys the operator binary knows.

The operator loads its config in strict mode (unionai/cloud operator/root/main.go, StrictMode),
so one unknown key under proxy.radar or dataproxy.radar stops the operator and the operator
proxy from starting. This test reads the operator ConfigMap of each Radar snapshot under
tests/generated/ and checks every key there against the keys of the cloud Go structs below. It
also checks that proxy.radar.enabled and dataproxy.radar.enabled are true (without them the
proxy and the dataproxy serve nothing of Radar's), and that dataproxy.radar.fix is on where
Radar's fixes are.
"""

import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
GENERATED = ROOT / "tests/generated"
# Each snapshot, and whether the zero-trust dataproxy serves fix RPCs there (radar.config.fix).
SNAPSHOTS = {"dataplane.radar-secure.yaml": True, "dataplane.radar-shadow.yaml": False}

# The keys of the cloud structs. A dict is a nested struct; None is a leaf (any value).
# proxy.radar: RadarProxyConfig, RadarAgentProxyConfig, RadarAgentRequests and
# RadarJobsProxyConfig in unionai/cloud operator/dataproxy/config.go; RadarAgentMetricsConfig in
# operator/dataproxy/radar_metrics.go; cost is radar/config CostConfig.
PROXY_RADAR = {
    "enabled": None,
    "signingKeyPath": None,
    "storageContainer": None,
    "storagePrefix": None,
    "cost": None,
    "maxJobHours": None,
    "callerKeyPath": None,
    "requireDigest": None,
    "organization": None,
    "cluster": None,
    "conversationRetention": None,
    "indexMemoryMiB": None,
    "jobIndexMemoryMiB": None,
    "peers": None,
    "agent": {
        "url": None,
        "tokenTTL": None,
        "probeTimeout": None,
        "answerTimeout": None,
        "awakeFor": None,
        "dailyQuestions": None,
        "dailyDiagnoses": None,
        "modelFromSecret": None,
        "anthropicOnly": None,
        "inClusterAppsBlocked": None,
        "minScale": None,
        "requests": {"cpu": None, "memory": None},
        "prices": None,
        "metrics": None,
    },
    "jobs": {
        "relay": None,
        "maxTokens": None,
        "tokensPerProjectDay": None,
        "networkCheckImage": None,
    },
}
# dataproxy.radar: RadarConfig and RadarFixConfig in unionai/cloud dataproxy/config/config.go.
DATAPROXY_RADAR = {
    "enabled": None,
    "fix": {"enabled": None, "orgs": None, "developmentDomain": None},
    "callerKeyPath": None,
    "callerKeyPerCluster": None,
    "clusterName": None,
}


def unknown_keys(value, allowed, path):
    """Paths of keys in value that allowed does not have."""
    bad = []
    if not isinstance(value, dict):
        return [f"{path} (not a map)"]
    for key, sub in value.items():
        if key not in allowed:
            bad.append(f"{path}.{key}")
        elif allowed[key] is not None:
            bad.extend(unknown_keys(sub, allowed[key], f"{path}.{key}"))
    return bad


def operator_config(snapshot):
    for doc in yaml.safe_load_all((GENERATED / snapshot).read_text()):
        if doc and doc.get("kind") == "ConfigMap" and doc["metadata"]["name"] == "union-operator":
            return yaml.safe_load(doc["data"]["config.yaml"])
    raise AssertionError(f"{snapshot}: no union-operator ConfigMap")


class RadarOperatorConfigTest(unittest.TestCase):
    def test_keys_match_cloud_structs(self):
        for snapshot, fixes in SNAPSHOTS.items():
            config = operator_config(snapshot)
            for section, allowed in (("proxy", PROXY_RADAR), ("dataproxy", DATAPROXY_RADAR)):
                with self.subTest(snapshot=snapshot, section=section):
                    radar = (config.get(section) or {}).get("radar")
                    if section == "dataproxy" and "dataproxy" not in config:
                        continue  # Not zero trust: no dataplane dataproxy.
                    self.assertIsNotNone(radar, f"{section}.radar is missing")
                    self.assertEqual(unknown_keys(radar, allowed, f"{section}.radar"), [])
                    self.assertIs(
                        radar.get("enabled"), True, f"{section}.radar.enabled is not true"
                    )
                    if section == "dataproxy":
                        self.assertIs((radar.get("fix") or {}).get("enabled", False), fixes)


if __name__ == "__main__":
    unittest.main()
