#!/usr/bin/env bash
# Checks the Radar guards in charts/dataplane/templates/radar/_radar.tpl: settings that turn fixes
# or jobs on, in any spelling the runtime's case-insensitive config loader accepts, must fail
# the render unless every security requirement is met; the agent must fail without its signing
# key, its view-only app or app serving; complete settings must render, and Radar renders nothing
# when it is off. The agent's model guards (templates/radar/_agent.tpl): each provider renders with
# what it needs and fails with a plain message without it, the console's settings are used only
# when the values set no key and the proxy has a secret store, the agent's egress policy allows
# only what the provider needs, and the replica bounds (minScale, maxScale) stay in order. The
# security audit of 2026-11-13 (H1, H2, M1 to M5): jobs are refused with the reason and no shared
# job identity renders; Radar is refused where tasks share the release namespace; the proxy and
# runtime NetworkPolicies admit named pods on named ports; radar.config.jobs is refused; the cloud
# comes from the storage settings too. Mirrors operator/deploy/helm/ci/check-radar-guards.sh and
# check-radar-agent-guards.sh in unionai/cloud.
#
#   tests/test-radar-guards.sh
set -euo pipefail

SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )
chart="${SCRIPT_DIR}/../charts/dataplane"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/radar-guards.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/base.yaml" <<'YAML'
global:
  CONTROLPLANE_HOST: test-controlplane-host
  CLUSTER_NAME: test-cluster-name
  ORG_NAME: test-org-name
  AUTH_CLIENT_ID: test-auth-client-id
  METADATA_BUCKET: test-metadata-bucket
  FAST_REGISTRATION_BUCKET: test-fast-registration-bucket
secrets:
  admin:
    clientSecret: test-not-real-secret
# Radar needs tasks in namespaces of their own (H2); single-namespace mode is checked on its own
# below.
singleNamespace: false
# Radar needs a caller key or the proxy NetworkPolicy before it serves anything; checked on its own
# below.
radar:
  callerAuth: {secretName: radar-caller}
YAML

cat > "$tmp/secure.yaml" <<'YAML'
radar:
  enabled: true
  auth: {appId: acme-dp-1-radar}
  signing: {secretName: radar-signing}
  callerAuth: {secretName: radar-caller}
  storageContainer: acme-radar
  serviceAccount: {create: true}
  proxyNetworkPolicy: {enabled: true}
  fixWriter: {secretName: union-radar-fix-writer}
YAML

# The agent's namespace (<release namespace>-radar-agent) is refused as a task namespace, and the
# default template {{ project }}-{{ domain }} can make it, so the agent needs a fixed prefix in
# each place the template is read.
cat > "$tmp/agent-ns-template.yaml" <<'YAML'
namespace_mapping:
  template: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
config:
  configOverrides:
    namespace_mapping:
      template: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
YAML

cat > "$tmp/agent.yaml" <<'YAML'
apps:
  enabled: true
radar:
  enabled: true
  auth: {appId: acme-dp-1-radar}
  signing: {secretName: radar-signing}
  agent:
    enabled: true
    model: {baseURL: "http://llm-gateway.union.svc.cluster.local/v1"}
YAML

# What the agent needs whatever the provider, then each provider's settings.
cat > "$tmp/agent-base.yaml" <<'YAML'
apps:
  enabled: true
radar:
  enabled: true
  auth: {appId: acme-dp-1-radar}
  signing: {secretName: radar-signing}
  agent:
    enabled: true
YAML
cat "$tmp/agent-ns-template.yaml" >>"$tmp/agent.yaml"
cat "$tmp/agent-ns-template.yaml" >>"$tmp/agent-base.yaml"
cat > "$tmp/anthropic.yaml" <<'YAML'
radar:
  agent:
    model:
      provider: anthropic
      apiKeySecret: {name: radar-agent-model, key: api-key}
YAML
cat > "$tmp/openai.yaml" <<'YAML'
radar:
  agent:
    model:
      provider: openai
      baseURL: https://llm-gateway.example.com/v1
YAML
cat > "$tmp/egress.yaml" <<'YAML'
radar:
  agent:
    networkPolicy:
      egress:
        enabled: true
        controlPlaneCIDRs: [203.0.113.0/24]
YAML
cat > "$tmp/gateway-egress.yaml" <<'YAML'
radar:
  agent:
    networkPolicy:
      egress:
        model:
          - to: [{ipBlock: {cidr: 198.51.100.7/32}}]
            ports: [{protocol: TCP, port: 443}]
YAML

render() { helm template t "$chart" --namespace union -f "$tmp/base.yaml" "$@" >"$tmp/out" 2>"$tmp/err"; }
failures=0
must_render() {
  if ! render "$@"; then echo "FAIL: should render: $*"; cat "$tmp/err"; failures=$((failures + 1)); fi
}
must_fail() {
  local want="$1"; shift
  if render "$@"; then echo "FAIL: should not render: $*"; failures=$((failures + 1));
  elif ! grep -q "$want" "$tmp/err"; then echo "FAIL: $* failed without \"$want\":"; cat "$tmp/err"; failures=$((failures + 1)); fi
}
# must_contain <text> <helm args...>: renders, and the output holds text.
must_contain() {
  local want="$1"; shift
  must_render "$@"
  if ! grep -qF -- "$want" "$tmp/out"; then echo "FAIL: $* rendered without \"$want\""; failures=$((failures + 1)); fi
}
# must_not_contain <text> <helm args...>: renders, and the output does not hold text.
must_not_contain() {
  local want="$1"; shift
  must_render "$@"
  if grep -qF -- "$want" "$tmp/out"; then echo "FAIL: $* rendered \"$want\""; failures=$((failures + 1)); fi
}
# One rendered template of the last render, then a check that it contains (or lacks) a string.
# grep reads it all (no -q), so awk never dies of SIGPIPE under pipefail.
source_of() { awk -v f="$1" '/^# Source: /{p=(index($0, f) > 0); next} /^---/{p=0} p' "$tmp/out"; }
policy() { source_of templates/radar/agent-networkpolicy.yaml; }
service() { source_of templates/radar/agent-service.yaml; }
proxyconfig() { source_of templates/operator/configmap.yaml; }
radarconfig() { source_of templates/radar/configmap.yaml; }
proxydeploy() { source_of templates/operator/deployment-proxy.yaml; }
expect() {
  local where="$1" want="$2"
  if ! "$where" | grep -F -- "$want" >/dev/null; then echo "FAIL: $where lacks \"$want\""; failures=$((failures + 1)); fi
}
expect_not() {
  local where="$1" want="$2"
  if "$where" | grep -F -- "$want" >/dev/null; then echo "FAIL: $where has \"$want\""; failures=$((failures + 1)); fi
}
# expect_monitoring_peer <where>: the part holds the monitoring namespace as one peer together with
# Prometheus's pod selector (review 64 item 2), not the whole namespace. Indentation is stripped
# and lines joined with "|", so a "- " starts a new peer.
monitoring_peer='- namespaceSelector:|matchLabels:|kubernetes.io/metadata.name: monitoring|podSelector:|matchLabels:|app.kubernetes.io/name: prometheus|'
expect_monitoring_peer() {
  if ! "$1" | sed 's/^ *//' | tr '\n' '|' | grep -F -- "$monitoring_peer" >/dev/null; then
    echo "FAIL: $1 lacks the monitoring namespace's peer with Prometheus's pod selector"; failures=$((failures + 1))
  fi
}

# Off by default: nothing of Radar renders.
for text in "app: radar" "/etc/union/radar-" "RADAR_"; do
  must_not_contain "$text" --set apps.enabled=true --set zero_trust.enabled=true
done
must_render --set radar.enabled=true
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true

# Radar needs a caller key or the proxy NetworkPolicy, whatever else is on.
must_fail "callerAuth.secretName or radar.proxyNetworkPolicy.enabled" --set radar.enabled=true --set radar.callerAuth.secretName= --set radar.proxyNetworkPolicy.enabled=false
# The proxy NetworkPolicy is on by default, so Radar with defaults keeps task pods off the proxy:
# both ingress rules name who may connect.
proxypolicy() { source_of templates/radar/networkpolicy-proxy.yaml; }
must_render --set radar.enabled=true --set radar.callerAuth.secretName=
expect proxypolicy "kind: NetworkPolicy"
expect proxypolicy "kubernetes.io/metadata.name: monitoring"
froms=$(proxypolicy | grep -c -- "- from:" || true)
if [ "$froms" != 2 ]; then echo "FAIL: the proxy NetworkPolicy has $froms from rules, want 2"; failures=$((failures + 1)); fi
# M1: as the union-operator chart, the policy admits named pods only, never the whole release
# namespace (where the image builder runs build steps): the main port from the operator, the
# dataproxy, the proxy itself (its tunnel) and Radar's agent; the debug port (metrics and the
# profiler) from the operator, the chart's Prometheus and metricsFrom. Each rule names its port.
expect_not proxypolicy "kubernetes.io/metadata.name: union"
expect proxypolicy "app.kubernetes.io/name: union-operator"
expect proxypolicy "app.kubernetes.io/name: union-dataproxy"
expect proxypolicy "app.kubernetes.io/name: operator-proxy"
expect proxypolicy "app.kubernetes.io/name: prometheus"
expect proxypolicy "port: http"
expect proxypolicy "port: debug"
expect_not proxypolicy "app: radar-agent"
expect_not proxypolicy "ingress-nginx"
portlists=$(proxypolicy | grep -c -- "ports:" || true)
if [ "$portlists" != 2 ]; then echo "FAIL: the proxy NetworkPolicy has $portlists port lists, want 2 (one per rule)"; failures=$((failures + 1)); fi
# The http rule holds no Prometheus, and the debug rule no dataproxy or agent.
httprule() { proxypolicy | awk '/- from:/{n++} n==1'; }
debugrule() { proxypolicy | awk '/- from:/{n++} n==2'; }
expect_not httprule "app.kubernetes.io/name: prometheus"
expect_not debugrule "union-dataproxy"
# Review 64 item 2: the debug port serves the profiler, whose heap profile holds the proxy's keys,
# so of the monitoring namespace only its Prometheus is admitted, not Grafana or exporters.
expect_monitoring_peer debugrule
if [ "$(debugrule | grep -c "namespaceSelector" || true)" != 1 ]; then
  echo "FAIL: the proxy's debug rule has a namespaceSelector peer besides the monitoring one"; failures=$((failures + 1))
fi
must_render -f "$tmp/agent.yaml"
expect proxypolicy "app: radar-agent"
expect_not debugrule "radar-agent"
# The chart's ingress routes to the proxy: its own ingress-nginx is admitted, and another
# controller must be listed in radar.proxyNetworkPolicy.from.
must_render --set radar.enabled=true --set ingress.enabled=true --set ingress-nginx.enabled=true
expect httprule "app.kubernetes.io/name: ingress-nginx"
must_fail "list the ingress controller in radar.proxyNetworkPolicy.from" --set radar.enabled=true --set ingress.enabled=true
must_render --set radar.enabled=true --set ingress.enabled=true \
  --set-json 'radar.proxyNetworkPolicy.from=[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"ingress"}}}]'
expect httprule "kubernetes.io/metadata.name: ingress"
# Review 64 item 6: the chart's ingress-nginx is admitted by its name label in the release
# namespace, so another name or namespace for it needs radar.proxyNetworkPolicy.from too.
must_fail "list the ingress controller in radar.proxyNetworkPolicy.from" --set radar.enabled=true --set ingress.enabled=true \
  --set ingress-nginx.enabled=true --set ingress-nginx.namespaceOverride=ingress
must_fail "list the ingress controller in radar.proxyNetworkPolicy.from" --set radar.enabled=true --set ingress.enabled=true \
  --set ingress-nginx.enabled=true --set ingress-nginx.nameOverride=nginx
must_render --set radar.enabled=true --set ingress.enabled=true --set ingress-nginx.enabled=true --set ingress-nginx.namespaceOverride=ingress \
  --set-json 'radar.proxyNetworkPolicy.from=[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"ingress"}}}]'
# The defaults, written out, still match the labels the policy admits.
must_render --set radar.enabled=true --set ingress.enabled=true --set ingress-nginx.enabled=true \
  --set ingress-nginx.namespaceOverride=union --set ingress-nginx.nameOverride=ingress-nginx
expect httprule "app.kubernetes.io/name: ingress-nginx"

# M2: a NetworkPolicy on the Radar runtime, on by default: only the chart's Prometheus and
# metricsFrom, on the debug port the deployment names; the profiler only with radar.enablePprof.
runtimepolicy() { source_of templates/radar/networkpolicy-runtime.yaml; }
runtimedeploy() { source_of templates/radar/deployment.yaml; }
must_render --set radar.enabled=true
expect runtimepolicy "kind: NetworkPolicy"
expect runtimepolicy "app: radar"
expect runtimepolicy "- Ingress"
expect runtimepolicy "app.kubernetes.io/name: prometheus"
expect runtimepolicy "port: debug"
# Review 64 item 2: a Prometheus in the monitoring namespace scrapes the runtime too, as one peer
# with its pod selector; never the release namespace.
expect_monitoring_peer runtimepolicy
expect_not runtimepolicy "kubernetes.io/metadata.name: union"
if [ "$(runtimepolicy | grep -c "namespaceSelector" || true)" != 1 ]; then
  echo "FAIL: the runtime policy has a namespaceSelector peer besides the monitoring one"; failures=$((failures + 1))
