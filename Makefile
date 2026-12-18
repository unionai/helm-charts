KUBECONFIG ?= $(HOME)/.kube/config
CHART_DIR := charts/dataplane

TESTS_DIR := tests
$(TESTS_DIR):
	mkdir tests

GEN_DIR := $(TESTS_DIR)/generated
$(GEN_DIR): $(TESTS_DIR)
	mkdir -p $(TESTS_DIR)/generated

TMP_DIR := $(TESTS_DIR)/tmp
$(TMP_DIR): $(TESTS_DIR)
	mkdir -p $(TESTS_DIR)/tmp

.PHONY: generate-expected
generate-expected: $(GEN_DIR) vendor-crds
	./tests/run.sh generate

.PHONY: test
test: check-vendored-crds check-selfhosted-base-alias helm-test kubeconform-test check-image-paths check-image-prewarm check-values-schema python-test rbac-guard-test

.PHONY: snapshot-generator-test
snapshot-generator-test:
	bash ./tests/test-atomic-render.sh

.PHONY: rbac-guard-test
rbac-guard-test: requirements
	bash ./tests/test-rbac-guards.sh

# Gate on fully qualified image references. Reads the checked-in
# tests/generated/ corpus, so it needs neither network nor helm — but that
# means it is only as fresh as `make generate-expected`. helm-test is what
# enforces that freshness.
.PHONY: check-image-paths
check-image-paths:
	python3 scripts/check-image-paths.py

# charts/dataplane/values.schema.json is generated from the `# @schema` blocks
# in values.yaml (scripts/values_schema.py). The check fails when the committed
# file is stale, then verifies every value path Fleet writes
# (tests/fleet-values-paths.txt) is still accepted by the chart. No helm, no
# network.
.PHONY: values-schema
values-schema: requirements
	uv run python scripts/values_schema.py

.PHONY: check-values-schema
check-values-schema: requirements
	uv run python scripts/values_schema.py --check
	uv run python scripts/check_fleet_paths.py

# Unit tests for the Python tooling (invoke tasks and the scripts above).
# `python -m pytest` so the repo root is on sys.path for `tasks`.
.PHONY: python-test
python-test: requirements
	uv run python -m pytest -q tasks scripts

# The image pre-warm Job's image list is kept by hand; fail if a mirror test
# profile's snapshot pulls an image through the mirror that the Job doesn't
# warm. Reads tests/generated/, like check-image-paths.
.PHONY: check-image-prewarm
check-image-prewarm: requirements
	uv run python scripts/check-image-prewarm.py

# Vendored CRDs (crds/<name>/) — see crds/README.md.
# Each subdirectory has its own scripts/sync.sh (refresh from upstream chart)
# and scripts/check.sh (drift gate). These targets iterate so adding a new
# vendored set is a matter of creating crds/<name>/ with the same script
# layout — no Makefile edits required.

.PHONY: vendor-crds
vendor-crds:
	@set -e; for d in crds/*/; do \
	  if [ -x "$${d}scripts/sync.sh" ]; then \
	    echo ">> vendoring $${d}"; \
	    "$${d}scripts/sync.sh"; \
	  fi; \
	done

# Run every check and exit non-zero if any of them failed (instead of stopping
# at the first failure) so a single CI run surfaces all drift at once.
.PHONY: check-vendored-crds
check-vendored-crds:
	@fail=0; \
	for d in crds/*/; do \
	  if [ -x "$${d}scripts/check.sh" ]; then \
	    "$${d}scripts/check.sh" || fail=1; \
	  fi; \
	done; \
	exit $${fail}

.PHONY: helm-test
helm-test: $(TMP_DIR) snapshot-generator-test k3d-storage-test billing-test buildkit-arm-test workload-labels-test rbac-guard-test build-image-task-test inline-leaseworker-test radar-guards-test radar-operator-config-test metrics-drop-test
	./tests/run.sh helm

# Every Union workload the dataplane chart renders carries the component label the
# operator's cluster snapshot discovers workloads by; checked over tests/generated/.
.PHONY: workload-labels-test
workload-labels-test: requirements
	uv run python tests/test-workload-labels.py

# The inline leaseworker's Deployment against what it shares with the leaseworker:
# worker name, endpoint, credentials, object storage, liveness and pod labels.
.PHONY: inline-leaseworker-test
inline-leaseworker-test: requirements
	helm dependency update $(CHART_DIR)
	uv run python tests/test-inline-leaseworker.py

# Radar's guards (charts/dataplane/templates/radar/_radar.tpl) fail every unsafe combination
# of settings, and Radar renders nothing while it is off.
.PHONY: radar-guards-test
radar-guards-test:
	helm dependency update $(CHART_DIR)
	./tests/test-radar-guards.sh

# The operator config Radar's snapshots render has only keys the cloud operator's structs have:
# the operator loads its config in strict mode, so an unknown key stops it.
.PHONY: radar-operator-config-test
radar-operator-config-test: requirements
	uv run python tests/test-radar-operator-config.py

