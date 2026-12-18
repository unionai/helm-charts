#!/usr/bin/env python3
"""The inline leaseworker's Deployment against what it shares with the leaseworker.

Ported from unionai/cloud operator/deploy/helm/ci/check-inline-leaseworker.sh. What it
gets wrong fails quietly, as orchestrator tasks that wait in the queue:

- Its worker name. The leasor keeps one stream per worker name, so it must differ from
  the leaseworker's: under one name each would replace the other's stream.
- Its control plane endpoint, credentials, service account and image: the leaseworker's.
- Its object storage. It reads the variables flyte-sdk reads, which must follow
  `storage` as the leaseworker's stow config does.
- Its liveness probe, /livez, which fails when the worker cannot get back to the leasor.
- Its pod labels: the chart-wide ones, which on Azure turn on workload identity, and
  never the leaseworker's selector.
"""

import os
import subprocess
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
CHART = ROOT / "charts/dataplane"
HELM = os.environ.get("HELM_BIN", "helm")
BASE = [
    "--set",
    "global.CONTROLPLANE_HOST=cp.example.com",
    "--set",
    "orgName=acme",
    "--set",
    "clusterName=dp1",
    "--set",
    "secrets.admin.clientId=client",
    "--set",
    "secrets.admin.clientSecret=secret",
]