fi
expect runtimedeploy "name: debug"
expect runtimedeploy "containerPort: 10254"
expect_not radarconfig "enablePprof"
must_render --set radar.enabled=true --set radar.enablePprof=true
expect radarconfig "enablePprof: true"
must_render --set radar.enabled=true \
  --set-json 'radar.runtimeNetworkPolicy.metricsFrom=[{"namespaceSelector":{"matchLabels":{"kubernetes.io/metadata.name":"monitoring"}}}]'
expect runtimepolicy "kubernetes.io/metadata.name: monitoring"
must_render --set radar.enabled=true --set radar.runtimeNetworkPolicy.enabled=false
expect_not runtimepolicy "NetworkPolicy"
must_not_contain "name: radar-runtime" --set radar.enabled=false
must_render --set radar.enabled=true --set radar.callerAuth.secretName= --set radar.proxyNetworkPolicy.enabled=true
must_fail "callerAuth.secretName or radar.proxyNetworkPolicy.enabled" -f "$tmp/secure.yaml" \
  --set radar.callerAuth.secretName= --set radar.proxyNetworkPolicy.enabled=false

# A serverless (multi-org) cluster refuses Radar until caller keys are per org, by either marker; a
# cluster without Radar still renders.
crm=clusterresourcesync.config
must_fail "serverless (multi-org)" -f "$tmp/secure.yaml" --set "$crm.clusterResourcesPrivate.app.isServerless=true"
must_fail "serverless (multi-org)" -f "$tmp/secure.yaml" --set "$crm.cluster_resources.isServerless=true"
must_render -f "$tmp/secure.yaml" --set "$crm.clusterResourcesPrivate.app.isServerless=false"
must_render --set "$crm.clusterResourcesPrivate.app.isServerless=true" --set "$crm.cluster_resources.isServerless=true"

# Turning writes on goes through the guards.
must_fail "radar.auth.appId" --set radar.enabled=true --set radar.config.fix.enabled=true
# H1, M4: jobs are not available in this chart. A job needs its own cloud credential, the jobs
# network check and the model relay, which only the union-operator chart in unionai/cloud has, so
# setting the job image fails the render with the reason, whatever else is set. No radar-job service
# account (and so no shared job identity) and no job NetworkPolicy render anywhere.
must_render --set radar.enabled=true
expect_not radarconfig "jobs:"
must_fail "jobs are not available in this chart" --set radar.enabled=true --set radar.jobs.image.repository=radar-job
must_fail "jobs are not available in this chart" -f "$tmp/secure.yaml" --set radar.jobs.image.repository=radar-job
must_fail "jobs are not available in this chart" -f "$tmp/secure.yaml" --set radar.jobs.image.repository=radar-job \
  --set clusterresourcesync.enabled=true \
  --set-string 'radar.jobs.serviceAccount.annotations.eks\.amazonaws\.com/role-arn=arn:aws:iam::1:role/job'
jobresources() { source_of templates/radar/job-resources.yaml; }
crsconfig() { source_of templates/clusterresourcesync/configmap.yaml; }
crsrole() { source_of templates/clusterresourcesync/serviceaccount.yaml; }
must_render -f "$tmp/secure.yaml" -f "$tmp/agent.yaml" --set clusterresourcesync.enabled=true \
  --set-string 'radar.jobs.serviceAccount.annotations.eks\.amazonaws\.com/role-arn=arn:aws:iam::1:role/job'
for text in "radar-job" "radar_job" "arn:aws:iam::1:role/job"; do
  if grep -qF -- "$text" "$tmp/out"; then echo "FAIL: rendered \"$text\" with jobs off"; failures=$((failures + 1)); fi
done
expect_not crsrole "networkpolicies"

# M3: radar.config.jobs cannot turn jobs on around the guards, in any spelling, and the runtime
# config has one agent key: the chart's agent settings are merged over radar.config.agent's.
must_fail "radar.config.jobs" --set radar.enabled=true --set radar.config.jobs.image=x/radar-job:1
must_fail "radar.config.jobs" -f "$tmp/secure.yaml" --set radar.config.jobs.image=x/radar-job:1
must_fail "radar.config.jobs" -f "$tmp/secure.yaml" --set radar.config.jobs.maxHours=2
for spelling in radar.config.Jobs.image radar.config.JOBS.image radar.config.Agent.enabled radar.config.AGENT.url; do
  must_fail "the chart reads only this spelling" -f "$tmp/secure.yaml" --set "$spelling=x"
done
must_render -f "$tmp/agent.yaml" --set radar.config.agent.timeout=30s --set radar.config.agent.url=http://other.example
agents=$(radarconfig | grep -c "^      agent:" || true)
if [ "$agents" != 1 ]; then echo "FAIL: the runtime config has $agents agent keys, want 1"; failures=$((failures + 1)); fi
expect radarconfig "url: http://radar-agent.union-radar-agent.svc.cluster.local"
expect_not radarconfig "http://other.example"
expect radarconfig "timeout: 600s"

# H2: tasks never share a namespace with Radar's keys and the operator proxy. In single-namespace
# mode (singleNamespace or its older name low_privilege true, or both unset: the chart's default)
# tasks run in the release
# namespace, so Radar fails the render, read-only or writing; so does a namespace template that
# puts every task in the release namespace or in the proxy's secret store namespace. Radar off still
# renders in that mode.
single="tasks in namespaces of their own"
must_fail "$single" --set radar.enabled=true --set singleNamespace=true
must_fail "$single" --set radar.enabled=true --set singleNamespace=null
must_fail "$single" --set radar.enabled=true --set singleNamespace=null --set low_privilege=true
must_fail "$single" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set singleNamespace=true
must_fail "$single" -f "$tmp/agent.yaml" --set singleNamespace=null --set low_privilege=true
# The message names the key to set.
must_fail "singleNamespace: false" --set radar.enabled=true --set singleNamespace=true
# Pre-creating namespaces is not what sets the scope: Radar renders with singleNamespace false
# whether this chart creates the work namespaces or not.
must_render --set radar.enabled=true --set namespaces.enabled=false
must_render --set radar.enabled=true --set namespaces.enabled=true
must_fail "$single" --set radar.enabled=true --set namespace_mapping.template=union
must_fail "$single" -f "$tmp/agent.yaml" --set namespace_mapping.template=union-secrets --set proxy.secretManager.namespace=union-secrets
cat > "$tmp/ns-template.yaml" <<'YAML'
namespace_mapping:
  template: '{{`{{ project }}`}}-{{`{{ domain }}`}}'
YAML
must_render --set radar.enabled=true -f "$tmp/ns-template.yaml"
must_render --set radar.enabled=true --set namespace_mapping.template=shared-tasks
# Review 64 item 3: a template per project or domain fails too when some project or domain makes it
# the release namespace or the secret store namespace; each placeholder stands for any name. An
# empty template is the operator's default, {{ project }}-{{ domain }}.
cat > "$tmp/ns-project.yaml" <<'YAML'
namespace_mapping:
  template: '{{`{{ project }}`}}'
YAML
cat > "$tmp/ns-tight.yaml" <<'YAML'
namespace_mapping:
  template: '{{`{{project}}`}}-{{`{{domain}}`}}'
YAML
cat > "$tmp/ns-prefix.yaml" <<'YAML'
namespace_mapping:
  template: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
YAML
must_fail "$single" --set radar.enabled=true -f "$tmp/ns-project.yaml"
must_fail "$single" --set radar.enabled=true -f "$tmp/ns-template.yaml" --namespace union-production
must_fail "$single" --set radar.enabled=true -f "$tmp/ns-tight.yaml" --namespace union-production
must_fail "$single" --set radar.enabled=true --namespace union-production
must_fail "$single" --set radar.enabled=true -f "$tmp/ns-template.yaml" --set proxy.secretManager.namespace=union-secrets
must_fail "$single" --set radar.enabled=true --set proxy.secretManager.namespace=union-secrets
must_render --set radar.enabled=true -f "$tmp/ns-prefix.yaml" --namespace union-production --set proxy.secretManager.namespace=union-secrets --set clusterresourcesync.enabled=true
must_fail "$single" --set radar.enabled=true -f "$tmp/ns-project.yaml" --namespace union-production
# The message names the template and the namespace it can produce.
must_fail "(unset, the loader's default) {{ project }}-{{ domain }} puts a project's tasks in union-production" --set radar.enabled=true --namespace union-production
must_render --set singleNamespace=true
must_render --set radar.enabled=false --set singleNamespace=null
# Every values path that puts a namespace template in a config file the operator, its proxy, the
# leaseworker, propeller or clusterresourcesync loads, in any key case, is checked: the guard reads
# the rendered files (radar.loadedNamespaceTemplates). One row per path: the --set that puts
# "union" there (the release namespace), and where the error must say it is. Copilot and reviews
# of PR 643, rounds 1 to 4.
crs="--set clusterresourcesync.enabled=true"
prop="--set flytepropeller.enabled=true"
while IFS='|' read -r extra set where; do
  [ -z "$set" ] && continue
  # shellcheck disable=SC2086
  must_fail "$where" --set radar.enabled=true $extra --set "$set=union"
  # The same path with a template no project or domain can turn into a Radar namespace renders.
  # shellcheck disable=SC2086
  must_render --set radar.enabled=true $extra --set "$set=tasks-shared"
done <<ROWS
|namespace_mapping.template|config.yaml: operator.org.namespaceTemplate puts every task in union
|leaseworker.config.namespace-template|ConfigMap leaseworker, config.yaml: leaseworker.namespace-template puts every task
|leaseworker.raw_config.Namespace-Template|ConfigMap leaseworker, config.yaml: leaseworker.Namespace-Template puts every task
|config.operator.org.NamespaceTemplate|config.yaml: operator.org.NamespaceTemplate puts every task
|config.configOverrides.operator.org.namespaceTemplate|config-overrides.yaml: operator.org.namespaceTemplate puts every task
|config.configOverrides.Operator.Org.NamespaceTemplate|config-overrides.yaml: Operator.Org.NamespaceTemplate puts every task
|config.configOverrides.namespace_mapping.template|config-overrides.yaml: namespace_mapping.template puts every task
|config.k8s.operator.org.namespaceTemplate|k8s.yaml: operator.org.namespaceTemplate puts every task
$crs|config.admin.namespace_mapping.template|ConfigMap union-clusterresourcesync-config, admin.yaml: namespace_mapping.template puts every task
$crs|config.domain.namespace_mapping.template|ConfigMap union-clusterresourcesync-config
$crs|clusterresourcesync.config.namespace_mapping.template|ConfigMap union-clusterresourcesync-config
$prop|config.core.namespace_config.namespace_mapping.Template|ConfigMap flyte-propeller-config, core.yaml: namespace_config.namespace_mapping.Template puts every task
ROWS
# Copilot fix8: every secret store namespace the loaded config sets (k8sConfig.namespace, any case,
# any file) counts, not only proxy.secretManager.namespace. The default template can make
# flytesnacks-development, so a store there fails; a store in the release namespace renders.
while IFS='|' read -r set where; do
  [ -z "$set" ] && continue
  must_fail "puts a project's tasks in flytesnacks-development for some project or domain name: a secret store namespace ($where)" \
    --set radar.enabled=true --set "$set=flytesnacks-development"
  must_render --set radar.enabled=true --set "$set=union"
done <<ROWS
config.proxy.smConfig.k8sConfig.namespace|ConfigMap union-operator, config.yaml: proxy.smConfig.k8sConfig.namespace
config.configOverrides.proxy.smConfig.k8sConfig.namespace|ConfigMap union-operator, config-overrides.yaml: proxy.smConfig.k8sConfig.namespace
config.core.webhook.embeddedSecretManagerConfig.k8sConfig.namespace|ConfigMap leaseworker, webhook.yaml: webhook.embeddedSecretManagerConfig.k8sConfig.namespace
ROWS
# Beside the default k8sConfig, another case of it is refused whatever it holds (review fix12): the
# loader would keep one of the two at random.
must_fail "proxy.smConfig.K8sConfig and proxy.smConfig.k8sConfig in ConfigMap union-operator, config.yaml differ only in case" \
  --set radar.enabled=true --set config.proxy.smConfig.K8sConfig.Namespace=union
# Copilot fix9: each section a loader reads (radar.loaderSections) counts with the loader's default
# when the config leaves it without a string, however: the key null or missing, a parent null or
# missing, in the values or in a rendered override file. Stores: template fl{{ project }} reaches
# flyte (the default), not union. Templates: {{ project }}-{{ domain }} reaches union-production.
cat > "$tmp/fl.yaml" <<'YAML'
namespace_mapping:
  template: 'fl{{`{{ project }}`}}'
YAML
cat > "$tmp/safe.yaml" <<'YAML'
namespace_mapping:
  template: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