# With Radar on, every remote_write the dataplane chart renders (zero trust or not) drops Radar's
# series first, which stay in the data plane; NOTES names the subcharts' remote_writes that lack
# the drop.
.PHONY: metrics-drop-test
metrics-drop-test:
	helm dependency update $(CHART_DIR)
	./tests/test-metrics-drop.sh

.PHONY: k3d-storage-test
k3d-storage-test:
	python3 tests/test-k3d-storage.py

.PHONY: billing-test
billing-test: requirements
	helm dependency update $(CHART_DIR)
	uv run python tests/test-operator-billing.py

.PHONY: buildkit-arm-test
buildkit-arm-test: requirements
	helm dependency update $(CHART_DIR)
	uv run python tests/test-buildkit-arm.py

# Keep in sync with the flyte pin in the cloud repo's imagebuild/build-image-bootstrap/Dockerfile.
BUILD_IMAGE_TASK_FLYTE_VERSION ?= 2.13.3

.PHONY: build-image-task-test
build-image-task-test:
	uv run --no-project --with flyte==$(BUILD_IMAGE_TASK_FLYTE_VERSION) --with kubernetes python tests/test-build-image-task.py

.PHONY: kubeconform-test
kubeconform-test:
	./tests/run.sh kubeconform

.PHONY: requirements
requirements:
	uv sync

# Bump all lockstep charts to the next version. For a pre-release of the next
# version, pass PRERELEASE=alpha or PRERELEASE=beta, e.g.
#   make gen_version_bump                  # 2026.6.9 -> 2026.6.10
#   make gen_version_bump PRERELEASE=beta  # 2026.6.9 -> 2026.6.10-beta.0
PRERELEASE ?=
_PRERELEASE_FLAG = $(if $(PRERELEASE),--prerelease $(PRERELEASE),)

.PHONY: gen_version_bump
gen_version_bump: requirements
	uv run invoke builder.version-bumper --file charts/controlplane/Chart.yaml $(_PRERELEASE_FLAG)
	uv run invoke builder.version-bumper --file charts/dataplane/Chart.yaml $(_PRERELEASE_FLAG)
	uv run invoke builder.version-bumper --file charts/dataplane-crds/Chart.yaml $(_PRERELEASE_FLAG)
	uv run invoke builder.version-bumper --file charts/knative-migration/Chart.yaml $(_PRERELEASE_FLAG)
	uv run invoke builder.version-bumper --file charts/sandbox/Chart.yaml $(_PRERELEASE_FLAG)
	uv run invoke builder.version-bumper --file charts/onebox/Chart.yaml $(_PRERELEASE_FLAG)
	uv run invoke builder.version-bumper --file charts/selfhosted-base/Chart.yaml $(_PRERELEASE_FLAG)

.PHONY: gen_dataplane_release
gen_dataplane_release: requirements
	uv run invoke builder.release --chart dataplane

.PHONY: gen_dataplane_crds_release
gen_dataplane_crds_release: requirements
	uv run invoke builder.release --chart dataplane-crds

.PHONY: gen_knative_migration_release
gen_knative_migration_release: requirements
	uv run invoke builder.release --chart knative-migration

.PHONY: gen_sandbox_release
gen_sandbox_release: requirements
	uv run invoke builder.release --chart sandbox

.PHONY: gen_onebox_release
gen_onebox_release: requirements
	uv run invoke builder.release --chart onebox

.PHONY: gen_selfhosted_base_release
gen_selfhosted_base_release: requirements
	uv run invoke builder.release --chart selfhosted-base

.PHONY: release-notes-dry-run
release-notes-dry-run:
	./scripts/generate-release-notes.sh

.PHONY: lint
lint: lint-dataplane lint-dataplane-crds lint-knative-migration lint-sandbox lint-onebox lint-selfhosted-base

.PHONY: lint-dataplane
lint-dataplane:
	helm lint charts/dataplane
	# Each canonical overlay stack, so Helm validates values.schema.json against them.
	helm lint charts/dataplane -f charts/dataplane/values.aws.yaml
	helm lint charts/dataplane -f charts/dataplane/values.gcp.yaml
	helm lint charts/dataplane -f charts/dataplane/values.azure.yaml
	helm lint charts/dataplane -f charts/dataplane/values.k3d.yaml
	helm lint charts/dataplane -f charts/dataplane/values.aws.yaml -f charts/dataplane/values.openshift.yaml

.PHONY: lint-dataplane-crds
lint-dataplane-crds:
	helm lint charts/dataplane-crds

.PHONY: lint-knative-migration
lint-knative-migration:
	helm lint charts/knative-migration

.PHONY: lint-sandbox
lint-sandbox:
	helm lint charts/sandbox

.PHONY: lint-onebox
lint-onebox:
	helm lint charts/onebox --values tests/values/onebox.default.yaml

.PHONY: lint-selfhosted-base
lint-selfhosted-base:
	helm lint charts/selfhosted-base --values tests/values/onebox.default.yaml

# charts/onebox is published as an alias of charts/selfhosted-base.
.PHONY: check-selfhosted-base-alias
check-selfhosted-base-alias:
	./scripts/check-selfhosted-base-alias.sh

.PHONY: generate-metrics-manifest
generate-metrics-manifest:
	python3 scripts/extract-metrics.py > metrics-manifest.yaml
