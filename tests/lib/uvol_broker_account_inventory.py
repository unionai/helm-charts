#!/usr/bin/env python3
"""Discover occupied account names from an ordinary Helm render."""

import re
import sys

import yaml


def objects(docs):
    for doc in docs:
        if not doc:
            continue
        kind = doc["kind"]
        items = doc.get("items")
        if kind.endswith("List") and isinstance(items, list):
            inferred = {"kind": kind.removesuffix("List"), "apiVersion": doc["apiVersion"]}
            for item in items:
                if kind != "List" and not (item.get("kind") or item.get("apiVersion")):
                    item = item | inferred
                yield from objects([item])
        else:
            yield doc


def account_references(object_fields):
    for key in ("serviceAccountName", "serviceAccount"):
        if account := object_fields.get(key):
            yield account
    for key in ("spec", "template", "jobTemplate"):
        if isinstance(nested := object_fields.get(key), dict):
            yield from account_references(nested)


def main():
    namespace, chart_aliases = sys.argv[1:]
    manifests = sys.stdin.read()
    for chart in chart_aliases.split(","):
        path = "/charts/".join(chart.split("/"))
        assert re.search(
            rf"^# Source: dataplane/charts/{re.escape(path)}/templates/", manifests, re.M
        ), f"expected {chart} in the normal Helm render"

    occupied = set()
    for doc in objects(yaml.safe_load_all(manifests)):
        metadata = doc.get("metadata", {})
        if (metadata.get("namespace") or namespace) != namespace:
            continue
        if doc["kind"] == "ServiceAccount":
            occupied.add(metadata["name"])
        occupied.update(account_references(doc))

    occupied.discard("default")
    assert occupied, "expected occupied account names in the normal Helm render"
    print("\n".join(sorted(occupied)))


if __name__ == "__main__":
    main()