YAML
lwoff="--set leaseworker.enabled=false"
podwh="--set leaseworker.enabled=false --set flytepropeller.enabled=false --set flytepropellerwebhook.enabled=true"
proxystore="ConfigMap union-operator: proxy.smconfig.k8sconfig.namespace (unset, the loader's default)"
whstore="webhook.embeddedsecretmanagerconfig.k8sconfig.namespace (unset, the loader's default)"
sectiontpl="(unset, the loader's default) {{ project }}-{{ domain }} puts a project's tasks in union-production"
while IFS='|' read -r base ns extra yaml want; do
  [ -z "$base" ] && continue
  printf '%b' "$yaml" > "$tmp/row.yaml"
  # shellcheck disable=SC2086
  must_fail "$want" --set radar.enabled=true -f "$tmp/$base.yaml" --namespace "$ns" $extra -f "$tmp/row.yaml"
done <<ROWS
fl|union||config:\n  proxy:\n    smConfig:\n      k8sConfig:\n        namespace: null\n|in flyte for some project or domain name: a secret store namespace ($proxystore)
fl|union||config:\n  proxy:\n    smConfig:\n      k8sConfig: null\n|$proxystore
fl|union||config:\n  configOverrides:\n    proxy:\n      smConfig:\n        k8sConfig: null\n|$proxystore
fl|union||config:\n  configOverrides:\n    proxy:\n      smConfig: null\n|$proxystore
fl|union||config:\n  core:\n    webhook:\n      embeddedSecretManagerConfig:\n        k8sConfig:\n          namespace: null\n|ConfigMap leaseworker: $whstore
fl|union||config:\n  core:\n    webhook:\n      embeddedSecretManagerConfig:\n        k8sConfig: null\n|ConfigMap leaseworker: $whstore
fl|union||config:\n  core:\n    webhook:\n      embeddedSecretManagerConfig: null\n|ConfigMap leaseworker: $whstore
fl|union|$lwoff $prop|config:\n  core:\n    webhook:\n      embeddedSecretManagerConfig:\n        k8sConfig: null\n|ConfigMap flyte-propeller-config: $whstore
fl|union|$podwh|config:\n  core:\n    webhook:\n      embeddedSecretManagerConfig:\n        k8sConfig: null\n|ConfigMap union-pod-webhook-config: $whstore
safe|union-production||config:\n  configOverrides:\n    operator:\n      org: null\n|ConfigMap union-operator: operator.org.namespacetemplate $sectiontpl
safe|union-production||config:\n  configOverrides:\n    operator:\n      org:\n        namespaceTemplate: null\n|config-overrides.yaml: operator.org.namespaceTemplate {{ project }}-{{ domain }} puts
safe|union-production|$crs|clusterresourcesync:\n  config:\n    namespace_mapping: null\n|union-clusterresourcesync-config: namespace_mapping.template $sectiontpl
ROWS
# Review fix9 SHOULD 1: the operator proxy reads namespace_mapping from the union-operator files
# and, when clusterresourcesync is on (then mounted), its ConfigMap. Without it the proxy's default
# counts; with it a safe template there renders.
must_fail "ConfigMap union-operator: namespace_mapping.template $sectiontpl" \
  -f "$tmp/secure.yaml" -f "$tmp/safe.yaml" --namespace union-production --set clusterresourcesync.enabled=false
must_render -f "$tmp/secure.yaml" -f "$tmp/safe.yaml" --namespace union-production $crs
# Review fix10 LOW: the message gives the way out.
must_fail "set config.configOverrides.namespace_mapping.template, or turn clusterresourcesync on" \
  -f "$tmp/secure.yaml" -f "$tmp/safe.yaml" --namespace union-production --set clusterresourcesync.enabled=false
must_render -f "$tmp/secure.yaml" -f "$tmp/safe.yaml" --namespace union-production --set clusterresourcesync.enabled=false \
  --set-string 'config.configOverrides.namespace_mapping.template=tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
must_fail "That key is unset, so the loader uses its default: set it in that ConfigMap's config" \
  --set radar.enabled=true --namespace union-production
# Without a template the operator's own default counts (no values path needed).
must_fail "ConfigMap union-operator: operator.org.namespacetemplate $sectiontpl" --set radar.enabled=true --namespace union-production
# The same values with each section set render.
must_render --set radar.enabled=true -f "$tmp/fl.yaml"
must_render --set radar.enabled=true -f "$tmp/safe.yaml" --namespace union-production $prop $crs
# Templates with placeholders: one a project can turn into the release namespace fails, a prefixed
# one renders.
cat > "$tmp/lw-raw.yaml" <<'YAML'
leaseworker:
  raw_config:
    namespace-template: '{{`{{ project }}`}}'
YAML
must_fail "leaseworker.namespace-template {{ project }} puts a project's tasks in union" \
  --set radar.enabled=true -f "$tmp/lw-raw.yaml"
must_render --set radar.enabled=true -f "$tmp/lw-raw.yaml" --set leaseworker.enabled=false
# Copilot fix6: a template key whose value is not a string is the loader's default,
# {{ project }}-{{ domain }}, and is checked as that (project union, domain system).
cat > "$tmp/lw-null.yaml" <<'YAML'
namespace_mapping:
  template: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
leaseworker:
  raw_config:
    namespace-template: null
YAML
must_fail "leaseworker.namespace-template {{ project }}-{{ domain }} puts a project's tasks in union-system" \
  --set radar.enabled=true -f "$tmp/lw-null.yaml" --namespace union-system
must_render --set radar.enabled=true -f "$tmp/lw-null.yaml" --set leaseworker.enabled=false --namespace union-system $crs
cat > "$tmp/lw-prefix.yaml" <<'YAML'
leaseworker:
  config:
    namespace-template: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
config:
  configOverrides:
    operator:
      org:
        namespaceTemplate: 'tasks-{{`{{ project }}`}}-{{`{{ domain }}`}}'
YAML
must_render --set radar.enabled=true -f "$tmp/lw-prefix.yaml"

# useRuntimeCredentials stands in for the writer only in the dogfood org.
must_fail "dogfood org only" -f "$tmp/secure.yaml" --set radar.fixWriter.secretName= --set radar.config.fix.enabled=true \
  --set radar.config.fix.writer.useRuntimeCredentials=true
must_render -f "$tmp/secure.yaml" --set radar.fixWriter.secretName= --set radar.config.fix.enabled=true \
  --set radar.config.fix.writer.useRuntimeCredentials=true --set global.ORG_NAME=dogfood

# 0 daily diagnoses means no cap (-1 to the runtime), as in the operator chart.
must_render -f "$tmp/agent.yaml" --set radar.agent.dailyDiagnoses=0
expect radarconfig "dailyDiagnoses: -1"
must_render -f "$tmp/agent.yaml"
expect radarconfig "dailyDiagnoses: 20"
# Review 64 item 8: the runtime's agent section turns the agent on only with radar.agent, whose
# guards (signing key, view-only app, app serving, model) then apply. Another spelling of enabled is
# refused.
must_fail "radar.config.agent.enabled needs radar.agent.enabled" --set radar.enabled=true --set radar.config.agent.enabled=true
must_fail "the chart reads only this spelling" --set radar.enabled=true --set radar.config.agent.Enabled=true \
  --set radar.config.agent.url=http://example
must_render --set radar.enabled=true --set radar.config.agent.enabled=false
must_render -f "$tmp/agent.yaml" --set radar.config.agent.enabled=true
for spelling in radar.config.Fix.enabled radar.config.FIX.enabled radar.config.fix.Enabled; do
  must_fail "the chart reads only this spelling" -f "$tmp/secure.yaml" --set "$spelling=true"
done

# Writes stay off on GCP and Azure unless the values say the bucket deny is in place.
for cloud in gcp azure; do
  must_fail "not available on $cloud yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set provider=$cloud
  must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set provider=$cloud --set radar.storageDenyConfigured=true
done
# M5: the cloud also comes from the storage settings: custom stow storage of kind azure or google
# (the chart takes Azure as storage.provider=custom; storage.provider=azure fails "invalid provider"), and a metadata prefix on Azure Blob storage or GCS.
azure_custom=(--set storage.provider=custom --set storage.custom.type=stow --set storage.custom.stow.kind=azure \
  --set storage.custom.stow.config.account=acct)
google_custom=(--set storage.provider=custom --set storage.custom.type=stow --set storage.custom.stow.kind=google)
must_fail "not available on azure yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true "${azure_custom[@]}"
must_fail "not available on gcp yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true "${google_custom[@]}"
must_fail "not available on azure yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true \
  --set storage.metadataPrefix=abfs://c@acct.dfs.core.windows.net
must_fail "not available on gcp yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set storage.metadataPrefix=gs://bucket
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true "${azure_custom[@]}" --set radar.storageDenyConfigured=true
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true "${google_custom[@]}" --set radar.storageDenyConfigured=true
must_render -f "$tmp/secure.yaml" "${azure_custom[@]}"
expect radarconfig "cloud: azure"
must_render -f "$tmp/secure.yaml" "${google_custom[@]}"
expect radarconfig "cloud: gcp"
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set storage.provider=custom --set storage.custom.type=stow \
  --set storage.custom.stow.kind=s3
expect_not radarconfig "cloud:"
must_fail "not available on gcp yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set storage.provider=gcs --set storage.gcp.projectId=p
must_render -f "$tmp/secure.yaml" --set provider=gcp
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set provider=aws
# Review 64 item 7: provider and the storage settings must name the same cloud, or fixes would run
# on Azure or GCP storage as if on AWS, with no deny on Radar's bucket; and the stow keys are read
# in any case, as the storage config's loader does.
must_fail "provider is aws but the storage settings name azure" -f "$tmp/secure.yaml" --set provider=aws "${azure_custom[@]}"
must_fail "provider is aws but the storage settings name gcp" -f "$tmp/secure.yaml" --set provider=aws "${google_custom[@]}"
must_fail "provider is aws but the storage settings name gcp" -f "$tmp/secure.yaml" --set provider=aws --set storage.metadataPrefix=gs://bucket
must_render -f "$tmp/secure.yaml" --set provider=azure "${azure_custom[@]}"
expect radarconfig "cloud: azure"
must_render -f "$tmp/secure.yaml" --set provider=gcp "${google_custom[@]}"
expect radarconfig "cloud: gcp"
azure_custom_kind=(--set storage.provider=custom --set storage.custom.type=stow --set storage.custom.stow.Kind=azure \
  --set storage.custom.stow.config.account=acct)
must_fail "not available on azure yet" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true "${azure_custom_kind[@]}"
must_fail "provider is aws but the storage settings name azure" -f "$tmp/secure.yaml" --set provider=aws "${azure_custom_kind[@]}"

# Each requirement on its own.
must_fail "proxyNetworkPolicy" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.proxyNetworkPolicy.enabled=false
must_fail "callerAuth" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.callerAuth.secretName=
must_fail "signing.secretName" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.signing.secretName=
must_fail "storageContainer" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.storageContainer=
must_fail "serviceAccount.create" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.serviceAccount.create=false
must_fail "fixWriter" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.fixWriter.secretName=
must_fail "stay off while" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.signing.acceptUnsignedUntil=2026-11-01T00:00:00Z
must_fail "needs radar.storageContainer" --set radar.enabled=true --set radar.signing.acceptUnsignedUntil=2026-11-01T00:00:00Z
must_fail "needs orgName" --set radar.enabled=true --set global.ORG_NAME=
must_fail "storage.enableMultiContainer" --set radar.enabled=true --set radar.storageContainer=acme-radar --set storage.enableMultiContainer=false
# Copilot fix10: switches a loader reads from its files count as loaded (radar.loadedAllTrue): an
# override that turns one off counts, in any case.
cat > "$tmp/mc-off.yaml" <<'YAML'
config:
  configOverrides:
    Storage:
      enable-multicontainer: false
YAML
must_fail "storage.enableMultiContainer (enable-multicontainer: true in every union-operator file" \
  --set radar.enabled=true --set radar.storageContainer=acme-radar -f "$tmp/mc-off.yaml"
must_render --set radar.enabled=true --set radar.storageContainer=acme-radar
# A serverless mark in any clusterresourcesync file counts (config.admin reaches admin.yaml).
must_fail "serverless (multi-org)" --set radar.enabled=true --set clusterresourcesync.enabled=true \
  --set config.admin.cluster_resources.isServerless=true
must_render --set radar.enabled=true --set clusterresourcesync.enabled=true
# Copilot fix10: chart-wide or component environment variables named like config keys (with a
# dot: flytestdlib binds RADAR.FIX.ENABLED to radar.fix.enabled) would bypass the guards, which read
# the config files; the render fails and names where each is set. Other names render.
while IFS='|' read -r kind name where; do
  [ -z "$kind" ] && continue
  case $kind in
    global) set_env=(--set "additionalPodEnvVars.${name//./\\.}=x") ;;
    proxy) set_env=(--set-json "proxy.podEnv=[{\"name\":\"$name\",\"value\":\"x\"}]") ;;
    leaseworker) set_env=(--set-json "leaseworker.podEnv=[{\"name\":\"$name\",\"value\":\"x\"}]") ;;
  esac
  if [ "$where" = render ]; then
    must_render --set radar.enabled=true "${set_env[@]}"
  else
    must_fail "$where sets the environment variable $name, which the config loader reads as the config key" \
      --set radar.enabled=true "${set_env[@]}"
  fi
