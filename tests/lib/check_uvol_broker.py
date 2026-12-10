#!/usr/bin/env python3
"""Verify the broker's rendered identity and SCC grants."""

import sys

import yaml


def find(docs, kind, name):
    matches = [doc for doc in docs if doc["kind"] == kind and doc["metadata"]["name"] == name]
    assert len(matches) == 1, f"expected one {kind}/{name}, found {len(matches)}"
    return matches[0]


def main():
    mode, namespace, rbac_name, account, scc, pin = sys.argv[1:]
    docs = [doc for doc in yaml.safe_load_all(sys.stdin) if doc]

    service_account = find(docs, "ServiceAccount", account)
    template = find(docs, "DaemonSet", "union-uvol-broker")["spec"]["template"]
    assert service_account["metadata"]["namespace"] == namespace
    assert service_account["automountServiceAccountToken"] is False
    assert template["spec"]["serviceAccountName"] == account
    assert template["spec"]["automountServiceAccountToken"] is False
    expected_pin = scc if pin == "true" else None
    assert template["metadata"]["annotations"].get("openshift.io/required-scc") == expected_pin

    if mode == "kubernetes":
        for doc in docs:
            if doc["metadata"]["name"] == rbac_name:
                assert doc["kind"] not in {"SecurityContextConstraints", "Role", "RoleBinding"}
        return

    role = find(docs, "Role", rbac_name)
    binding = find(docs, "RoleBinding", rbac_name)
    assert role["metadata"]["namespace"] == binding["metadata"]["namespace"] == namespace
    assert role["rules"] == [
        {
            "apiGroups": ["security.openshift.io"],
            "resources": ["securitycontextconstraints"],
            "resourceNames": [scc],
            "verbs": ["use"],
        }
    ]
    assert binding["roleRef"] == {
        "apiGroup": "rbac.authorization.k8s.io",
        "kind": "Role",
        "name": rbac_name,
    }
    assert binding["subjects"] == [
        {"kind": "ServiceAccount", "name": account, "namespace": namespace}
    ]

    broker_config = find(docs, "ConfigMap", "union-uvol-broker")["data"]["broker.yaml"]
    assert {"blockAllow", "nodeCacheDir"}.isdisjoint(yaml.safe_load(broker_config)["uvolBroker"])
    if mode == "managed":
        constraints = find(docs, "SecurityContextConstraints", scc)
        assert constraints["volumes"] == ["configMap", "hostPath"]
        assert constraints["runAsUser"] == {"type": "MustRunAs", "uid": 0}
        assert constraints["allowHostDirVolumePlugin"] is True
        assert constraints["allowPrivilegedContainer"] is True
        assert not constraints["allowedCapabilities"]
        assert not constraints.get("users") and not constraints.get("groups")
        for field in ("allowHostNetwork", "allowHostPID", "allowHostIPC", "allowHostPorts"):
            assert constraints[field] is False, field
    else:
        assert mode == "existing"
        for doc in docs:
            if doc["metadata"]["name"] in {rbac_name, scc, "ignored-name"}:
                assert doc["kind"] != "SecurityContextConstraints"
        assert find(docs, "Role", scc)["rules"] == role["rules"]


if __name__ == "__main__":
    main()