def render(*args, namespace="union"):
    out = subprocess.run(
        [HELM, "template", "release-name", str(CHART), "-n", namespace, *BASE, *args],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return [doc for doc in yaml.safe_load_all(out) if isinstance(doc, dict)]


def find(docs, kind, name):
    return next((d for d in docs if d["kind"] == kind and d["metadata"]["name"] == name), None)


def worker(*args, **kwargs):
    return find(render(*args, **kwargs), "Deployment", "inline-leaseworker")


def container(deployment):
    return deployment["spec"]["template"]["spec"]["containers"][0]


def env(deployment):
    return {e["name"]: e.get("value", e.get("valueFrom")) for e in container(deployment)["env"]}


def secret_ref(name, key):
    return {"secretKeyRef": {"name": name, "key": key}}


class InlineLeaseworker(unittest.TestCase):
    def test_it_shares_the_leaseworkers_identity_but_not_its_name(self):
        docs = render()
        inline = find(docs, "Deployment", "inline-leaseworker")
        leaseworker = find(docs, "Deployment", "leaseworker")
        config = yaml.safe_load(find(docs, "ConfigMap", "leaseworker")["data"]["config.yaml"])

        command = container(inline)["command"]
        name = command[command.index("--name") + 1]
        self.assertEqual("inline-leaseworker", name)
        self.assertNotEqual(config["leaseworker"]["workerName"], name)

        got = env(inline)
        self.assertEqual(config["union"]["connection"]["host"], got["SANDBOX_ENDPOINT"])
        self.assertEqual(config["leaseworker"]["organization"], got["SANDBOX_ORG"])
        self.assertEqual(config["leaseworker"]["cluster"], got["SANDBOX_CLUSTER"])
        self.assertEqual(config["union"]["auth"]["clientId"], got["SANDBOX_CLIENT_ID"])
        self.assertEqual(
            config["union"]["auth"]["clientSecretLocation"], got["SANDBOX_CLIENT_SECRET_FILE"]
        )

        ours, theirs = inline["spec"]["template"]["spec"], leaseworker["spec"]["template"]["spec"]
        for field in ("serviceAccountName", "priorityClassName"):
            self.assertEqual(theirs[field], ours[field], field)
        self.assertEqual(theirs["containers"][0]["image"], ours["containers"][0]["image"])
        self.assertEqual(1, inline["spec"]["replicas"])
        self.assertEqual("Recreate", inline["spec"]["strategy"]["type"])
        self.assertEqual("/livez", container(inline)["livenessProbe"]["httpGet"]["path"])

    def test_the_worker_name_is_what_is_passed(self):
        command = container(worker("--set", "inlineLeaseworker.workerName=custom"))["command"]
        self.assertEqual("custom", command[command.index("--name") + 1])

    def test_it_follows_the_leaseworker_and_its_own_switch(self):
        self.assertIsNone(worker("--set", "leaseworker.enabled=false"))
        self.assertIsNone(worker("--set", "inlineLeaseworker.enabled=false"))

    def test_it_is_not_rendered_where_the_certificate_is_not_verified(self):
        self.assertIsNone(worker("--set", "config.union.connection.insecureSkipVerify=true"))

    def test_it_is_not_rendered_where_it_cannot_read_the_action_uris(self):
        oci = ["--set", "storage.provider=oci", "--set", "storage.bucketName=bucket"]
        self.assertIsNone(worker(*oci))
        self.assertIsNotNone(worker(*oci, "--set", "storage.metadataPrefix=s3://bucket"))
        self.assertIsNone(worker("--set", "storage.metadataPrefix=azblob://container"))

    def test_the_leaseworkers_raw_config_names_its_org_and_cluster(self):
        docs = render(
            "--set",
            "leaseworker.raw_config.cluster=other",
            "--set",
            "leaseworker.raw_config.organization=org2",
        )
        config = yaml.safe_load(find(docs, "ConfigMap", "leaseworker")["data"]["config.yaml"])
        got = env(find(docs, "Deployment", "inline-leaseworker"))
        self.assertEqual("other", got["SANDBOX_CLUSTER"])
        self.assertEqual("org2", got["SANDBOX_ORG"])
        self.assertEqual(config["leaseworker"]["cluster"], got["SANDBOX_CLUSTER"])
        self.assertEqual(config["leaseworker"]["organization"], got["SANDBOX_ORG"])

    def test_no_credentials_where_authentication_is_off(self):
        deployment = worker("--set", "config.union.auth.enable=false")
        self.assertNotIn("SANDBOX_CLIENT_ID", env(deployment))
        self.assertNotIn("volumes", deployment["spec"]["template"]["spec"])
        self.assertNotIn("volumeMounts", container(deployment))

    def test_an_insecure_connection_is_dialed_in_the_clear_without_credentials(self):
        deployment = worker(
            "--set",
            "config.union.connection.insecure=true",
            "--set",
            "secrets.admin.enable=false",
            "--set",
            "zero_trust.enabled=false",
        )
        got = env(deployment)
        self.assertEqual("http://cp.example.com", got["SANDBOX_ENDPOINT"])
        self.assertNotIn("SANDBOX_CLIENT_ID", got)
        self.assertNotIn("volumes", deployment["spec"]["template"]["spec"])

    def test_the_common_service_account_is_used_when_the_leaseworker_uses_it(self):
        spec = worker("--set", "commonServiceAccount.enabled=true")["spec"]["template"]["spec"]
        self.assertEqual("union-system", spec["serviceAccountName"])
        spec = worker("--set", "commonServiceAccount.enabled=false")["spec"]["template"]["spec"]
        self.assertEqual("leaseworker", spec["serviceAccountName"])

    def test_object_storage_follows_the_storage_values(self):
        s3 = ("FLYTE_AWS_ENDPOINT", "FLYTE_AWS_ACCESS_KEY_ID", "FLYTE_AWS_SECRET_ACCESS_KEY")
        cases = {
            "compat": (
                [
                    "storage.provider=compat",
                    "storage.endpoint=http://minio:9000",
                    "storage.accessKey=AK",
                    "storage.secretKey=SK",
                    "storage.region=us-east-1",
                ],
                {
                    "FLYTE_AWS_ENDPOINT": "http://minio:9000",
                    "FLYTE_AWS_ACCESS_KEY_ID": "AK",
                    "FLYTE_AWS_SECRET_ACCESS_KEY": "SK",
                    "AWS_REGION": "us-east-1",
                },
                ("FLYTE_AWS_S3_ADDRESSING_STYLE",),
            ),
            "compat-virtual-hosted": (
                [
                    "storage.provider=compat",
                    "storage.endpoint=https://object.example.com",
                    "storage.s3ForcePathStyle=false",
                ],
                {
                    "FLYTE_AWS_ENDPOINT": "https://object.example.com",
                    "FLYTE_AWS_S3_ADDRESSING_STYLE": "virtual",
                },
                (),
            ),
            "aws-iam": (
                [
                    "storage.provider=aws",
                    "storage.authType=iam",
                    "storage.region=us-west-2",
                    "storage.accessKey=AK",
                    "storage.secretKey=SK",
                ],
                {"AWS_REGION": "us-west-2"},
                s3,
            ),
            "aws-accesskey": (
                [
                    "storage.provider=aws",
                    "storage.authType=accesskey",
                    "storage.accessKey=AK",
                    "storage.secretKey=SK",
                ],
                {"FLYTE_AWS_ACCESS_KEY_ID": "AK", "FLYTE_AWS_SECRET_ACCESS_KEY": "SK"},
                ("FLYTE_AWS_ENDPOINT",),
            ),
            "secret-ref": (
                [
                    "storage.provider=compat",
                    "storage.credentialsSecretRef.name=creds",
                    "storage.accessKey=AK",
                    "storage.secretKey=SK",
                ],
                {
                    "FLYTE_AWS_ACCESS_KEY_ID": secret_ref("creds", "access_key_id"),
                    "FLYTE_AWS_SECRET_ACCESS_KEY": secret_ref("creds", "secret_key"),
                },
                (),
            ),
            "gcs": (
                ["storage.provider=gcs", "storage.gcp.projectId=project"],
                {},
                (*s3, "AWS_REGION"),
            ),
            "custom-s3": (
                [
                    "storage.provider=custom",
                    "storage.custom.type=stow",
                    "storage.custom.stow.kind=s3",
                    "storage.custom.stow.config.endpoint=https://s3.example.com",
                    "storage.custom.stow.config.region=eu-west-1",
                    "storage.custom.stow.config.access_key_id=AK",
                    "storage.custom.stow.config.secret_key=SK",
                ],
                {
                    "FLYTE_AWS_ENDPOINT": "https://s3.example.com",
                    "AWS_REGION": "eu-west-1",
                    "FLYTE_AWS_ACCESS_KEY_ID": "AK",
                    "FLYTE_AWS_SECRET_ACCESS_KEY": "SK",
                },
                (),
            ),
            "custom-azure": (
                [
                    "storage.provider=custom",
                    "storage.custom.type=stow",
                    "storage.custom.stow.kind=azure",
                    "storage.custom.stow.config.account=acct",
                ],
                {"AZURE_STORAGE_ACCOUNT_NAME": "acct"},
                (*s3, "AWS_REGION", "AZURE_STORAGE_ACCOUNT_KEY"),
            ),
        }
        for case, (sets, expected, refused) in cases.items():
            with self.subTest(case):
                got = env(worker(*[arg for s in sets for arg in ("--set", s)]))
                for name, value in expected.items():
                    self.assertEqual(value, got.get(name), name)
                for name in refused:
                    self.assertNotIn(name, got)

    def test_referenced_storage_keys_restart_it_when_the_storage_config_changes(self):
        def annotations(*sets):
            deployment = worker(*[arg for s in sets for arg in ("--set", s)])
            return deployment["spec"]["template"]["metadata"].get("annotations", {})

        ref = "storage.credentialsSecretRef.name=creds"
        self.assertNotIn("storageChecksum", annotations())
        before = annotations(ref)["storageChecksum"]
        self.assertEqual(before, annotations(ref)["storageChecksum"])
        self.assertNotEqual(before, annotations(ref, "storage.region=eu-west-1")["storageChecksum"])

    def test_pod_labels_and_env_are_the_chart_wide_ones(self):
        deployment = worker(
            "--set-string",
            r"additionalPodLabels.azure\.workload\.identity/use=true",
            "--set",
            "additionalPodEnvVars.HTTPS_PROXY=http://proxy:3128",
            "--set",
            "inlineLeaseworker.podLabels.own=label",
            "--set",
            "inlineLeaseworker.podLabels.app=leaseworker",
        )
        labels = deployment["spec"]["template"]["metadata"]["labels"]
        self.assertEqual("true", labels["azure.workload.identity/use"])
        self.assertEqual("label", labels["own"])
        # Its selector is not a value to set: the leaseworker's would put its pods
        # behind the leaseworker's Service.
        self.assertEqual("inline-leaseworker", labels["app"])
        self.assertEqual("http://proxy:3128", env(deployment)["HTTPS_PROXY"])


if __name__ == "__main__":
    unittest.main()