done <<ROWS
global|RADAR.FIX.ENABLED|Deployment union-operator, container operator
global|radar.fix.enabled|Deployment union-operator, container operator
global|NAMESPACE_MAPPING.TEMPLATE|Deployment union-operator, container operator
proxy|PROXY.SMCONFIG.K8SCONFIG.NAMESPACE|Deployment union-operator-proxy, container operator-proxy
leaseworker|NAMESPACE_MAPPING.TEMPLATE|Deployment leaseworker, container leaseworker
global|HTTPS_PROXY|render
proxy|SOME_SETTING|render
ROWS
must_render --set radar.enabled=false --set 'additionalPodEnvVars.RADAR\.FIX\.ENABLED=true'
# Review fix11 LOW 1: envFrom in those pods hides its names, so it fails too (additionalPodSpec
# reaches the pod spec whole).
must_fail "takes environment variables from envFrom, whose names Radar's guards cannot check" --set radar.enabled=true \
  --set-json 'additionalPodSpec={"initContainers":[{"name":"x","image":"public.ecr.aws/x:1","envFrom":[{"configMapRef":{"name":"c"}}]}]}'
must_render --set radar.enabled=false \
  --set-json 'additionalPodSpec={"initContainers":[{"name":"x","image":"public.ecr.aws/x:1","envFrom":[{"configMapRef":{"name":"c"}}]}]}'
# Review fix11 LOW 2: Radar's proxy sections come only from radar.* values; set elsewhere, in any
# key case, the render fails.
while IFS='|' read -r set section; do
  [ -z "$set" ] && continue
  must_fail "the union-operator config sets $section outside radar.\* values" --set radar.enabled=true --set "$set=http://x"
done <<ROWS
config.configOverrides.proxy.radar.agent.url|proxy.radar
config.configOverrides.Proxy.Radar.Agent.URL|proxy.radar
config.configOverrides.dataproxy.radar.agent.url|dataproxy.radar
config.proxy.radar.agent.url|proxy.radar
ROWS
must_render --set radar.enabled=false --set config.configOverrides.proxy.radar.agent.url=http://x
must_render -f "$tmp/agent.yaml"
# Copilot fix6: Radar's bucket is never a bucket task pods write, in any spelling: the metadata
# bucket (global.METADATA_BUCKET through tpl, or storage.custom.container), the fast-registration
# bucket, or the metadata prefix's bucket. A bucket of its own renders.
bucket="is a bucket task pods write"
while IFS='|' read -r container extra; do
  [ -z "$container" ] && continue
  # shellcheck disable=SC2086
  must_fail "$bucket" --set radar.enabled=true --set radar.signing.acceptUnsignedUntil=2026-11-01T00:00:00Z \
    --set "radar.storageContainer=$container" $extra
done <<ROWS
test-metadata-bucket|
S3://Test-Metadata-Bucket/radar|
test-fast-registration-bucket|
cbucket|--set storage.provider=custom --set storage.custom.type=stow --set storage.custom.container=cbucket
prefixbucket|--set storage.metadataPrefix=s3://prefixbucket/meta
raw-bucket|--set flytepropeller.enabled=true --set config.core.propeller.rawoutput-prefix=s3://raw-bucket/out
raw-bucket|--set config.configOverrides.propeller.rawoutput-prefix=gs://Raw-Bucket/out
c1|--set storage.metadataPrefix=abfss://C1@acct.dfs.core.windows.net/meta
c2|--set storage.metadataPrefix=abfs://c2@acct.dfs.core.windows.net
c3|--set storage.metadataPrefix=wasbs://c3@acct.blob.core.windows.net/meta
c4|--set storage.metadataPrefix=wasb://c4@acct.blob.core.windows.net/meta
c5|--set storage.metadataPrefix=https://acct.blob.core.windows.net/c5/meta
ROWS
# The account of an Azure URL is not a container: a bucket named like it renders.
must_render --set radar.enabled=true --set radar.storageContainer=acct --set storage.metadataPrefix=abfss://c1@acct.dfs.core.windows.net/meta
must_fail "$bucket" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.storageContainer=test-metadata-bucket
must_render --set radar.enabled=true --set radar.signing.acceptUnsignedUntil=2026-11-01T00:00:00Z --set radar.storageContainer=acme-radar

# The rendered guards match what they guard: the NetworkPolicy the guard requires is rendered,
# Radar's secrets are mounted 0440 and readable through fsGroup 65532.
must_contain "name: union-operator-proxy-radar" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true
must_contain "defaultMode: 0440" -f "$tmp/secure.yaml"
must_contain "fsGroup: 65532" -f "$tmp/secure.yaml"
must_contain "callerKeyPath: /etc/union/radar-caller/caller-key" -f "$tmp/secure.yaml"
must_contain "callerKeyPath: /etc/union/radar-caller/caller-key" -f "$tmp/secure.yaml" --set zero_trust.enabled=true
# A missing or misnamed signing or caller key secret leaves the operator proxy starting.
must_render -f "$tmp/secure.yaml"
for secret in radar-signing radar-caller; do
  if ! proxydeploy | grep -A1 -F "secretName: $secret" | grep -F "optional: true" >/dev/null; then
    echo "FAIL: the operator proxy's $secret volume is not optional"; failures=$((failures + 1))
  fi
done
# radar.callerAuth.requireDigest reaches the operator proxy's config, and only when it is on.
must_render -f "$tmp/secure.yaml" --set radar.callerAuth.requireDigest=true
expect proxyconfig "requireDigest: true"
must_render -f "$tmp/secure.yaml"
expect_not proxyconfig "requireDigest"

# Issues are priced for the cluster's cloud: provider, else gcp with GCS storage; a cloud set in
# radar.config wins, and with neither the runtime keeps the usage price table's own (AWS).
must_render --set radar.enabled=true --set provider=gcp
expect radarconfig "cloud: gcp"
must_render --set radar.enabled=true --set storage.provider=gcs --set storage.gcp.projectId=p
expect radarconfig "cloud: gcp"
must_render --set radar.enabled=true --set provider=azure --set radar.config.detectors.cost.cloud=aws
expect radarconfig "cloud: aws"
expect_not radarconfig "cloud: azure"
must_render --set radar.enabled=true
expect_not radarconfig "cloud:"

# The agent: scales to zero, no GPU, and only with its key, its view-only app, a model and app
# serving.
must_contain 'autoscaling.knative.dev/min-scale: "0"' -f "$tmp/agent.yaml"
must_not_contain "nvidia.com/gpu" -f "$tmp/agent.yaml"
must_contain "url: http://radar-agent.union-radar-agent.svc.cluster.local" -f "$tmp/agent.yaml"
must_fail "radar.agent needs radar.signing.secretName" -f "$tmp/agent.yaml" --set radar.signing.secretName=
must_fail "radar.agent needs radar.auth.appId" -f "$tmp/agent.yaml" --set radar.auth.appId=
must_fail "needs app serving" -f "$tmp/agent.yaml" --set apps.enabled=false
# Its NetworkPolicy admits the internal gateway of the serving path in use.
must_contain "- gateway" -f "$tmp/agent.yaml"
must_contain "- 3scale-kourier-gateway" -f "$tmp/agent.yaml" --set zero_trust.enabled=false --set gateway.enabled=false --set knative-operator.enabled=true
# Copilot fix8: the agent's image goes through global.imageMirrors, as the runtime's does.
must_render -f "$tmp/agent.yaml" --set 'global.imageMirrors.public\.ecr\.aws=mirror.example.com/ecr'
expect service 'image: "mirror.example.com/ecr/p0i0a9q8/radar-agent:'
expect runtimedeploy 'image: "mirror.example.com/ecr/unionai/unionoperator:'
must_render -f "$tmp/agent.yaml"
expect service 'image: "public.ecr.aws/p0i0a9q8/radar-agent:'
# helm-charts #643, thread D: the agent runs in a namespace of its own, so the Knative controllers
# that make its pods get no rights beside Radar's keys and the operator proxy.
agentns() { source_of templates/radar/agent-namespace.yaml; }
serviceaccount() { source_of templates/radar/agent-serviceaccount.yaml; }
proxypolicy() { source_of templates/radar/networkpolicy-proxy.yaml; }
# doc_of <kind> <name>: the rendered object of that kind and name (indentation kept).
doc_of() {
  awk -v k="kind: $1" -v n="  name: $2" '/^---/{if (hit && named) printf "%s", doc; doc=""; hit=0; named=0; next}
    {doc = doc $0 "\n"} $0 == k {hit=1} $0 == n {named=1}
    END {if (hit && named) printf "%s", doc}' "$tmp/out"
}
# The agent policy's ingress and egress blocks, and the peers in them, indentation stripped and lines
# joined with "|". Each block is read alone: the egress rule to the proxy names the release namespace,
# as the ingress rule does by default.
ingress() { policy | awk '/^  ingress:/{p=1} /^  egress:/{p=0} p' | sed 's/^ *//' | tr '\n' '|'; }
egress() { policy | awk '/^  egress:/{p=1} p' | sed 's/^ *//' | tr '\n' '|'; }
knative_peer() { printf -- '- namespaceSelector:|matchLabels:|kubernetes.io/metadata.name: %s|podSelector:|matchExpressions:|' "$1"; }
proxy_peer() { printf -- '- namespaceSelector:|matchLabels:|kubernetes.io/metadata.name: %s|podSelector:|matchLabels:|app.kubernetes.io/name: operator-proxy|' "$1"; }
# The namespace, and the agent's Service, service account and NetworkPolicy in it; the URL the
# proxy calls names it.
must_render -f "$tmp/agent.yaml"
if ! doc_of Namespace union-radar-agent | grep -qF "app: radar-agent"; then
  echo "FAIL: no Namespace union-radar-agent with the agent on"; failures=$((failures + 1)); fi
for where in service serviceaccount policy; do expect "$where" "namespace: union-radar-agent"; done
expect proxyconfig "url: http://radar-agent.union-radar-agent.svc.cluster.local"
# Without the agent, no namespace and no RBAC of the agent.
must_render --set radar.enabled=true
if grep -qF "union-radar-agent" "$tmp/out"; then echo "FAIL: the agent's namespace renders with the agent off"; failures=$((failures + 1)); fi
# The namespace name follows the release namespace, and one longer than 63 characters fails.
must_contain "name: tenant-a-radar-agent" -f "$tmp/agent.yaml" --namespace tenant-a
must_fail "longer than 63 characters" -f "$tmp/agent.yaml" --namespace "$(printf 'a%.0s' {1..52})"
must_render -f "$tmp/agent.yaml" --namespace "$(printf 'a%.0s' {1..51})"
# With the release namespace tenant-a, every name and peer follows it.
must_render -f "$tmp/agent.yaml" --namespace tenant-a --set commonServiceAccount.enabled=false --set radar.agent.networkPolicy.egress.enabled=true --set 'radar.agent.networkPolicy.egress.controlPlaneCIDRs={203.0.113.0/24}'
expect proxyconfig "url: http://radar-agent.tenant-a-radar-agent.svc.cluster.local"
if ! doc_of RoleBinding tenant-a-work-ns | grep -qF "namespace: tenant-a-radar-agent"; then
  echo "FAIL: no RoleBinding tenant-a-work-ns in tenant-a-radar-agent"; failures=$((failures + 1)); fi
expect policy "namespace: tenant-a-radar-agent"
expect ingress "$(knative_peer tenant-a)"
expect egress "$(proxy_peer tenant-a)"
if ! proxypolicy | sed 's/^ *//' | tr '\n' '|' | grep -qF -- '- namespaceSelector:|matchLabels:|kubernetes.io/metadata.name: tenant-a-radar-agent|podSelector:|matchLabels:|app: radar-agent|'; then
  echo "FAIL: the proxy policy in tenant-a admits the agent without tenant-a-radar-agent"; failures=$((failures + 1)); fi
# Radar off with radar.agent.enabled: nothing of the agent renders.
must_render -f "$tmp/agent.yaml" --set radar.enabled=false
if grep -qF "radar-agent" "$tmp/out"; then echo "FAIL: the agent renders with Radar off"; failures=$((failures + 1)); fi
# RBAC: on the vendored Knative path the Knative accounts (and only those) get the work-ns role in
# the agent's namespace; the operator proxy gets pods get and list there. Nothing new in the release
# namespace: every RBAC object of the agent is in its own namespace.
must_render -f "$tmp/agent.yaml" --set commonServiceAccount.enabled=false
for want in "namespace: union-radar-agent" "name: union-work-ns" "kind: ClusterRole" "name: knative-controller" "name: knative-autoscaler" "name: net-kourier"; do
  if ! doc_of RoleBinding union-work-ns | grep -qF -- "$want"; then echo "FAIL: the agent's work-ns RoleBinding lacks \"$want\""; failures=$((failures + 1)); fi
done
for other in operator-system proxy-system flytepropeller-system; do
  if doc_of RoleBinding union-work-ns | grep -qF -- "name: $other"; then
    echo "FAIL: the agent's work-ns RoleBinding names $other"; failures=$((failures + 1)); fi
done
expect agentns "kind: Role"
expect agentns "resources: [pods]"
expect agentns "verbs: [get, list]"
expect agentns "name: proxy-system"
if agentns | grep -E '^  namespace: ' | grep -vqF "namespace: union-radar-agent"; then
  echo "FAIL: an RBAC object of the agent is outside its namespace"; failures=$((failures + 1)); fi
# On the knative-operator path Knative has its own rights: no work-ns binding, the proxy's Role stays.
must_render -f "$tmp/agent.yaml" --set zero_trust.enabled=false --set gateway.enabled=false --set knative-operator.enabled=true
expect_not agentns "union-work-ns"
expect agentns "name: radar-agent-pods"
# Review 643-ns item 3. Every subject of the agent's RoleBindings is an account in the release
# namespace; the Knative accounts without work-ns rules (knative-webhook, knative-activator) get
# none; the proxy's RoleBinding binds the pods Role; no cluster-scoped RBAC.
subjects_of() { doc_of RoleBinding "$1" | awk '/^subjects:/{p=1; next} p && NF'; }
must_render -f "$tmp/agent.yaml" --set commonServiceAccount.enabled=false
for rb in union-work-ns radar-agent-pods; do
  if subjects_of "$rb" | grep -E '^    namespace: ' | grep -vqx '    namespace: union' || ! subjects_of "$rb" | grep -qx '    namespace: union'; then
    echo "FAIL: a subject of RoleBinding $rb is not in the release namespace"; failures=$((failures + 1)); fi
done
for other in knative-webhook knative-activator; do
  if subjects_of union-work-ns | grep -qF -- "name: $other"; then
    echo "FAIL: the agent's work-ns RoleBinding names $other"; failures=$((failures + 1)); fi
done
pods_binding="$(doc_of RoleBinding radar-agent-pods | sed 's/^ *//' | tr '\n' '|')"
for want in 'roleRef:|apiGroup: rbac.authorization.k8s.io|kind: Role|name: radar-agent-pods|' 'subjects:|- kind: ServiceAccount|name: proxy-system|namespace: union|'; do
  if [[ "$pods_binding" != *"$want"* ]]; then echo "FAIL: RoleBinding radar-agent-pods lacks \"$want\""; failures=$((failures + 1)); fi
done
if agentns | grep -qE '^kind: Cluster'; then echo "FAIL: the agent renders a cluster-scoped RBAC object"; failures=$((failures + 1)); fi
# Shared account mode (commonServiceAccount.enabled, the default): Knative's accounts are all
# union-system, so each RoleBinding has that one subject.
must_render -f "$tmp/agent.yaml"
for rb in union-work-ns radar-agent-pods; do
  if [[ "$(subjects_of "$rb" | sed 's/^ *//' | tr '\n' '|')" != "- kind: ServiceAccount|name: union-system|namespace: union|" ]]; then
    echo "FAIL: RoleBinding $rb in shared account mode is not union-system alone"; failures=$((failures + 1)); fi
done
# Review 643-ns item 1. Helm keeps the namespace (and the secrets people put in it) by default;
# labels and annotations come from the values; with create false the installer makes it, and the
# chart still puts the agent's objects in it.
if ! doc_of Namespace union-radar-agent | grep -qF "helm.sh/resource-policy: keep"; then
  echo "FAIL: the agent's namespace lacks helm.sh/resource-policy: keep"; failures=$((failures + 1)); fi
cat > "$tmp/agent-ns-meta.yaml" <<'YAML'
radar:
  agent:
    namespace:
      labels: {team: radar, app: not-the-agent}
      annotations: {argocd.argoproj.io/sync-options: "Prune=false,Delete=false"}
YAML
must_render -f "$tmp/agent.yaml" -f "$tmp/agent-ns-meta.yaml"
for want in "team: radar" "app: radar-agent" "argocd.argoproj.io/sync-options: Prune=false,Delete=false" "helm.sh/resource-policy: keep"; do
  if ! doc_of Namespace union-radar-agent | grep -qF -- "$want"; then echo "FAIL: the agent's namespace lacks \"$want\""; failures=$((failures + 1)); fi
done
# A user label with the chart's key is merged (the chart's value wins), never a duplicate key.
if [[ "$(doc_of Namespace union-radar-agent | grep -cE '^ +app: ')" != 1 ]] || doc_of Namespace union-radar-agent | grep -qF "app: not-the-agent"; then
  echo "FAIL: the agent's namespace labels repeat or lose the chart's app label"; failures=$((failures + 1)); fi
must_render -f "$tmp/agent.yaml" --set radar.agent.namespace.create=false
expect_not agentns "kind: Namespace"
expect agentns "name: radar-agent-pods"
for where in service serviceaccount policy; do expect "$where" "namespace: union-radar-agent"; done
for rb in union-work-ns radar-agent-pods; do
  if ! doc_of RoleBinding "$rb" | grep -qF "namespace: union-radar-agent"; then
    echo "FAIL: with create false, RoleBinding $rb is not in the agent's namespace"; failures=$((failures + 1)); fi
done
# NetworkPolicies across the two namespaces: the agent reaches the proxy in the release namespace,
# and the proxy admits the agent only from the agent's namespace.
must_render -f "$tmp/agent.yaml" --set radar.agent.networkPolicy.egress.enabled=true --set 'radar.agent.networkPolicy.egress.controlPlaneCIDRs={203.0.113.0/24}'
if ! policy | sed 's/^ *//' | tr '\n' '|' | grep -F -- '- namespaceSelector:|matchLabels:|kubernetes.io/metadata.name: union|podSelector:|matchLabels:|app.kubernetes.io/name: operator-proxy|' >/dev/null; then
  echo "FAIL: the agent's egress to the proxy lacks the release namespace"; failures=$((failures + 1)); fi
if ! proxypolicy | sed 's/^ *//' | tr '\n' '|' | grep -F -- '- namespaceSelector:|matchLabels:|kubernetes.io/metadata.name: union-radar-agent|podSelector:|matchLabels:|app: radar-agent|' >/dev/null; then
  echo "FAIL: the proxy policy admits the agent without its namespace"; failures=$((failures + 1)); fi
# The agent's ingress comes from Knative's pods in the Knative namespace (the release namespace by
# default).
expect ingress "$(knative_peer union)"
must_render -f "$tmp/agent.yaml" --set radar.agent.networkPolicy.egress.enabled=true --set 'radar.agent.networkPolicy.egress.controlPlaneCIDRs={203.0.113.0/24}' --set radar.agent.networkPolicy.knativeNamespace=knative-serving
expect ingress "$(knative_peer knative-serving)"
expect_not ingress "kubernetes.io/metadata.name: union|"
expect egress "$(proxy_peer union)"
# The vendored-Knative warning is gone: the agent becomes ready there now.
notes_of() { KUBECONFIG=/dev/null helm install t "$chart" --namespace union -f "$tmp/base.yaml" --dry-run=client "$@" 2>"$tmp/err" | sed -n '/^NOTES:$/,$p'; }
must_render -f "$tmp/agent.yaml"
expect_not service "union.ai/warning"
if notes_of -f "$tmp/agent.yaml" | grep -qF "radar-agent"; then echo "FAIL: NOTES warns about the agent"; failures=$((failures + 1)); fi
# The guard: no template may put tasks in the agent's namespace. The default template can make it
# (project union, domain radar-agent), and so can a template with the release namespace's prefix.
agentns_msg="puts a project's tasks in union-radar-agent"
must_fail "$agentns_msg" -f "$tmp/agent.yaml" --set namespace_mapping.template=null --set config.configOverrides.namespace_mapping.template=null
must_fail "$agentns_msg" -f "$tmp/agent.yaml" --set-string 'namespace_mapping.template=union-{{`{{ project }}`}}-agent'
must_fail "puts every task in union-radar-agent" -f "$tmp/agent.yaml" --set namespace_mapping.template=union-radar-agent
# With the agent off, the same template renders: only the agent's namespace is new in the list.
must_render --set radar.enabled=true --set-string 'namespace_mapping.template=union-{{`{{ project }}`}}-agent'
# Single-namespace mode stays refused with the agent.
must_fail "$single" -f "$tmp/agent.yaml" --set singleNamespace=true

# The agent's model (templates/radar/_agent.tpl). Without a secret store the values decide the
# model; the dataplane's proxy has one by default (proxy.secretManager.enabled).
nostore=(--set proxy.secretManager.enabled=false)
# Each provider renders with what it needs, and tells the agent which it is.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml"
expect service 'value: "anthropic"'
expect service 'RADAR_AGENT_MODEL_API_KEY_FILE'
expect service 'RADAR_AGENT_MODEL_EFFORT'
expect_not service 'RADAR_AGENT_MODEL_BASE_URL'
expect_not policy 'Egress'
expect service 'value: "claude-opus-5-5"'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/openai.yaml"
expect service 'value: "openai"'
expect service 'value: "https://llm-gateway.example.com/v1"'
expect_not service 'RADAR_AGENT_MODEL_EFFORT'

# Each provider without what it needs.
must_fail "provider anthropic needs radar.agent.model.apiKeySecret.name: a secret in the agent's namespace (union-radar-agent)" -f "$tmp/agent-base.yaml" "${nostore[@]}" --set radar.agent.model.provider=anthropic
must_fail "provider openai needs radar.agent.model.baseURL" -f "$tmp/agent-base.yaml" "${nostore[@]}" --set radar.agent.model.provider=openai
must_fail "provider openai needs radar.agent.model.baseURL" -f "$tmp/agent.yaml" "${nostore[@]}" --set radar.agent.model.baseURL=
must_fail 'provider must be anthropic or openai, not "bedrock"' -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set radar.agent.model.provider=bedrock
must_fail "effort must be low, medium, high, xhigh, max or empty" -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set radar.agent.model.effort=extreme

# Replicas: minScale 0 (the default) scales to zero, 1 keeps one warm; maxScale 1 by default. Never
# below 0, above maxScale, or a maxScale below 1.
agent=(-f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml")
must_render "${agent[@]}"
expect service 'autoscaling.knative.dev/min-scale: "0"'
expect service 'autoscaling.knative.dev/max-scale: "1"'
must_render "${agent[@]}" --set radar.agent.maxScale=3
expect service 'autoscaling.knative.dev/max-scale: "3"'
must_render "${agent[@]}" --set radar.agent.minScale=1
expect service 'autoscaling.knative.dev/min-scale: "1"'
must_render "${agent[@]}" --set radar.agent.minScale=3 --set radar.agent.maxScale=3
expect service 'autoscaling.knative.dev/min-scale: "3"'
must_fail "maxScale must be 1 or more" "${agent[@]}" --set radar.agent.maxScale=0
must_fail "minScale must be a whole number, 0 or more, not -1" "${agent[@]}" --set radar.agent.minScale=-1
must_fail "minScale must be a whole number, 0 or more, not 0.5" "${agent[@]}" --set radar.agent.minScale=0.5
must_fail "minScale must be at most radar.agent.maxScale (1), not 2" "${agent[@]}" --set radar.agent.minScale=2
must_fail "minScale must be at most radar.agent.maxScale (2), not 3" "${agent[@]}" --set radar.agent.maxScale=2 --set radar.agent.minScale=3

# Egress: anthropic reaches only the Anthropic API's addresses besides DNS, the proxy and the
# control plane.
must_render "${agent[@]}" -f "$tmp/egress.yaml"
expect policy '- Egress'
expect policy 'cidr: 160.79.104.0/23'
expect policy 'cidr: 2607:6bc0::/48'
expect policy 'cidr: 203.0.113.0/24'
expect policy 'port: 53'
expect policy 'app.kubernetes.io/name: operator-proxy'
expect_not policy '0.0.0.0/0'
# openai reaches the endpoint the values name, and not the Anthropic API.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/openai.yaml" -f "$tmp/egress.yaml" -f "$tmp/gateway-egress.yaml" "${nostore[@]}"
expect policy 'cidr: 198.51.100.7/32'
expect_not policy '160.79.104.0/23'
# A proxy in front of the Anthropic API is reached through the model rules too.
must_render "${agent[@]}" -f "$tmp/egress.yaml" -f "$tmp/gateway-egress.yaml" --set radar.agent.model.baseURL=https://proxy.example.com
expect policy 'cidr: 198.51.100.7/32'
expect_not policy '160.79.104.0/23'

must_fail "egress needs controlPlaneCIDRs" "${agent[@]}" --set radar.agent.networkPolicy.egress.enabled=true
must_fail "egress needs model rules" -f "$tmp/agent-base.yaml" -f "$tmp/openai.yaml" -f "$tmp/egress.yaml" "${nostore[@]}"
must_fail "egress needs model rules" "${agent[@]}" -f "$tmp/egress.yaml" --set radar.agent.model.baseURL=https://proxy.example.com
must_fail "egress needs anthropicCIDRs" "${agent[@]}" -f "$tmp/egress.yaml" --set "radar.agent.networkPolicy.egress.anthropicCIDRs=null"
must_fail "egress.enabled needs radar.agent.networkPolicy.enabled" "${agent[@]}" -f "$tmp/egress.yaml" --set radar.agent.networkPolicy.enabled=false

# With a secret store, people set the model and key in the console (saved by the operator proxy as
# radar__<org>__agent-model), so neither provider needs a key or base URL here.
must_render -f "$tmp/agent-base.yaml" --set radar.agent.model.provider=anthropic
expect proxyconfig 'modelFromSecret: true'
expect_not service 'RADAR_AGENT_MODEL_API_KEY_FILE'
must_render -f "$tmp/agent-base.yaml" --set radar.agent.model.provider=openai
expect proxyconfig 'modelFromSecret: true'
# A key or gateway headers in the values decide, and the console's settings are not used.
must_render "${agent[@]}"
expect proxyconfig 'modelFromSecret: false'
expect service 'RADAR_AGENT_MODEL_API_KEY_FILE'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/openai.yaml" --set radar.agent.model.headersSecret.name=gateway-headers
expect proxyconfig 'modelFromSecret: false'
# Copilot fix10: the proxy's secret store counts as the proxy loads it, overrides included: off
# in any file (or null, or a broken parent) and the agent needs a model from the values.
while IFS='|' read -r yaml; do
  [ -z "$yaml" ] && continue
  printf '%b' "$yaml" > "$tmp/store.yaml"
  must_fail "provider anthropic needs radar.agent.model.apiKeySecret.name" -f "$tmp/agent-base.yaml" \
    --set radar.agent.model.provider=anthropic -f "$tmp/store.yaml"
done <<ROWS
config:\n  configOverrides:\n    proxy:\n      smConfig:\n        enabled: false\n
config:\n  configOverrides:\n    Proxy:\n      SmConfig:\n        Enabled: "False"\n
config:\n  configOverrides:\n    proxy:\n      smConfig:\n        enabled: null\n
config:\n  configOverrides:\n    proxy:\n      smConfig: null\n
ROWS
must_render -f "$tmp/agent-base.yaml" --set radar.agent.model.provider=anthropic
# Without a secret store the console cannot save the settings.
must_render "${agent[@]}" "${nostore[@]}"
expect proxyconfig 'modelFromSecret: false'
# Egress with the console's settings allows the Anthropic API and the model rules, either of which
# people may pick, and needs at least one.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/egress.yaml"
expect policy 'cidr: 160.79.104.0/23'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/egress.yaml" -f "$tmp/gateway-egress.yaml"
expect policy 'cidr: 160.79.104.0/23'
expect policy 'cidr: 198.51.100.7/32'
must_fail "egress needs anthropicCIDRs or model rules" -f "$tmp/agent-base.yaml" -f "$tmp/egress.yaml" --set "radar.agent.networkPolicy.egress.anthropicCIDRs=null"

# "Keep Radar warm": the proxy prices one replica from the agent's requests, and minScale 1 or more
# wins over the console's setting.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml"
expect proxyconfig 'minScale: 0'
expect proxyconfig 'cpu: 100m'
expect proxyconfig 'memory: 512Mi'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set radar.agent.minScale=1
expect proxyconfig 'minScale: 1'

# With egress on and no model rules the agent reaches only the Anthropic API, so the proxy refuses
# any other endpoint people save in the console.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/egress.yaml"
expect proxyconfig 'anthropicOnly: true'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/egress.yaml" -f "$tmp/gateway-egress.yaml"
expect proxyconfig 'anthropicOnly: false'
must_render -f "$tmp/agent-base.yaml"
expect proxyconfig 'anthropicOnly: false'

# S-B2: the agent counts a run as Radar's by the same development domain the runtime uses
# (radar.config.fix.developmentDomain, "development" when unset or empty, as FixConfig.DevDomain),
# and refuses another spelling of that key, which the runtime would read and the agent would not.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml"
expect service '- name: RADAR_AGENT_DEV_DOMAIN'
expect service 'value: "development"'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set radar.config.fix.developmentDomain=
expect service 'value: "development"'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set radar.config.fix.developmentDomain=sandbox
expect service '- name: RADAR_AGENT_DEV_DOMAIN'
expect service 'value: "sandbox"'
expect_not service 'value: "development"'
# The runtime's config.yaml goes through tpl, so the agent's value does too.
cat > "$tmp/devdomain-tpl.yaml" <<'YAML'
orgName: acme
radar:
  config:
    fix:
      developmentDomain: '{{ .Values.orgName }}-dev'
YAML
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" -f "$tmp/devdomain-tpl.yaml"
expect service 'value: "acme-dev"'
must_fail "write radar.config.fix.developmentdomain as radar.config.fix.developmentDomain" \
  -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set radar.config.fix.developmentdomain=sandbox

# Copilot, PR 643: the zero-trust dataproxy authorizes fixes with the values the runtime reads:
# the development domain (default "development") and the orgs after tpl, also without the agent.
dataproxyradar() { proxyconfig | awk '/^    dataproxy:/{p=1} p'; }
must_render -f "$tmp/secure.yaml" --set zero_trust.enabled=true --set radar.config.fix.enabled=true
expect dataproxyradar 'developmentDomain: "development"'
must_render -f "$tmp/secure.yaml" --set zero_trust.enabled=true --set radar.config.fix.enabled=true \
  --set radar.config.fix.developmentDomain=sandbox
expect dataproxyradar 'developmentDomain: "sandbox"'
must_fail "write radar.config.fix.developmentdomain as radar.config.fix.developmentDomain" \
  -f "$tmp/secure.yaml" --set zero_trust.enabled=true --set radar.config.fix.enabled=true \
  --set radar.config.fix.developmentdomain=sandbox
cat > "$tmp/orgs-tpl.yaml" <<'YAML'
orgName: acme
radar:
  config:
    fix:
      enabled: true
      orgs: ['{{ .Values.orgName }}', other]
      developmentDomain: '{{ .Values.orgName }}-dev'
YAML
must_render -f "$tmp/secure.yaml" --set zero_trust.enabled=true -f "$tmp/orgs-tpl.yaml"
expect dataproxyradar 'orgs: ["acme","other"]'
expect dataproxyradar 'developmentDomain: "acme-dev"'
expect_not dataproxyradar '.Values.orgName'
expect radarconfig "- 'acme'"

# Review fix1: an explicit null development domain is the runtime's default, "development", for the
# dataproxy and the agent too (not "<nil>").
cat > "$tmp/devdomain-null.yaml" <<'YAML'
radar:
  config:
    fix:
      enabled: true
      developmentDomain: null
YAML
must_render -f "$tmp/secure.yaml" --set zero_trust.enabled=true -f "$tmp/devdomain-null.yaml"
expect dataproxyradar 'developmentDomain: "development"'
expect_not dataproxyradar '<nil>'
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" -f "$tmp/devdomain-null.yaml" \
  -f "$tmp/secure.yaml"
expect service 'value: "development"'
expect_not service '<nil>'

# Review fix1: radar.config switches are read once, after tpl, as the runtime reads them: a value
# that renders "false" is off for the dataproxy and the guards too, and a value that is neither
# true nor false fails.
cat > "$tmp/fix-tpl.yaml" <<'YAML'
radar:
  config:
    fix:
      enabled: '{{ .Values.radar.storageDenyConfigured }}'
YAML
must_render -f "$tmp/secure.yaml" --set zero_trust.enabled=true -f "$tmp/fix-tpl.yaml"
expect_not dataproxyradar 'orgs:'
must_render -f "$tmp/secure.yaml" --set zero_trust.enabled=true -f "$tmp/fix-tpl.yaml" --set radar.storageDenyConfigured=true
expect dataproxyradar 'orgs:'
must_fail 'radar.config.fix.enabled is "maybe"; write true or false' -f "$tmp/secure.yaml" --set radar.config.fix.enabled=maybe
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set-string radar.config.fix.writer.useRuntimeCredentials=false
must_fail "dogfood org only" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.fixWriter.secretName= \
  --set-string radar.config.fix.writer.useRuntimeCredentials=true
must_render --set radar.enabled=true --set-string radar.config.agent.enabled=false

# Every key the chart reads in radar.config, in another case, fails: the runtime would read it and
# the chart would not.
for spelling in radar.config.fix.Orgs radar.config.fix.Writer.useRuntimeCredentials \
  radar.config.fix.writer.UseRuntimeCredentials radar.config.Retention.conversations \
  radar.config.retention.Conversations radar.config.Detectors.cost.cloud \
  radar.config.detectors.Cost.cloud radar.config.detectors.cost.Cloud config.union.connection.Host; do
  must_fail "the chart reads only this spelling" -f "$tmp/secure.yaml" --set "$spelling=union"
done
# The agent keys the chart writes (templates/radar/configmap.yaml): another case would reach the
# runtime beside the chart's.
for spelling in radar.config.agent.Timeout radar.config.agent.URL radar.config.agent.DailyDiagnoses \
  radar.config.agent.ENABLED; do
  must_fail "the chart reads only this spelling" -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" --set "$spelling=10s"
done

# Copilot, PR 643: the runtime's debug port has a Service in the union-services group, so the
# chart's Prometheus (union-services job, union-service-monitor) scrapes its metrics.
radarservice() { source_of templates/radar/service.yaml; }
must_render --set radar.enabled=true
expect radarservice 'platform.union.ai/prometheus-group: "union-services"'
expect radarservice 'targetPort: debug'
expect radarservice 'name: debug'
expect radarservice 'app: radar'

# Copilot, PR 643: the agent dials the control plane the runtime connects to
# (config.union.connection.host, after tpl), the derived endpoint by default.
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" \
  --set 'config.union.connection.host=dns:///private-cp.{{ .Release.Namespace }}.example:443'
expect service 'value: "dns:///private-cp.union.example:443"'
expect radarconfig 'host: dns:///private-cp.union.example:443'

# Copilot, PR 643: Radar's pods inherit the chart-wide pod labels (Azure workload identity's
# azure.workload.identity/use), annotations and environment, and additionalPodSpec except the
# settings Radar owns; Radar's own labels and variables win.
runtimedeploy() { source_of templates/radar/deployment.yaml; }
cat > "$tmp/global-pod.yaml" <<'YAML'
additionalPodLabels:
  azure.workload.identity/use: "true"
  app: other
additionalPodAnnotations:
  example.com/note: global
  autoscaling.knative.dev/min-scale: "2"
  configChecksum: global
additionalPodEnvVars:
  HTTPS_PROXY: http://proxy.example:3128
  RADAR_AGENT_PORT: "9"
  GOMEMLIMIT: "1"
additionalPodSpec:
  priorityClassName: union-critical
  automountServiceAccountToken: true
  serviceAccountName: other
  nodeName: n1
YAML
must_render -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" -f "$tmp/global-pod.yaml"
for where in runtimedeploy service; do
  expect "$where" 'azure.workload.identity/use: "true"'
  expect "$where" 'example.com/note: global'
  expect "$where" '- name: HTTPS_PROXY'
  expect_not "$where" 'app: other'
done
expect runtimedeploy 'app: radar'
expect service 'app: radar-agent'
expect runtimedeploy 'priorityClassName: union-critical'
expect runtimedeploy 'automountServiceAccountToken: false'
expect_not runtimedeploy 'automountServiceAccountToken: true'
expect_not runtimedeploy 'serviceAccountName: other'
# Review fix2: additionalPodSpec reaches Radar's pod only through an allow list, so hostNetwork
# (which bypasses the runtime NetworkPolicy), hostPID and nodeName do not.
expect_not runtimedeploy 'nodeName'
# Review fix2: a chart-wide annotation or variable of the same name as Radar's is not written twice;
# Radar's value stays.
count() { "$1" | grep -c -F -- "$2" || true; }
for check in "service|autoscaling.knative.dev/min-scale:" "runtimedeploy|configChecksum:" \
  "service|- name: RADAR_AGENT_PORT" "runtimedeploy|- name: GOMEMLIMIT"; do
  n=$(count "${check%%|*}" "${check#*|}")
  if [ "$n" != 1 ]; then echo "FAIL: ${check%%|*} has \"${check#*|}\" $n times, want 1"; failures=$((failures + 1)); fi
done
expect service 'autoscaling.knative.dev/min-scale: "0"'
expect_not runtimedeploy 'configChecksum: global'
expect_not service 'value: "9"'
# Copilot fix6: additionalPodSpec reaches the operator proxy and the dataproxy whole, so a host
# namespace there would put Radar's keys outside the proxy NetworkPolicy. Radar refuses each one.
for field in hostNetwork hostPID hostIPC; do
  must_fail "additionalPodSpec.$field puts the operator proxy" -f "$tmp/agent-base.yaml" -f "$tmp/anthropic.yaml" \
    --set "additionalPodSpec.$field=true"
  must_fail "additionalPodSpec.$field puts the operator proxy" --set radar.enabled=true --set-string "additionalPodSpec.$field=True"
  must_render --set radar.enabled=true --set "additionalPodSpec.$field=false"
done
must_render --set radar.enabled=false --set additionalPodSpec.hostNetwork=true

# Copilot on 073bd1ee: the guards read Radar's config as the runtime loads it (radar.runtimeConfig,
# the rendered radar ConfigMap after the tpl), so a key or value that a template writes means to the
# guards what it means to the runtime. Each row: a radar.config, then the text the render must fail
# with ("" when it must render).
tpl_rows=(
  "fix: {enabled: '{{ \"true\" }}'}|radar.auth.appId"
  "'{{ \"fix\" }}': {enabled: true}|radar.auth.appId"
  "'{{ \"fix\" }}': {'{{ \"enabled\" }}': '{{ \"t\" }}'}|radar.auth.appId"
  "'{{ \"Fix\" }}': {enabled: true}|write radar.config.Fix as radar.config.fix"
  "fix: {'{{ \"ENABLED\" }}': true}|write radar.config.fix.ENABLED as radar.config.fix.enabled"
  "'{{ \"jobs\" }}': {image: x/radar-job:1}|remove radar.config.jobs"
  "'{{ \"agent\" }}': {enabled: true}|radar.config.agent.enabled needs radar.agent.enabled"
  "fix: '{{ \"on\" }}'|radar.config.fix is \"on\", not a mapping"
  "fix: {enabled: '{{ \"yes\" }}'}|radar.config.fix.enabled is \"yes\""
  "fix: {enabled: '{{ \"false\" }}'}|"
)
for row in "${tpl_rows[@]}"; do
  printf 'radar:\n  enabled: true\n  config:\n    %s\n' "${row%%|*}" >"$tmp/tplconfig.yaml"
  if [ -n "${row#*|}" ]; then
    must_fail "${row#*|}" -f "$tmp/tplconfig.yaml"
  else
    must_render -f "$tmp/tplconfig.yaml"
  fi
done
printf 'radar:\n  config:\n    fix:\n      enabled: true\n      writer: {'"'"'{{ "useRuntimeCredentials" }}'"'"': true}\n' >"$tmp/tplconfig.yaml"
must_fail "for the dogfood org only" -f "$tmp/secure.yaml" -f "$tmp/tplconfig.yaml"
# (conversations: null drops the default key: the runtime's YAML loader refuses a key given twice.)
printf 'radar:\n  enabled: true\n  config:\n    retention: {conversations: null, '"'"'{{ "conversations" }}'"'"': 720h}\n' >"$tmp/tplconfig.yaml"
must_render -f "$tmp/tplconfig.yaml"
expect proxyconfig 'conversationRetention: 720h'

# Copilot on 073bd1ee: switches are read as booleans, not by truthiness. The serverless markers go
# through radar.isTrue, and each boolean under radar in values.yaml must be a boolean.
must_render -f "$tmp/secure.yaml" --set-string "$crm.clusterResourcesPrivate.app.isServerless=false"
must_render -f "$tmp/secure.yaml" --set-string "$crm.cluster_resources.isServerless=false"
printf 'clusterresourcesync:\n  config:\n    clusterResourcesPrivate: {app: {isServerless: '"'"'{{ "false" }}'"'"'}}\n' >"$tmp/serverless.yaml"
must_render -f "$tmp/secure.yaml" -f "$tmp/serverless.yaml"
printf 'clusterresourcesync:\n  config:\n    cluster_resources: {isServerless: '"'"'{{ "T" }}'"'"'}\n' >"$tmp/serverless.yaml"
must_fail "serverless (multi-org)" -f "$tmp/secure.yaml" -f "$tmp/serverless.yaml"
must_fail "serverless (multi-org)" -f "$tmp/secure.yaml" --set-string "$crm.clusterResourcesPrivate.app.isServerless=true"
must_fail "isServerless is \"maybe\"" -f "$tmp/secure.yaml" --set-string "$crm.clusterResourcesPrivate.app.isServerless=maybe"
must_render -f "$tmp/secure.yaml" --set clusterresourcesync.enabled=true \
  --set-string "$crm.clusterResourcesPrivate.app.isServerless=false"
want=$(uv run -q --no-project --with pyyaml python - "$chart/values.yaml" <<'PY'
import sys, yaml
def walk(node, path):
    for k, v in node.items():
        p = f"{path}.{k}"
        if isinstance(v, bool) and not path.endswith("ecurityContext"):
            print(p)
        elif isinstance(v, dict) and p != "radar.config":
            walk(v, p)
walk(yaml.safe_load(open(sys.argv[1]))["radar"], "radar")
PY
)
have=$(sed -n '/define "radar.switches"/,/end -}}/p' "$chart/templates/radar/_radar.tpl" | grep -v define | grep -o '"radar\.[^"]*"' | tr -d '"' | sort -u || true)
if [ "$(echo "$want" | sort -u)" != "$have" ]; then
  echo "FAIL: radar.switches does not list every boolean under radar in values.yaml:"; diff <(echo "$want" | sort -u) <(echo "$have") || true; failures=$((failures + 1))
fi
for path in $want; do
  must_fail "$path is \"false\"; write true or false, not a string" -f "$tmp/secure.yaml" --set-string "$path=false"
done
must_render -f "$tmp/secure.yaml" --set radar.enablePprof=false
expect_not radarconfig "enablePprof"

# Review fix12 MUST: two keys that differ only in case leave the winner to Go map order in the
# loaders, and radar.config must not set a key the chart writes in the radar section itself. Each
# row: helm args, then the text the render must fail with.
dup_rows=(
  "--set radar.config.StorageContainer=test-metadata-bucket|remove radar.config.StorageContainer"
  "--set radar.config.SigningKeyPath=/dev/null|remove radar.config.SigningKeyPath"
  "--set radar.config.storageContainer=x|remove radar.config.storageContainer"
  "--set radar.config.Organization=other|remove radar.config.Organization"
  "--set radar.config.cluster=other|remove radar.config.cluster"
  "--set radar.config.ENABLEPPROF=true|remove radar.config.ENABLEPPROF"
  "--set radar.config.detectors.x.a=1 --set radar.config.detectors.x.A=2|radar.detectors.x.A and radar.detectors.x.a in the radar ConfigMap's config.yaml"
  "--set config.configOverrides.foo.Bar=1 --set config.configOverrides.foo.bar=2|foo.Bar and foo.bar in ConfigMap union-operator"
)
for row in "${dup_rows[@]}"; do
  # shellcheck disable=SC2086
  must_fail "${row#*|}" -f "$tmp/secure.yaml" ${row%%|*}
done
printf 'radar:\n  config:\n    '"'"'{{ "signingKeyPath" }}'"'"': /dev/null\n' >"$tmp/tplconfig.yaml"
must_fail "remove radar.config.signingKeyPath" -f "$tmp/secure.yaml" -f "$tmp/tplconfig.yaml"
must_fail "differ only in case" -f "$tmp/secure.yaml" --set-json 'radar.config.detectors.x=[{"a":1,"A":2}]'

# Review fix12 SHOULD: additionalPodSpec cannot replace the containers or volumes of the pods whose
# env and config files the guards check.
for field in containers initContainers volumes; do
  must_fail "additionalPodSpec.$field would replace" -f "$tmp/secure.yaml" --set-json "additionalPodSpec.$field=[]"
  must_render --set radar.enabled=false --set-json "additionalPodSpec.$field=[]"
done

# Review fix13: radar.ownKeys lists every key the radar ConfigMap writes in the radar section from
# the values. Rendered with each conditional key on, and radar.config null, the section holds
# exactly those keys (agent and detectors are merged into radar.config's, so they are not listed).
printf 'radar:\n  config: null\n' >"$tmp/noconfig.yaml"
if render -f "$tmp/secure.yaml" -f "$tmp/noconfig.yaml" --set radar.enablePprof=true --set provider=aws \
  --set radar.signing.secretName=radar-signing; then
  written=$(radarconfig | uv run -q --no-project --with pyyaml python -c '
import sys, yaml
cm = yaml.safe_load(sys.stdin)
radar = yaml.safe_load(cm["data"]["config.yaml"])["radar"]
print("\n".join(sorted(k for k in radar if k not in ("agent", "detectors"))))')
  listed=$(sed -n '/define "radar.ownKeys"/,/end -}}/p' "$chart/templates/radar/_radar.tpl" | grep -v define \
    | grep -o '"[A-Za-z]*"' | tr -d '"' | sort || true)
  if [ "$written" != "$listed" ]; then
    echo "FAIL: radar.ownKeys does not match the keys the radar ConfigMap writes:"; diff <(echo "$written") <(echo "$listed") || true
    failures=$((failures + 1))
  fi
else
  echo "FAIL: should render the radar ConfigMap with every own key on"; cat "$tmp/err"; failures=$((failures + 1))
fi

# Copilot on f2924ae7: variables the services read directly (radar.directEnv) cannot be set in the
# loader pods' env or the chart-wide env, in any case; the entries the chart sets itself render.
unsigned=RADAR_SIGNING_ACCEPT_UNSIGNED_UNTIL
env_rows=(
  "--set-json proxy.podEnv=[{\"name\":\"$unsigned\",\"value\":\"2099-01-01T00:00:00Z\"}]|container operator-proxy sets the environment variable $unsigned, which the service reads directly (it is not in a config file the guards check). Remove it: the chart sets it itself, from radar.signing.acceptUnsignedUntil"
  "--set additionalPodEnvVars.$unsigned=2099-01-01T00:00:00Z|sets the environment variable $unsigned"
  "--set additionalPodEnvVars.radar_signing_accept_unsigned_until=2099|sets the environment variable radar_signing_accept_unsigned_until"
  "--set additionalPodEnvVars.POD_NAMESPACE=union|sets the environment variable POD_NAMESPACE, which the service reads directly (it is not in a config file the guards check). Remove it: the chart sets it itself, from the pod's namespace"
  "--set-json proxy.podEnv=[{\"name\":\"POD_NAME\",\"value\":\"x\"}]|sets the environment variable POD_NAME"
  "--set additionalPodEnvVars.CLUSTER_NAME=other|sets the environment variable CLUSTER_NAME"
  "--set additionalPodEnvVars.TUNNEL_TOKEN_FILE=/tmp/t|Remove it: the chart never sets it"
)
for row in "${env_rows[@]}"; do
  # shellcheck disable=SC2086
  must_fail "${row#*|}" -f "$tmp/secure.yaml" ${row%%|*}
done
must_render -f "$tmp/secure.yaml" --set radar.signing.acceptUnsignedUntil=2026-11-01T00:00:00Z
expect proxydeploy "name: $unsigned"
must_render -f "$tmp/secure.yaml" --set additionalPodEnvVars.SOME_SETTING=1
must_render --set radar.enabled=false --set additionalPodEnvVars.TUNNEL_TOKEN_FILE=/tmp/t
# Review fix14: clusters without kube-proxy set the API server's address for every pod.
must_render -f "$tmp/secure.yaml" --set additionalPodEnvVars.KUBERNETES_SERVICE_HOST=10.0.0.1 \
  --set additionalPodEnvVars.KUBERNETES_SERVICE_PORT=6443

# Copilot on f2924ae7: radar.loadedLeaves renders the loaders' ConfigMaps with the real values (only
# Radar's own sections left out), so a template in the values reads radar.enabled as it is.
printf 'storage:\n  enableMultiContainer: '"'"'{{ .Values.radar.enabled }}'"'"'\n' >"$tmp/mc.yaml"
must_render -f "$tmp/secure.yaml" -f "$tmp/mc.yaml"
printf 'config:\n  configOverrides:\n    proxy:\n      smConfig:\n        enabled: '"'"'{{ .Values.radar.enabled }}'"'"'\n' >"$tmp/sm.yaml"
must_render -f "$tmp/agent-base.yaml" --set radar.agent.model.provider=anthropic -f "$tmp/sm.yaml"
expect proxyconfig "modelFromSecret: true"

# Copilot on 0cd102e5: the write guard's cloud comes from the rendered storage config (after the
# tpl the storage helper gives the custom block), keys in any case, and fails closed when the cloud
# cannot be told. Each row: a storage block, then the text the render with fixes on must fail with.
cloud_rows=(
  "custom: {type: stow, stow: {'{{ \"kind\" }}': azure, config: {account: acct}}}|not available on azure yet"
  "custom: {type: stow, stow: {'{{ \"kind\" }}': google, config: {project_id: p}}}|not available on gcp yet"
  "custom: {type: stow, stow: {Kind: '{{ \"Azure\" }}', config: {account: acct}}}|not available on azure yet"
  "custom: {type: stow, '{{ \"Stow\" }}': {kind: google}}|not available on gcp yet"
  "custom: {type: stow, stow: {kind: swift}}|the chart cannot tell the cloud of the storage"
  "custom: {type: stow, stow: {config: {}}}|the chart cannot tell the cloud of the storage"
  "custom: {type: local}|the chart cannot tell the cloud of the storage"
)
for row in "${cloud_rows[@]}"; do
  printf 'storage:\n  provider: custom\n  %s\n' "${row%%|*}" >"$tmp/cloud.yaml"
  must_fail "${row#*|}" -f "$tmp/secure.yaml" -f "$tmp/cloud.yaml" --set radar.config.fix.enabled=true
  must_render -f "$tmp/secure.yaml" -f "$tmp/cloud.yaml" --set radar.config.fix.enabled=true --set radar.storageDenyConfigured=true
done
must_fail "the chart cannot tell the cloud" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set provider=metal
must_fail "the chart cannot tell the cloud" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true \
  --set storage.metadataPrefix=swift://bucket
printf 'storage:\n  provider: custom\n  custom: {type: stow, stow: {'"'"'{{ "kind" }}'"'"': azure, config: {account: acct}}}\n' >"$tmp/cloud.yaml"
must_render -f "$tmp/secure.yaml" -f "$tmp/cloud.yaml"
expect radarconfig "cloud: azure"

# The audit after Copilot on 0cd102e5: the guards read values as the rendered files have them.
printf 'radar:\n  auth:\n    appId: '"'"'{{ "" }}'"'"'\n' >"$tmp/appid.yaml"
must_fail "fixes and jobs need radar.auth.appId" -f "$tmp/secure.yaml" -f "$tmp/appid.yaml" --set radar.config.fix.enabled=true
must_fail "radar.agent needs radar.auth.appId" -f "$tmp/agent.yaml" -f "$tmp/appid.yaml"
printf 'config:\n  union:\n    connection:\n      '"'"'{{ "Host" }}'"'"': dns:///other.example\n' >"$tmp/conn.yaml"
must_fail "write config.union.connection.Host as config.union.connection.host" -f "$tmp/secure.yaml" -f "$tmp/conn.yaml"
printf 'config:\n  union:\n    connection:\n      host: '"'"'{{ "dns:///cp.example" }}'"'"'\n' >"$tmp/conn.yaml"
must_render -f "$tmp/agent.yaml" -f "$tmp/conn.yaml"
expect service 'value: "dns:///cp.example"'
# ingress-nginx's helpers use nameOverride and namespaceOverride without tpl.
printf 'ingress-nginx:\n  nameOverride: '"'"'{{ "" }}'"'"'\n' >"$tmp/nginx.yaml"
must_fail "list the ingress controller in radar.proxyNetworkPolicy.from" --set radar.enabled=true --set ingress.enabled=true \
  --set ingress-nginx.enabled=true -f "$tmp/nginx.yaml"
must_render --set radar.enabled=true --set ingress.enabled=true --set ingress-nginx.enabled=true \
  --set ingress-nginx.namespaceOverride=union

# Review fix15 SHOULD: S3-compatible storage off AWS (an endpoint that is not amazonaws.com, or
# type minio) has no bucket deny the chart knows of, so writes need radar.storageDenyConfigured.
unknown_cloud="the chart cannot tell the cloud of the storage"
s3_rows=(
  "--set provider=aws --set storage.provider=compat --set storage.endpoint=https://minio.example:9000|$unknown_cloud"
  "--set storage.provider=compat --set storage.endpoint=https://acct.r2.cloudflarestorage.com|$unknown_cloud"
  "--set provider=aws --set storage.provider=custom --set storage.custom.type=minio|$unknown_cloud"
  "--set storage.provider=custom --set storage.custom.type=s3 --set storage.custom.connection.endpoint=http://ceph.example|$unknown_cloud"
  "--set storage.provider=compat --set storage.endpoint=https://s3.us-east-1.amazonaws.com|"
  "--set storage.provider=aws|"
  "--set provider=aws --set storage.provider=aws|"
)
for row in "${s3_rows[@]}"; do
  # shellcheck disable=SC2086
  if [ -n "${row#*|}" ]; then
    must_fail "${row#*|}" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true ${row%%|*}
    must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set radar.storageDenyConfigured=true ${row%%|*}
  else
    must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true ${row%%|*}
  fi
done
# Review fix15 LOW: radar.auth.appId, as the pods get it, is not one of the operator's apps.
printf 'radar:\n  auth:\n    appId: '"'"'{{ tpl .Values.secrets.admin.clientId . }}'"'"'\n' >"$tmp/opapp.yaml"
must_fail "but it is the operator's app (secrets.admin.clientId)" -f "$tmp/secure.yaml" -f "$tmp/opapp.yaml" --set radar.config.fix.enabled=true
must_fail "the reads of radar.agent need radar.auth.appId to be Radar's own app" -f "$tmp/agent.yaml" -f "$tmp/opapp.yaml"
must_fail "but it is the operator's app (config.union.auth.clientId)" -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true \
  --set config.union.auth.clientId=other-op --set radar.auth.appId=other-op
must_render -f "$tmp/secure.yaml" -f "$tmp/opapp.yaml"

# Review fix16 SHOULD: an AWS SDK variable that sends S3 elsewhere (aws-sdk-go-v2 config, in any
# case, in any env the Radar runtime or the loader pods get) makes the storage's cloud unknown.
# Each row: helm args, then the variable the message names.
radar_secure=("$SCRIPT_DIR/values/dataplane.radar-secure.yaml")
read -r -a secure_vals <<<"$(head -n 10 "${radar_secure[0]}" | grep "^# helm-values:" | sed 's/^# helm-values://' | tr ',' '\n' | xargs -I{} echo --values "$chart/{}" | tr '\n' ' ')"
endpoint_rows=(
  "--set additionalPodEnvVars.AWS_ENDPOINT_URL_S3=http://minio:9000|AWS_ENDPOINT_URL_S3"
  "--set additionalPodEnvVars.AWS_ENDPOINT_URL=http://minio:9000|AWS_ENDPOINT_URL"
  "--set additionalPodEnvVars.AWS_ENDPOINT_URL_STS=http://sts.example|AWS_ENDPOINT_URL_STS"
  "--set additionalPodEnvVars.aws_endpoint_url_s3=http://minio:9000|aws_endpoint_url_s3"
  "--set additionalPodEnvVars.AWS_CONFIG_FILE=/etc/aws/config|AWS_CONFIG_FILE"
  "--set additionalPodEnvVars.AWS_SHARED_CREDENTIALS_FILE=/etc/aws/credentials|AWS_SHARED_CREDENTIALS_FILE"
  "--set additionalPodEnvVars.AWS_PROFILE=minio|AWS_PROFILE"
  "--set additionalPodEnvVars.AWS_DEFAULT_PROFILE=minio|AWS_DEFAULT_PROFILE"
  "--set-json proxy.podEnv=[{\"name\":\"AWS_ENDPOINT_URL_S3\",\"value\":\"http://minio:9000\"}]|container operator-proxy: AWS_ENDPOINT_URL_S3"
  "--set-json operator.podEnv=[{\"name\":\"AWS_PROFILE\",\"value\":\"x\"}]|container operator: AWS_PROFILE"
)
for row in "${endpoint_rows[@]}"; do
  # shellcheck disable=SC2086
  must_fail "${row#*|} can send S3 to another endpoint" "${secure_vals[@]}" -f "${radar_secure[0]}" \
    --set radar.config.fix.enabled=true ${row%%|*}
  # shellcheck disable=SC2086
  must_render "${secure_vals[@]}" -f "${radar_secure[0]}" --set radar.config.fix.enabled=true \
    --set radar.storageDenyConfigured=true ${row%%|*}
done
must_render "${secure_vals[@]}" -f "${radar_secure[0]}" --set radar.config.fix.enabled=true
# Without writes the variable does not matter to the guard.
must_render "${secure_vals[@]}" -f "${radar_secure[0]}" --set radar.config.fix.enabled=false --set additionalPodEnvVars.AWS_ENDPOINT_URL_S3=http://minio:9000
# Review fix16 LOW: a fully qualified AWS endpoint (one trailing dot) is AWS.
must_render -f "$tmp/secure.yaml" --set radar.config.fix.enabled=true --set storage.provider=compat \
  --set storage.endpoint=https://s3.amazonaws.com.

# Copilot on 708f3f21: radar.auth.appId is compared with every client id the operator's pods can
# use, from the rendered loader config files (config.configOverrides and other paths, any key case),
# the values and the pods' env. Each row: helm args, then the source the message names.
appid_rows=(
  "--set config.configOverrides.union.auth.clientId=other-op|(ConfigMap union-operator, config-overrides.yaml: union.auth.clientId)"
  "--set config.configOverrides.UNION.Auth.ClientID=other-op|(ConfigMap union-operator, config-overrides.yaml: UNION.Auth.ClientID)"
  "--set config.configOverrides.admin.client_id=other-op|(ConfigMap union-operator, config-overrides.yaml: admin.client_id)"
  "--set config.configOverrides.clusterData.appId=other-op|(ConfigMap union-operator, config-overrides.yaml: clusterData.appId)"
  "--set config.union.auth.clientId=other-op|(config.union.auth.clientId)"
  "--set-json operator.podEnv=[{\"name\":\"EXTRA_CLIENT_ID\",\"value\":\"other-op\"}]|variable EXTRA_CLIENT_ID)"
  "--set-json operator.podEnv=[{\"name\":\"EXTRA_CLIENT_ID\",\"valueFrom\":{\"secretKeyRef\":{\"name\":\"s\",\"key\":\"k\"}}}]|takes its client id from valueFrom, which the chart cannot compare: set it with value, so the chart can compare it with radar.auth.appId"
)
for row in "${appid_rows[@]}"; do
  # shellcheck disable=SC2086
  must_fail "${row#*|}" "${secure_vals[@]}" -f "${radar_secure[0]}" --set radar.auth.appId=other-op ${row%%|*}
  # shellcheck disable=SC2086
  must_fail "the reads of radar.agent need radar.auth.appId to be Radar's own app" -f "$tmp/agent.yaml" \
    --set radar.auth.appId=other-op ${row%%|*}
done
must_fail "(secrets.admin.clientId)" "${secure_vals[@]}" -f "${radar_secure[0]}" --set radar.auth.appId=test-auth-client-id
# Another app id there is fine, and so are the cloud workload identities, from valueFrom too.
for name in AZURE_CLIENT_ID azure_client_id DEFAULT_IDENTITY_CLIENT_ID; do
  must_render "${secure_vals[@]}" -f "${radar_secure[0]}" --set-json "operator.podEnv=[{\"name\":\"$name\",\"valueFrom\":{\"configMapKeyRef\":{\"name\":\"c\",\"key\":\"k\"}}}]"
done
must_render "${secure_vals[@]}" -f "${radar_secure[0]}" --set config.configOverrides.union.auth.clientId=another-app

# The same review's audit: the operator proxy reads and writes Radar's storageContainer through the
# operator's storage, so a storage section in config.configOverrides (any key case) that moves it
# off Radar's cloud makes the cloud unknown. Each row: helm args, then "fail" or "render".
override_storage_rows=(
  "--set config.configOverrides.storage.stow.config.endpoint=http://minio:9000|fail"
  "--set config.configOverrides.Storage.type=stow --set config.configOverrides.Storage.stow.kind=s3 --set config.configOverrides.Storage.stow.config.endpoint=http://minio:9000|fail"
  "--set config.configOverrides.storage.type=minio|fail"
  "--set config.configOverrides.storage.type=s3|render"
  "--set config.configOverrides.storage.limits.maxDownloadMBs=10|render"
)
for row in "${override_storage_rows[@]}"; do
  # shellcheck disable=SC2086
  if [ "${row#*|}" = fail ]; then
    must_fail "$unknown_cloud" "${secure_vals[@]}" -f "${radar_secure[0]}" ${row%%|*}
    must_render "${secure_vals[@]}" -f "${radar_secure[0]}" --set radar.storageDenyConfigured=true ${row%%|*}
  else
    must_render "${secure_vals[@]}" -f "${radar_secure[0]}" ${row%%|*}
  fi
done

# Copilot on 132217df: Radar has no component id yet, so the reserved platform.union.ai/component
# from additionalPodLabels or Radar's own podLabels stays off its pods (runtime and agent), while
# the other user labels stay (charts/CONVENTIONS.md, tests/test-workload-labels.py).
override_vals=(-f "$SCRIPT_DIR/values/dataplane.component-label-override.yaml" -f "$tmp/secure.yaml" -f "$tmp/agent.yaml"
  --set 'radar.podLabels.platform\.union\.ai/component=user-override'
  --set 'radar.agent.podLabels.platform\.union\.ai/component=user-override')
if render "${override_vals[@]}"; then
  awk '/^# Source: /{keep = ($0 ~ /templates\/radar\/(deployment|agent-service)\.yaml$/)} keep' "$tmp/out" >"$tmp/radar-pods"
  if grep -q 'platform.union.ai/component' "$tmp/radar-pods"; then
    echo "FAIL: a Radar pod keeps the user's platform.union.ai/component"; failures=$((failures + 1))
  fi
  if [ "$(grep -c 'custom-label: custom-value' "$tmp/radar-pods")" -ne 2 ]; then
    echo "FAIL: the other user labels did not reach Radar's pods"; failures=$((failures + 1))
  fi
else
  echo "FAIL: should render: ${override_vals[*]}"; cat "$tmp/err"; failures=$((failures + 1))
fi

if [ "$failures" -gt 0 ]; then echo "$failures Radar guard check(s) failed"; exit 1; fi
echo "Radar guards OK"
