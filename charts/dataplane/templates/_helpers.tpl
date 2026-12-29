{{/*
Support our existing naming schema.
*/}}
{{- define "union-operator.name" -}}
union-operator
{{- end }}

{{- define "union-operator.fullname" -}}
union-operator
{{- end }}

{{/*
In the future we will most likely add in a true operator to manage
deployments.  At that time the existing "operator" service will be
migrated to the "dataplane" service and will use these.
*/}}
{{- define "unionai-dataplane.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "unionai-dataplane.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 54 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 54 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 54 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Renders a complete tree, even values that contains template.
*/}}
{{- define "unionai-dataplane.render" -}}
  {{- if typeIs "string" .value }}
    {{- tpl .value .context }}
  {{ else }}
    {{- tpl (.value | toYaml) .context }}
  {{- end }}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "unionai-dataplane.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Shared selector and metadata labels for resources introduced by the monitoring
split (static Prometheus, dashboards, etc.) that have no pre-existing selectors
to preserve. Existing per-service deployments must NOT use these in their
selectorLabels — see each service's own *.selectorLabels helper instead.
*/}}
{{- define "unionai-dataplane.selectorLabels" -}}
app.kubernetes.io/name: {{ include "unionai-dataplane.fullname" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "unionai-dataplane.labels" -}}
helm.sh/chart: {{ include "unionai-dataplane.chart" . }}
{{ include "unionai-dataplane.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Output the cluster name
*/}}
{{- define "getClusterName" -}}
{{- (tpl .Values.clusterName .) -}}
{{- end -}}

{{/*
Adds custom PodSpec values.
*/}}
{{- define "additionalPodSpec" -}}
{{- with .Values.additionalPodSpec }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "flytepropeller.fullname" -}}
{{- $name := include "unionai-dataplane.fullname" . }}
{{- printf "%s-flytepropeller" $name }}
{{- end }}

{{/*
Returns the FlytePropeller service account name, using the common SA when enabled.
*/}}
{{- define "flytepropeller.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
flytepropeller-system
{{- end -}}
{{- end -}}

{{- define "flytepropeller.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.flytepropeller.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "flytepropeller.selectorLabels" -}}
app.kubernetes.io/name: flytepropeller
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "flytepropeller.labels" -}}
{{- include "flytepropeller.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "flytepropeller.podLabels" -}}
{{ include "global.podLabels" . }}
{{ include "flytepropeller.labels" . }}
{{- with .Values.flytepropeller.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "flytepropeller.scheduling.topologySpreadConstraints" -}}
{{- with .Values.flytepropeller.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropeller.scheduling.affinity" -}}
{{- with .Values.flytepropeller.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropeller.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.flytepropeller.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropeller.scheduling.nodeName" -}}
{{- with .Values.flytepropeller.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "flytepropeller.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.flytepropeller.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropeller.scheduling" -}}
{{- if .Values.flytepropeller.topologySpreadConstraints }}
{{- include "flytepropeller.scheduling.topologySpreadConstraints" . }}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.flytepropeller.affinity }}
{{- include "flytepropeller.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.flytepropeller.nodeSelector }}
{{- include "flytepropeller.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.flytepropeller.nodeName }}
{{- include "flytepropeller.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.flytepropeller.tolerations }}
{{- include "flytepropeller.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{- define "leaseworker.scheduling.topologySpreadConstraints" -}}
{{- with .Values.leaseworker.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "leaseworker.scheduling.affinity" -}}
{{- with .Values.leaseworker.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "leaseworker.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.leaseworker.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "leaseworker.scheduling.nodeName" -}}
{{- with .Values.leaseworker.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "leaseworker.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.leaseworker.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "leaseworker.scheduling" -}}
{{- if .Values.leaseworker.topologySpreadConstraints }}
{{- include "leaseworker.scheduling.topologySpreadConstraints" . }}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.leaseworker.affinity }}
{{- include "leaseworker.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.leaseworker.nodeSelector }}
{{- include "leaseworker.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.leaseworker.nodeName }}
{{- include "leaseworker.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.leaseworker.tolerations }}
{{- include "leaseworker.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{- define "flytepropellerwebhook.selectorLabels" -}}
app.kubernetes.io/name: union-pod-webhook
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "flytepropellerwebhook.labels" -}}
{{- include "flytepropellerwebhook.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "flytepropellerwebhook.podLabels" -}}
{{ include "global.podLabels" . }}
{{ include "flytepropellerwebhook.labels" . }}
{{- with .Values.flytepropellerwebhook.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "flytepropellerwebhook.scheduling.topologySpreadConstraints" -}}
{{- with .Values.flytepropellerwebhook.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropellerwebhook.scheduling.affinity" -}}
{{- with .Values.flytepropellerwebhook.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropellerwebhook.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.flytepropellerwebhook.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropellerwebhook.scheduling.nodeName" -}}
{{- with .Values.flytepropellerwebhook.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "flytepropellerwebhook.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.flytepropellerwebhook.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "flytepropellerwebhook.scheduling" -}}
{{- if .Values.flytepropellerwebhook.topologySpreadConstraints }}
{{- include "flytepropellerwebhook.scheduling.topologySpreadConstraints"}}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.flytepropellerwebhook.affinity }}
{{- include "flytepropellerwebhook.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.flytepropellerwebhook.nodeSelector }}
{{- include "flytepropellerwebhook.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.flytepropellerwebhook.nodeName }}
{{- include "flytepropellerwebhook.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.flytepropellerwebhook.tolerations }}
{{- include "flytepropellerwebhook.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{- define "flyteconnector.name" -}}
flyteconnector
{{- end -}}

{{/*
Returns the flyteconnector service account name, using the common SA when enabled.
*/}}
{{- define "flyteconnector.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
{{- include "flyteconnector.name" . -}}
{{- end -}}
{{- end -}}

{{/*
Annotations for a standalone flyteconnector service account: the platform cloud identity
first, then any component-specific overrides.
*/}}
{{- define "flyteconnector.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.flyteconnector.serviceAccount.annotations }}
{{ tpl (toYaml .) $ }}
{{- end }}
{{- end }}

{{- define "flyteconnector.selectorLabels" -}}
app.kubernetes.io/name: {{ template "flyteconnector.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "flyteconnector.labels" -}}
{{ include "flyteconnector.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "nodeobserver.serviceAccountName" -}}
{{- default "nodeobserver-system" .Values.nodeobserver.serviceAccount.name }}
{{- end }}

{{- define "nodeobserver.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.nodeobserver.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "nodeobserver.selectorLabels" -}}
app.kubernetes.io/name: nodeobserver
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "nodeobserver.labels" -}}
{{- include "nodeobserver.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "uvolBroker.selectorLabels" -}}
app.kubernetes.io/name: uvol-broker
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "uvolBroker.labels" -}}
{{- include "uvolBroker.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "nodeBootstrap.selectorLabels" -}}
app.kubernetes.io/name: union-node-bootstrap
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "nodeBootstrap.labels" -}}
{{- include "nodeBootstrap.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
The CLOUD_PROVIDER node-bootstrap installs for: it picks the image's
/union/install.d/<cloud> tree (registry credential helpers, and on aws the
criu/gvisor extras). nodeBootstrap.cloudProvider wins; else the top-level
`provider`. Only aws, gcp and azure have an install tree, so anything else
(custom, oci, metal) fails here rather than crash-looping on every node.
*/}}
{{- define "nodeBootstrap.cloudProvider" -}}
{{- $p := .Values.nodeBootstrap.cloudProvider | default (.Values.provider | default "") -}}
{{- if not (has $p (list "aws" "gcp" "azure")) -}}
{{- fail (printf "nodeBootstrap.enabled needs a cloud provider of aws, gcp or azure (got %q from nodeBootstrap.cloudProvider / provider); node-bootstrap has no install tree for other platforms" $p) -}}
{{- end -}}
{{- $p -}}
{{- end -}}

{{/*
Effective PriorityClass name for the uvol broker (only invoked when the broker
is enabled): explicit name wins; else when the chart creates the class, a
release-scoped default (RFC 1123: lowercased, <=63 chars, no trailing '-').
Empty name with priorityClass.create=false is rejected — the broker is critical
infra and must have a deliberate class, so bring your own or let the chart make one.
*/}}
{{- define "uvolBroker.priorityClassName" -}}
{{- if .Values.uvolMountBroker.priorityClassName -}}
{{- .Values.uvolMountBroker.priorityClassName -}}
{{- else if .Values.uvolMountBroker.priorityClass.create -}}
{{- printf "%s-uvol-broker" .Release.Name | lower | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- fail "uvolMountBroker: priorityClassName is empty and priorityClass.create is false — set priorityClassName to bring your own class, or enable priorityClass.create." -}}
{{- end -}}
{{- end -}}

{{- define "gpuFaultWatcher.selectorLabels" -}}
app.kubernetes.io/name: gpufaultwatcher
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}

{{- define "gpuFaultWatcher.labels" -}}
{{- include "gpuFaultWatcher.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
{{- end -}}

{{/*
"true" when the operator runs without its cluster permissions: from
config.operator.disableClusterPermissions or, when that is unset or false, from
config.configOverrides.operator.disableClusterPermissions. The overrides are read after
templating, as the operator ConfigMap renders them, so a templated key counts too. A
string is templated and read as the operator reads a boolean.
*/}}
{{- define "operator.clusterPermissionsDisabled" -}}
{{- $rendered := fromYaml (tpl (toYaml (.Values.config.configOverrides | default dict)) .) -}}
{{- $overrides := dig "operator" dict $rendered | default dict -}}
{{- $value := dig "disableClusterPermissions" false $overrides -}}
{{- if .Values.config.operator.disableClusterPermissions -}}
{{- $value = .Values.config.operator.disableClusterPermissions -}}
{{- end -}}
{{- include "dataplane.parseBool" (dict "value" $value "ctx" . "key" "config.operator.disableClusterPermissions") -}}
{{- end -}}

{{/*
"true" when either config.operator.disableClusterPermissions or
config.configOverrides.operator.disableClusterPermissions (read after templating) is
true. The operator merges config-overrides.yaml before config.yaml, so there a quoted
"false" in config.operator hides a true override (an unquoted one is not rendered). The
GPU guards use this helper instead of operator.clusterPermissionsDisabled, so that they
refuse in that case too.
An empty or null operator override reads as no override, as in that helper.
*/}}
{{- define "gpu.clusterPermissionsDisabled" -}}
{{- $rendered := fromYaml (tpl (toYaml (.Values.config.configOverrides | default dict)) .) -}}
{{- $overrides := dig "operator" dict $rendered | default dict -}}
{{- $override := dig "disableClusterPermissions" false $overrides -}}
{{- $fromOverrides := include "dataplane.parseBool" (dict "value" $override "ctx" . "key" "config.configOverrides.operator.disableClusterPermissions") -}}
{{- $explicit := include "dataplane.parseBool" (dict "value" .Values.config.operator.disableClusterPermissions "ctx" . "key" "config.operator.disableClusterPermissions") -}}
{{- if or $fromOverrides $explicit -}}true{{- end -}}
{{- end -}}

{{/*
"true" when the GPU fault watcher runs: as the gpuFaultWatcher component of the Union
node agent (unionNodeAgent.enabled and unionNodeAgent.components.gpuFaultWatcher.enabled).
The watcher runs privileged in the host PID namespace, reads the pods on its node and
writes the status of its node.
These are cluster-scoped grants, so the render fails with disableClusterPermissions,
set in config.operator or in config.configOverrides.operator.
In singleNamespace mode (low_privilege is the older name) the watcher gets only the
narrow grants that nodeagent/serviceaccount.yaml declares. The render then also
fails with unionNodeAgent.restrictNodeWrites false, because the admission policies are
what hold the node status and event writes to the node of the watcher. For the same
reason it fails on a cluster that does not serve ValidatingAdmissionPolicy.
The switches must be YAML booleans, since a quoted "false" is truthy. A missing
unionNodeAgent map, as after helm upgrade --reuse-values from an older chart, reads as
off.
*/}}
{{- define "gpuFaultWatcher.enabled" -}}
{{- if include "nodeAgent.componentEnabled" (dict "ctx" . "name" "gpuFaultWatcher") -}}
{{- if include "gpu.clusterPermissionsDisabled" . -}}
{{- fail "unionNodeAgent.components.gpuFaultWatcher.enabled needs cluster permissions: the watcher is a privileged, host-PID DaemonSet that reads the pods on its node and writes the status of its node. Leave disableClusterPermissions false in config.operator and config.configOverrides.operator, or leave unionNodeAgent.components.gpuFaultWatcher.enabled false" -}}
{{- end -}}
{{- if and (include "singleNamespace" .) (not (include "nodeAgent.restrictNodeWrites" .)) -}}
{{- fail "unionNodeAgent.restrictNodeWrites: false is not allowed with singleNamespace. In singleNamespace mode the watcher can write node status and pod events only under the admission policies that hold it to its own node. Leave restrictNodeWrites true, set singleNamespace to false, or leave unionNodeAgent.components.gpuFaultWatcher.enabled false" -}}
{{- end -}}
{{- if and (include "singleNamespace" .) (not (include "gpuFaultWatcher.admissionPolicyAPI" .)) -}}
{{- fail "unionNodeAgent.components.gpuFaultWatcher.enabled with singleNamespace needs a cluster that serves admissionregistration.k8s.io/v1 ValidatingAdmissionPolicy (Kubernetes 1.30 and later). In singleNamespace mode the watcher can write node status and pod events only under the admission policies that hold it to its own node, and RBAC alone cannot do that. Use a cluster that serves the API, set singleNamespace to false, or leave unionNodeAgent.components.gpuFaultWatcher.enabled false. An offline helm template needs --api-versions admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" unless unionNodeAgent.restrictNodeWrites is false. A missing value (as after
helm upgrade --reuse-values) or null means the default, true. Only a YAML boolean false
turns the admission policies off. A quoted "false" is truthy, so a string fails.
*/}}
{{- define "nodeAgent.restrictNodeWrites" -}}
{{- $restrict := (.Values.unionNodeAgent | default dict).restrictNodeWrites -}}
{{- if kindIs "invalid" $restrict -}}
true
{{- else if not (kindIs "bool" $restrict) -}}
{{- fail (printf "unionNodeAgent.restrictNodeWrites must be a YAML boolean (true or false), not %q. A quoted string is truthy whatever it says, so the chart refuses it rather than guess whether to install the admission policies." (toString $restrict)) -}}
{{- else if $restrict -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when the own-node admission policies render: for an agent component that calls
the API, or without the agent with unionNodeAgent.preinstallAdmissionPolicies. The
preinstall value is read first, so a wrong type fails in every render.
*/}}
{{- define "nodeAgent.admissionPoliciesRender" -}}
{{- if and (or (include "nodeAgent.preinstallAdmissionPolicies" .) (include "nodeAgent.usesAPI" .)) (include "gpuFaultWatcher.admissionPolicies" .) -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when unionNodeAgent.preinstallAdmissionPolicies is true. A missing or null value
means false, and a string fails, as for restrictNodeWrites.
*/}}
{{- define "nodeAgent.preinstallAdmissionPolicies" -}}
{{- $preinstall := (.Values.unionNodeAgent | default dict).preinstallAdmissionPolicies -}}
{{- if and (not (kindIs "invalid" $preinstall)) (not (kindIs "bool" $preinstall)) -}}
{{- fail (printf "unionNodeAgent.preinstallAdmissionPolicies must be a YAML boolean (true or false), not %q." (toString $preinstall)) -}}
{{- else if $preinstall -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when the cluster serves admissionregistration.k8s.io/v1 ValidatingAdmissionPolicy.
*/}}
{{- define "gpuFaultWatcher.admissionPolicyAPI" -}}
{{- if .Capabilities.APIVersions.Has "admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy" -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when the chart may install the own-node admission policies of the Union node
agent: with unionNodeAgent.restrictNodeWrites, on a cluster that serves the API. The
policies render only when a component of the agent calls the API. Outside singleNamespace mode the
Kubernetes version must also be 1.30 or later. In singleNamespace mode the API alone
decides, since a cluster that serves the v1 API runs 1.30 or later, and the watcher
fails the render without it.
*/}}
{{- define "gpuFaultWatcher.admissionPolicies" -}}
{{- if and (include "nodeAgent.restrictNodeWrites" .) (include "gpuFaultWatcher.admissionPolicyAPI" .) -}}
{{- if or (include "singleNamespace" .) (semverCompare ">=1.30.0-0" .Capabilities.KubeVersion.Version) -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
The admission policy variable "node": the node the request's service account token is
bound to, or "" when the token names none. has() comes first, because a user with no
extras has no extra field.
*/}}
{{- define "gpuFaultWatcher.tokenNodeVariable" -}}
- name: node
  expression: >-
    has(request.userInfo.extra) &&
    'authentication.kubernetes.io/node-name' in request.userInfo.extra &&
    size(request.userInfo.extra['authentication.kubernetes.io/node-name']) > 0 ?
    request.userInfo.extra['authentication.kubernetes.io/node-name'][0] : ""
{{- end -}}

{{/*
The chart's own non-preempting class, used when gpuFaultWatcher.priorityClassName
names no existing class. A PriorityClass is cluster-scoped, so its name carries the
full release namespace, which holds one watcher only. The name is not truncated: a
PriorityClass name can have 253 characters, and a truncated name can be the same for
two namespaces.
*/}}
{{- define "gpuFaultWatcher.priorityClassName" -}}
{{- .Values.gpuFaultWatcher.priorityClassName | default (printf "%s-gpufaultwatcher" .Release.Namespace | lower) -}}
{{- end -}}

{{/*
The first union release whose operator has the GPU quarantine controller. Earlier
releases reject the gpuQuarantine config section.
*/}}
{{- define "gpuQuarantine.minOperatorVersion" -}}
2026.12.3
{{- end -}}

{{- define "dataplane.unionTag" -}}
{{- .Values.image.union.tag | default .Chart.AppVersion | toString -}}
{{- end -}}

{{/*
"true" when the union image tag is a SemVer 2.0.0 release below .minimum. Pre-releases
of the minimum pass. Other tags, such as a commit SHA, are not checked.
*/}}
{{- define "dataplane.unionTagBelow" -}}
{{- $tag := include "dataplane.unionTag" .ctx -}}
{{- $number := `(0|[1-9][0-9]*)` -}}
{{- $identifier := `(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)` -}}
{{- $release := printf `^v?%s\.%s\.%s(-%s(\.%s)*)?$` $number $number $number $identifier $identifier -}}
{{- if and (regexMatch $release $tag) (semverCompare (printf "<%s-0" .minimum) $tag) }}true{{ end -}}
{{- end -}}

{{- /* "true" when .path is .dir or below it. */}}
{{- define "dataplane.pathWithin" -}}
{{- $dir := clean .dir | trimSuffix "/" -}}
{{- $path := clean .path -}}
{{- if or (eq $path $dir) (hasPrefix (printf "%s/" $dir) $path) }}true{{ end -}}
{{- end -}}

{{- /* The path, cleaned, with a leading /var/run read as /run. */}}
{{- define "dataplane.runPath" -}}
{{- $path := clean . -}}
{{- ternary (printf "/run%s" (trimPrefix "/var/run" $path)) $path (or (eq $path "/var/run") (hasPrefix "/var/run/" $path)) -}}
{{- end -}}

{{- /*
"true" when the container path .path is .dir or below it, as written or with /var/run
read as /run. Most images link /var/run to /run, so the two name one directory, but an
image may have a real /var/run, where /var/run/x is below /var only as written. Where a
host path must really be below another, use dataplane.pathWithin, since the host may
not have the link.
*/}}
{{- define "dataplane.mountWithin" -}}
{{- if or (include "dataplane.pathWithin" .) (include "dataplane.pathWithin" (dict "path" (include "dataplane.runPath" .path) "dir" (include "dataplane.runPath" .dir))) }}true{{ end -}}
{{- end -}}

{{- /*
Checks of a container's mounts (.mounts: name, mountPath, mountPropagation, and key, the
values key that sets the path, where there is one). .component names the pod in the
messages. The paths check fails when two mounts use one path.
*/}}
{{- define "dataplane.checkMountPaths" -}}
{{- $component := .component -}}
{{- $paths := dict -}}
{{- range .mounts -}}
{{- $path := include "dataplane.runPath" .mountPath -}}
{{- if hasKey $paths $path -}}
{{- $first := get $paths $path -}}
{{- $alias := ne (clean $first.mountPath) (clean .mountPath) -}}
{{- fail (printf "the %s mounts %s and %s both use %s%s. Kubernetes refuses a container with two mounts at one path: give them different paths." $component (include "dataplane.mountLabel" $first) (include "dataplane.mountLabel" .) (ternary $path (clean .mountPath) $alias) (ternary " (/var/run links to /run in most images)" "" $alias)) -}}
{{- end -}}
{{- $_ := set $paths $path . -}}
{{- end -}}
{{- end -}}

{{- /*
The nesting check fails for a mount nested in a Bidirectional mount, which propagates
back to the host and doubles on every container start. It also fails for a nesting that
only the /var/run link to /run makes: the runtime mounts a parent before its child by
the paths as written, so the parent may be mounted last and hide the child.
*/}}
{{- define "dataplane.checkMountNesting" -}}
{{- $component := .component -}}
{{- range $outer := .mounts -}}
{{- range $inner := $.mounts -}}
{{- $self := and (eq $inner.name $outer.name) (eq (clean $inner.mountPath) (clean $outer.mountPath)) -}}
{{- if and (not $self) (include "dataplane.mountWithin" (dict "path" $inner.mountPath "dir" $outer.mountPath)) -}}
{{- $in := include "dataplane.mountDescription" $inner -}}
{{- $out := include "dataplane.mountDescription" $outer -}}
{{- if eq ($outer.mountPropagation | default "") "Bidirectional" -}}
{{- fail (printf "the %s mount %s is inside the Bidirectional mount %s. A mount nested in a Bidirectional mount propagates back to the host and doubles on every container start. Move %s outside %s." $component $in $out $inner.mountPath $outer.mountPath) -}}
{{- else if not (include "dataplane.pathWithin" (dict "path" $inner.mountPath "dir" $outer.mountPath)) -}}
{{- fail (printf "the %s mount %s is inside the mount %s only through the /var/run link to /run, so the runtime may mount %s last and hide %s. Write both paths under /run, or both under /var/run." $component $in $out $outer.name $inner.name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "dataplane.mountLabel" -}}
{{- .name }}{{ with .key }} ({{ . }}){{ end -}}
{{- end -}}

{{- define "dataplane.mountDescription" -}}
{{- .name }} ({{ with .key }}{{ . }}, {{ end }}{{ .mountPath }})
{{- end -}}

{{- /*
.value as a whole number from .min to .max, printed in decimal, or a render failure
that names .key. .what says what the number is, such as "a whole TCP port". A YAML
number may be a float, and a plain int cast would silently change 9096.5 or 1e20. A
quoted number such as "9096" is accepted, as the standalone workloads accept it, but
not with a leading zero, which the int casts in the templates read as octal.
*/}}
{{- define "dataplane.wholeNumber" -}}
{{- $v := .value -}}
{{- if and (kindIs "string" $v) (regexMatch "^-?(0|[1-9][0-9]*)$" $v) -}}
{{- $v = float64 $v -}}
{{- end -}}
{{- if not (and (or (kindIs "float64" $v) (kindIs "int64" $v) (kindIs "int" $v)) (eq (floor $v) (float64 $v)) (ge (float64 $v) (float64 .min)) (le (float64 $v) (float64 .max))) -}}
{{- fail (printf "%s must be %s from %d to %d, not %s.%s" .key (.what | default "a whole number") .min .max (toJson .value) (.note | default "")) -}}
{{- end -}}
{{- printf "%d" (int64 $v) -}}
{{- end -}}

{{- /*
A host directory mounted into a privileged pod must be absolute and not the node's
root, which would hand the pod the whole node.
*/}}
{{- define "dataplane.hostDir" -}}
{{- $dir := toString .path -}}
{{- if or (not (hasPrefix "/" $dir)) (eq (clean $dir) "/") -}}
{{- fail (printf "%s must be an absolute directory on the node other than its root, since it is mounted into a privileged pod; got %q" .key $dir) -}}
{{- end -}}
{{- end -}}

{{/*
The rendered chart workloads, hooks included, that run as .account, other than the one
named .self, as "<names> also runs" or "<names> also run", or "" when there are none. Without
commonServiceAccount each workload has its own account, but a name in the values can
still make two of them the same.
*/}}
{{- define "dataplane.accountSharers" -}}
{{- $account := .account -}}
{{- $self := .self -}}
{{- $ctx := .ctx -}}
{{- with .ctx -}}
{{- $accounts := list (dict "name" "the operator" "sa" (include "operator.serviceAccountName" .)) (dict "name" "the operator proxy" "sa" (include "proxy.serviceAccountName" .)) -}}
{{- /* The key renders after the pod's own serviceAccountName and wins, so "" runs every Union pod as default. */ -}}
{{- $podSpec := .Values.additionalPodSpec | default dict -}}
{{- if or (hasKey $podSpec "serviceAccountName") (hasKey $podSpec "serviceAccount") -}}
{{- $accounts = append $accounts (dict "name" "every Union pod, through additionalPodSpec," "sa" ($podSpec.serviceAccountName | default $podSpec.serviceAccount | default "default")) -}}
{{- end -}}
{{- if or .Values.leaseworker.enabled (include "inline-leaseworker.enabled" .) -}}
{{- $accounts = append $accounts (dict "name" "the leaseworker" "sa" (include "leaseworker.serviceAccountName" .)) -}}
{{- end -}}
{{- if .Values.flytepropellerwebhook.enabled -}}
{{- $accounts = append $accounts (dict "name" "the webhook" "sa" (include "webhook.serviceAccountName" .)) -}}
{{- end -}}
{{- if .Values.flytepropeller.enabled -}}
{{- $accounts = append $accounts (dict "name" "flytepropeller" "sa" (include "flytepropeller.serviceAccountName" .)) -}}
{{- end -}}
{{- if .Values.nodeobserver.enabled -}}
{{- $accounts = append $accounts (dict "name" "the node observer" "sa" (include "nodeobserver.serviceAccountName" .)) -}}
{{- end -}}
{{- if and .Values.clusterresourcesync.enabled (not (include "singleNamespace" .)) -}}
{{- $accounts = append $accounts (dict "name" "cluster resource sync" "sa" (include "clusterresourcesync.workloadServiceAccountName" .)) -}}
{{- end -}}
{{- if .Values.zero_trust.enabled -}}
{{- $accounts = append $accounts (dict "name" "the dataproxy" "sa" (include "dataproxy.serviceAccountName" .)) -}}
{{- end -}}
{{- if .Values.flyteconnector.enabled -}}
{{- $accounts = append $accounts (dict "name" "the flyte connector" "sa" (include "flyteconnector.serviceAccountName" .)) -}}
{{- end -}}
{{- if include "imagebuilder.buildkit.enabled" . -}}
{{- $accounts = append $accounts (dict "name" "BuildKit" "sa" (include "buildkit.serviceAccountName" .)) -}}
{{- end -}}
{{- if include "nodeAgent.enabled" . -}}
{{- $accounts = append $accounts (dict "name" "the Union node agent" "sa" "union-node-agent") -}}
{{- end -}}
{{- if .Values.nodeBootstrap.enabled -}}
{{- $accounts = append $accounts (dict "name" "node-bootstrap" "sa" "union-node-bootstrap") -}}
{{- end -}}
{{- if include "serving.useVendoredGateway" . -}}
{{- range $component := list "controller" "webhook" "autoscaler" "activator" "kourier" -}}
{{- $accounts = append $accounts (dict "name" (printf "the knative %s" $component) "sa" (include (printf "knative.%s.serviceAccountName" $component) $ctx)) -}}
{{- end -}}
{{- end -}}
{{- /* The legacy Knative subchart has fixed accounts, in the release namespace only if namespaceOverride resolves there. */ -}}
{{- $legacy := index .Values "knative-operator" | default dict -}}
{{- if and $legacy.enabled (eq (tpl (default "knative-operator" $legacy.namespaceOverride) $ctx) .Release.Namespace) -}}
{{- range $sa := list "knative-operator" "operator-webhook" -}}
{{- $accounts = append $accounts (dict "name" (printf "the legacy Knative %s" $sa) "sa" $sa) -}}
{{- end -}}
{{- end -}}
{{- /* The KnativeServing that the chart renders for the legacy operator runs in the release namespace, with the upstream Serving and net-kourier accounts. */ -}}
{{- if include "serving.useKnativeOperator" . -}}
{{- range $sa := list "controller" "activator" -}}
{{- $accounts = append $accounts (dict "name" (printf "Knative Serving %s" $sa) "sa" $sa) -}}
{{- end -}}
{{- $accounts = append $accounts (dict "name" "the Knative net-kourier controller" "sa" "net-kourier") -}}
{{- end -}}
{{- if .Values.prometheus.enabled -}}
{{- $accounts = append $accounts (dict "name" "the Prometheus server" "sa" (include "prometheus.serverServiceAccountName" .)) -}}
{{- end -}}
{{- /* Hooks run on a later install or upgrade with the grants already bound. */ -}}
{{- if and .Values.imagePrewarm.enabled .Values.global.imageMirrors -}}
{{- $accounts = append $accounts (dict "name" "the image pre-warm Job" "sa" "image-prewarm") -}}
{{- end -}}
{{- $accounts = append $accounts (dict "name" "the pre-upgrade hook" "sa" (printf "%s-pre-upgrade" .Release.Name)) -}}
{{- if and .Values.flytepropellerwebhook.enabled .Values.flytepropellerwebhook.legacyWebhookCleanup.enabled -}}
{{- $accounts = append $accounts (dict "name" "the webhook cleanup hook" "sa" (include "webhook.cleanupServiceAccountName" .)) -}}
{{- end -}}
{{- /* The Envoy gateway sets no account, so it runs as default. */ -}}
{{- if include "serving.renderGateway" . -}}
{{- $accounts = append $accounts (dict "name" "the Envoy gateway" "sa" "default") -}}
{{- end -}}
{{- /*
Accounts in extraObjects, in the release namespace: every document of a string, split
where Helm splits a manifest, and every item of a List or typed list such as PodList.
A list in a list fails. Any kind can run pods (Knative, Argo, the Prometheus Operator
and other operators), so the walk reads every string serviceAccountName and
serviceAccount field at any depth, whatever the kind. It skips metadata, where such a
key is an annotation or label, and the top-level data, stringData, binaryData and
status, which hold free-form values. A pod that names no account runs as default,
which is never the operator's or the agent's account.
*/ -}}
{{- range $value := .Values.extraObjects -}}
{{- range $doc := regexSplit "(?:^|\\s*\n)---\\s*" (include "unionai-dataplane.render" (dict "value" $value "context" $ctx)) -1 -}}
{{- $object := fromYaml $doc -}}
{{- if hasKey $object "Error" -}}
{{- fail (printf "an extraObjects document does not parse, so the chart cannot check its service account: %s" $object.Error) -}}
{{- end -}}
{{- $isList := and (hasSuffix "List" (toString $object.kind)) (hasKey $object "items") -}}
{{- range $item := ternary ($object.items | default list) (list $object) $isList -}}
{{- $kind := toString $item.kind -}}
{{- if and $isList (hasSuffix "List" $kind) (hasKey $item "items") -}}
{{- fail "an extraObjects list holds another list, which the chart cannot check for service accounts. Put the inner items in the outer list." -}}
{{- end -}}
{{- $label := trim (printf "%s %s" $kind (dig "metadata" "name" "" $item)) -}}
{{- if eq (dig "metadata" "namespace" "" $item | default $ctx.Release.Namespace) $ctx.Release.Namespace -}}
{{- $frontier := list (dict "path" "" "node" $item) -}}
{{- range until 32 -}}
{{- $next := list -}}
{{- range $entry := $frontier -}}
{{- $prefix := ternary "" (printf "%s." $entry.path) (eq $entry.path "") -}}
{{- if kindIs "map" $entry.node -}}
{{- range $key, $child := $entry.node -}}
{{- if and (has $key (list "serviceAccountName" "serviceAccount")) (kindIs "string" $child) $child -}}
{{- $accounts = append $accounts (dict "name" (printf "extraObjects %s at %s%s" $label $prefix $key) "sa" $child) -}}
{{- else if and (or (kindIs "map" $child) (kindIs "slice" $child)) (ne $key "metadata") (not (and (eq $entry.path "") (has $key (list "data" "stringData" "binaryData" "status")))) -}}
{{- $next = append $next (dict "path" (printf "%s%s" $prefix $key) "node" $child) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- range $i, $child := $entry.node -}}
{{- if or (kindIs "map" $child) (kindIs "slice" $child) -}}
{{- $next = append $next (dict "path" (printf "%s[%d]" $entry.path $i) "node" $child) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $frontier = $next -}}
{{- end -}}
{{- if $frontier -}}
{{- fail (printf "extraObjects %s nests deeper than 32 levels, which the chart does not walk for service accounts." $label) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /*
Subchart workloads in the release namespace, with the account that each chart's own
helper gives them, generated or set. The helpers are global, so each is called with
its chart's values, and with its alias as the chart name, as Helm renders it. Each
entry: label, enabled, chart name, values, helper.
*/ -}}
{{- $subcharts := list -}}
{{- range $sub := list "dcgm-exporter" "opencost" "metrics-server" "ingress-nginx" -}}
{{- $values := index $ctx.Values $sub | default dict -}}
{{- $subcharts = append $subcharts (list $sub $values.enabled $sub $values (printf "%s.serviceAccountName" $sub)) -}}
{{- end -}}
{{- $nginx := index .Values "ingress-nginx" | default dict -}}
{{- $nginxWebhooks := ($nginx.controller | default dict).admissionWebhooks | default dict -}}
{{- $subcharts = append $subcharts (list "the ingress-nginx admission Jobs" (and $nginx.enabled $nginxWebhooks.enabled ($nginxWebhooks.patch | default dict).enabled (not ($nginxWebhooks.certManager | default dict).enabled)) "ingress-nginx" $nginx "ingress-nginx.admissionWebhooks.patch.serviceAccountName") -}}
{{- $subcharts = append $subcharts (list "the ingress-nginx default backend" (and $nginx.enabled ($nginx.defaultBackend | default dict).enabled) "ingress-nginx" $nginx "ingress-nginx.defaultBackend.serviceAccountName") -}}
{{- $subcharts = append $subcharts (list "Fluent Bit" .Values.fluentbit.enabled "fluentbit" .Values.fluentbit "fluent-bit.serviceAccountName") -}}
{{- if .Values.prometheus.enabled -}}
{{- range $sub := list "alertmanager" "kube-state-metrics" "prometheus-pushgateway" "prometheus-node-exporter" -}}
{{- $values := index $ctx.Values.prometheus $sub | default dict -}}
{{- $subcharts = append $subcharts (list (printf "prometheus.%s" $sub) $values.enabled $sub $values (printf "%s.serviceAccountName" $sub)) -}}
{{- end -}}
{{- end -}}
{{- $monitoring := .Values.monitoring | default dict -}}
{{- $operator := $monitoring.prometheusOperator | default dict -}}
{{- $webhooks := $operator.admissionWebhooks | default dict -}}
{{- if $monitoring.enabled -}}
{{- range $key, $helper := dict "prometheusOperator" "operator" "prometheus" "prometheus" "alertmanager" "alertmanager" "thanosRuler" "thanosRuler" -}}
{{- $subcharts = append $subcharts (list (printf "monitoring.%s" $key) (index $monitoring $key | default dict).enabled "monitoring" $monitoring (printf "kube-prometheus-stack.%s.serviceAccountName" $helper)) -}}
{{- end -}}
{{- range $key, $sub := dict "grafana" "grafana" "kubeStateMetrics" "kube-state-metrics" "nodeExporter" "prometheus-node-exporter" "windowsMonitoring" "prometheus-windows-exporter" -}}
{{- $subcharts = append $subcharts (list (printf "monitoring.%s" $sub) (index $monitoring $key | default dict).enabled $sub (index $monitoring $sub | default dict) (printf "%s.serviceAccountName" $sub)) -}}
{{- end -}}
{{- $grafana := $monitoring.grafana | default dict -}}
{{- $subcharts = append $subcharts (list "the monitoring.grafana test pod" (and $grafana.enabled ($grafana.testFramework | default dict).enabled) "grafana" $grafana "grafana.serviceAccountNameTest") -}}
{{- $subcharts = append $subcharts (list "the monitoring admission webhook Deployment" (and $operator.enabled ($webhooks.deployment | default dict).enabled) "monitoring" $monitoring "kube-prometheus-stack.operator.admissionWebhooks.serviceAccountName") -}}
{{- $crds := $monitoring.crds | default dict -}}
{{- $subcharts = append $subcharts (list "the monitoring CRD upgrade Job" (and $crds.enabled ($crds.upgradeJob | default dict).enabled) "crds" $crds "kube-prometheus-stack.crd.upgradeJob.serviceAccountName") -}}
{{- /* The Grafana image renderer runs as default unless it names an account. */ -}}
{{- $renderer := $grafana.imageRenderer | default dict -}}
{{- if and $grafana.enabled $renderer.enabled (eq (tpl (default .Release.Namespace $grafana.namespaceOverride) $ctx) .Release.Namespace) -}}
{{- $accounts = append $accounts (dict "name" "the monitoring.grafana image renderer" "sa" ($renderer.serviceAccountName | default "default")) -}}
{{- end -}}
{{- end -}}
{{- range $subcharts -}}
{{- $chart := dict "Values" (index . 3) "Release" $ctx.Release "Chart" (dict "Name" (index . 2)) -}}
{{- if and (index . 1) (eq (tpl (default $ctx.Release.Namespace $chart.Values.namespaceOverride) $ctx) $ctx.Release.Namespace) -}}
{{- $accounts = append $accounts (dict "name" (index . 0) "sa" (include (index . 4) $chart | trim)) -}}
{{- end -}}
{{- end -}}
{{- /* The Prometheus Operator's admission hook Jobs run as <fullname>-admission. */ -}}
{{- if and $monitoring.enabled $operator.enabled $webhooks.enabled ($webhooks.patch | default dict).enabled (not ($webhooks.certManager | default dict).enabled) (eq (tpl (default .Release.Namespace $monitoring.namespaceOverride) $ctx) .Release.Namespace) -}}
{{- $stack := dict "Values" $monitoring "Release" .Release "Chart" (dict "Name" "monitoring") -}}
{{- $accounts = append $accounts (dict "name" "the monitoring admission hook" "sa" (printf "%s-admission" (include "kube-prometheus-stack.fullname" $stack))) -}}
{{- end -}}
{{- $names := list -}}
{{- range $accounts -}}
{{- if and (eq .sa $account) (ne .name $self) -}}
{{- $names = append $names .name -}}
{{- end -}}
{{- end -}}
{{- with $names -}}
{{- printf "%s also %s" (join ", " .) (ternary "runs" "run" (eq (len .) 1)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
"true" when the operator runs the GPU quarantine controller. The operator starts it
only with its cluster permissions and otherwise just logs a warning, so the render
fails when they are missing. An older operator crashloops on the gpuQuarantine
section, so the render also fails for a release tag below the minimum (pre-releases
of the minimum pass). Other tags, such as a commit SHA or a tag that is not SemVer
2.0.0 (2026.12.3-internal_build), are not checked. The section
in config.configOverrides would skip these checks and the RBAC, so the render fails
with it there, read after templating as the operator ConfigMap renders it. enabled
must be a YAML boolean, since a quoted "false" is truthy, and a missing gpuQuarantine
map, as after helm upgrade --reuse-values from an older chart, reads as off. The
controller patches any node, so the operator must run on its own service account: on
the shared account the grant, whether the chart or you make it, would reach every
workload that runs on it.
*/}}
{{- define "gpuQuarantine.enabled" -}}
{{- if hasKey (fromYaml (tpl (toYaml (.Values.config.configOverrides | default dict)) .)) "gpuQuarantine" -}}
{{- fail "config.configOverrides.gpuQuarantine is not supported: set GPU quarantine in config.gpuQuarantine, so the chart checks the operator version and cluster permissions and grants the controller its RBAC" -}}
{{- end -}}
{{- $enabled := (.Values.config.gpuQuarantine | default dict).enabled -}}
{{- if not (or (kindIs "invalid" $enabled) (kindIs "bool" $enabled)) -}}
{{- fail (printf "config.gpuQuarantine.enabled must be a YAML boolean (true or false), not %q. A quoted string is truthy whatever it says, so the chart refuses it rather than turn quarantine on." (toString $enabled)) -}}
{{- end -}}
{{- if $enabled -}}
{{- if or (include "singleNamespace" .) (include "gpu.clusterPermissionsDisabled" .) -}}
{{- fail "config.gpuQuarantine.enabled needs the operator's cluster permissions: set singleNamespace to false and leave disableClusterPermissions false in config.operator and config.configOverrides.operator" -}}
{{- end -}}
{{- if include "useCommonServiceAccount" . -}}
{{- fail (printf "config.gpuQuarantine.enabled needs the operator on its own service account: the controller may patch any node, and on the shared %s account every workload that runs on it would get that grant. Set commonServiceAccount.enabled to false; each account then needs its own cloud identity binding." (include "common.serviceAccountName" .)) -}}
{{- end -}}
{{- $podSpec := .Values.additionalPodSpec | default dict -}}
{{- if or (hasKey $podSpec "serviceAccountName") (hasKey $podSpec "serviceAccount") -}}
{{- fail "config.gpuQuarantine.enabled cannot be used with a service account in additionalPodSpec: it replaces the operator's account in its pod, so the operator would run without the quarantine grant, and every other Union pod would share that account. An empty name replaces it too, with default. Remove serviceAccountName and serviceAccount from additionalPodSpec." -}}
{{- end -}}
{{- if eq (include "operator.serviceAccountName" .) "default" -}}
{{- fail "config.gpuQuarantine.enabled needs the operator on its own service account, not default: every pod in the namespace that names no account, a Helm test pod for example, runs as default and would get the grant to patch any node. Set operator.serviceAccount.name to another account." -}}
{{- end -}}
{{- $shared := include "dataplane.accountSharers" (dict "ctx" . "account" (include "operator.serviceAccountName" .) "self" "the operator") -}}
{{- if $shared -}}
{{- fail (printf "config.gpuQuarantine.enabled needs the operator on its own service account, but %s as %s. The controller may patch any node, and every workload on that account would get the grant. Give the operator a service account that no other workload uses (operator.serviceAccount.name), or give the other workloads accounts of their own." $shared (include "operator.serviceAccountName" .)) -}}
{{- end -}}
{{- $minimum := include "gpuQuarantine.minOperatorVersion" . -}}
{{- if include "dataplane.unionTagBelow" (dict "ctx" . "minimum" $minimum) -}}
{{- fail (printf "config.gpuQuarantine.enabled needs union operator %s or later: operator %s rejects the gpuQuarantine config section and would not start. Set image.union.tag to a newer release." $minimum (include "dataplane.unionTag" .)) -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{- define "nodeobserver.podLabels" -}}
{{- include "global.podLabels" . }}
{{- include "nodeobserver.labels" . }}
{{- with .Values.nodeobserver.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "nodeobserver.scheduling.topologySpreadConstraints" -}}
{{- with .Values.nodeobserver.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "nodeobserver.scheduling.affinity" -}}
{{- with .Values.nodeobserver.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "nodeobserver.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.nodeobserver.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "nodeobserver.scheduling.nodeName" -}}
{{- with .Values.nodeobserver.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "nodeobserver.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.nodeobserver.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "nodeobserver.scheduling" -}}
{{- if .Values.nodeobserver.topologySpreadConstraints }}
{{- include "nodeobserver.scheduling.topologySpreadConstraints"}}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.nodeobserver.affinity }}
{{- include "nodeobserver.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.nodeobserver.nodeSelector }}
{{- include "nodeobserver.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.nodeobserver.nodeName }}
{{- include "nodeobserver.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.nodeobserver.tolerations }}
{{- include "nodeobserver.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{/*
Create the name of the clusterresources service account
*/}}
{{- define "clusterresourcesync.serviceAccountName" -}}
{{- default "clustersync-system" .Values.clusterresourcesync.serviceAccount.name }}
{{- end }}

{{/*
Rules for the kinds clusterresourcesync.templates and additionalTemplates create,
beyond the chart-owned namespaces, serviceaccounts, resourcequotas and rolebindings,
at the get/create/patch the controller applies with. The resource is the kind's
regular English plural, which is what the API server names every built-in kind
(Endpoints stays as it is, Gateway becomes gateways). A CRD with an irregular
plural needs clusterRoleRules. Secrets and the RBAC
group are never derived, since a cluster-wide get on Secrets reads every Secret in
the cluster; grant those through clusterRoleRules.
*/}}
{{- define "clusterresourcesync.templateRules" -}}
{{- $owned := list "/namespaces" "/serviceaccounts" "/resourcequotas" "/secrets" }}
{{- $byGroup := dict }}
{{- range concat (.Values.clusterresourcesync.templates | default list) (.Values.clusterresourcesync.additionalTemplates | default list) }}
{{- range regexSplit `(?m)^---[ \t]*$` (toString .value) -1 }}
{{- $kind := regexReplaceAll `^kind:[ \t]*` (regexFind `(?m)^kind:[ \t]*\S+` .) "" | trimAll `"'` }}
{{- $apiVersion := regexReplaceAll `^apiVersion:[ \t]*` (regexFind `(?m)^apiVersion:[ \t]*\S+` .) "" | trimAll `"'` }}
{{- if and $kind $apiVersion }}
{{- $group := "" }}
{{- if contains "/" $apiVersion }}{{- $group = first (splitList "/" $apiVersion) }}{{- end }}
{{- $resource := lower $kind }}
{{- if eq $resource "endpoints" }}
{{- else if hasSuffix "s" $resource }}{{- $resource = printf "%ses" $resource }}
{{- else if regexMatch `[^aeiou]y$` $resource }}{{- $resource = printf "%sies" (trimSuffix "y" $resource) }}
{{- else }}{{- $resource = printf "%ss" $resource }}{{- end }}
{{- if not (or (eq $group "rbac.authorization.k8s.io") (has (printf "%s/%s" $group $resource) $owned)) }}
{{- $_ := set $byGroup $group (append (get $byGroup $group | default list) $resource | uniq | sortAlpha) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- range $group := keys $byGroup | sortAlpha }}
- apiGroups: [{{ $group | quote }}]
  resources: [{{ join ", " (get $byGroup $group) }}]
  verbs: [get, create, patch]
{{- end }}
{{- end -}}

{{/*
Returns the complete cluster-resource-sync service account name, using the
common SA when enabled while preserving the historical union- prefix for the
standalone account.
*/}}
{{- define "clusterresourcesync.workloadServiceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
{{- printf "union-%s" (include "clusterresourcesync.serviceAccountName" .) -}}
{{- end -}}
{{- end -}}

{{- define "clusterresourcesync.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.clusterresourcesync.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "clusterresourcesync.selectorLabels" -}}
app.kubernetes.io/name: clusterresourcesync
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "clusterresourcesync.labels" -}}
{{- include "clusterresourcesync.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "clusterresourcesync.podLabels" -}}
{{ include "global.podLabels" . }}
{{ include "clusterresourcesync.labels" . }}
{{- with .Values.clusterresourcesync.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "clusterresourcesync.scheduling.topologySpreadConstraints" -}}
{{- with .Values.clusterresourcesync.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "clusterresourcesync.scheduling.affinity" -}}
{{- with .Values.clusterresourcesync.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "clusterresourcesync.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.clusterresourcesync.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "clusterresourcesync.scheduling.nodeName" -}}
{{- with .Values.clusterresourcesync.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "clusterresourcesync.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.clusterresourcesync.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "clusterresourcesync.scheduling" -}}
{{- if .Values.clusterresourcesync.topologySpreadConstraints }}
{{- include "clusterresourcesync.scheduling.topologySpreadConstraints" . }}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.clusterresourcesync.affinity }}
{{- include "clusterresourcesync.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.clusterresourcesync.nodeSelector }}
{{- include "clusterresourcesync.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.clusterresourcesync.nodeName }}
{{- include "clusterresourcesync.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.clusterresourcesync.tolerations }}
{{- include "clusterresourcesync.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{/*
Create the name of the service account to use
*/}}
{{- define "operator.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
{{- default "operator-system" .Values.operator.serviceAccount.name -}}
{{- end -}}
{{- end }}

{{- define "operator.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.operator.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "operator.selectorLabels" -}}
app.kubernetes.io/name: union-operator
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "operator.labels" -}}
{{- include "operator.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "operator.podLabels" -}}
{{ include "global.podLabels" . }}
{{ include "operator.labels" . }}
{{- with .Values.operator.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "operator.scheduling.topologySpreadConstraints" -}}
{{- with .Values.operator.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "operator.scheduling.affinity" -}}
{{- with .Values.operator.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "operator.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.operator.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "operator.scheduling.nodeName" -}}
{{- with .Values.operator.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "operator.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.operator.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "operator.scheduling" -}}
{{- if .Values.operator.topologySpreadConstraints }}
{{- include "operator.scheduling.topologySpreadConstraints" . }}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.operator.affinity }}
{{- include "operator.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.operator.nodeSelector }}
{{- include "operator.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.operator.nodeName }}
{{- include "operator.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.operator.tolerations }}
{{- include "operator.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{- define "operator.clusterData" -}}
clusterData:
  {{- with .Values.config.operator.clusterData }}
  {{- tpl (toYaml .) $ | nindent 2 }}
  {{- end }}
  {{- with .Values.storage.custom }}
  # -- storageType is only used when syncClusterConfig is enabled. It is intentionally disabled and it should not be used.
  storageType: custom
  customStorageConfig: |
    {{- tpl (toYaml .) $ | nindent 4 }}
  {{- end }}
{{- end -}}

{{/*
Create the name of the service account to use
*/}}
{{- define "proxy.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
{{- default "proxy-system" .Values.proxy.serviceAccount.name -}}
{{- end -}}
{{- end }}

{{- define "proxy.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.proxy.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "proxy.secretsNamespace" -}}
{{- default .Release.Namespace .Values.proxy.secretManager.namespace }}
{{- end }}

{{- define "operator.secretsWatcher.namespaces" -}}
{{- $sw := .Values.config.operator.secretsWatcher -}}
{{- if hasKey $sw "namespaces" -}}
{{- if and $sw.enabled (not $sw.namespaces) (include "singleNamespace" .) -}}
{{- fail "config.operator.secretsWatcher.namespaces is set to an empty list under singleNamespace. The operator reads an empty list as every namespace and lists pods cluster-wide, and singleNamespace grants no cluster-wide pod read, so the operator would exit at startup. List the namespaces to watch, or remove the key to watch the release namespace (and controlplaneNamespace, when set)." -}}
{{- end -}}
{{- tpl (toYaml ($sw.namespaces | default list)) . -}}
{{- else -}}
{{- $ns := list .Release.Namespace -}}
{{- if .Values.controlplaneNamespace -}}
{{- $ns = append $ns .Values.controlplaneNamespace -}}
{{- end -}}
{{- toYaml $ns -}}
{{- end -}}
{{- end }}

{{- define "proxy.selectorLabels" -}}
app.kubernetes.io/name: operator-proxy
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "proxy.labels" -}}
{{- include "proxy.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "proxy.podLabels" -}}
{{ include "global.podLabels" . }}
{{ include "proxy.labels" . }}
{{- with .Values.operator.podLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "kubeStateMetrics.labels" -}}
{{- include "unionai-dataplane.labels" . }}
app.kubernetes.io/component: kube-state-metrics
{{- end }}

{{- define "var.FLYTE_AWS_ENDPOINT" -}}
{{- with .Values.storage.endpoint }}
- FLYTE_AWS_ENDPOINT: {{ toYaml . }}
{{- end }}
{{- end -}}

{{/*
Virtual-hosted requests (https://<bucket>.<endpoint>) for an S3-compatible store that refuses
path-style ones. flyte-sdk reads this; the Go services read disable_force_path_style in the
stow config, which storage.base sets from the same value.
*/}}
{{- define "var.FLYTE_AWS_S3_ADDRESSING_STYLE" -}}
{{- if and (has .Values.storage.provider (list "compat" "oci")) (eq (toString .Values.storage.s3ForcePathStyle) "false") }}
- FLYTE_AWS_S3_ADDRESSING_STYLE: virtual
{{- end }}
{{- end -}}

{{- define "var.FLYTE_AWS_ACCESS_KEY_ID" -}}
{{- if .Values.storage.credentialsSecretRef.name }}
{{- $secret := lookup "v1" "Secret" (.Values.storage.credentialsSecretRef.namespace | default .Release.Namespace) .Values.storage.credentialsSecretRef.name }}
{{- if $secret }}
- FLYTE_AWS_ACCESS_KEY_ID: {{ index $secret.data (.Values.storage.credentialsSecretRef.accessKeyIdKey | default "access_key_id") | b64dec | quote }}
{{- end }}
{{- else }}
{{- with .Values.storage.accessKey }}
- FLYTE_AWS_ACCESS_KEY_ID: {{ toYaml . }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "var.FLYTE_AWS_SECRET_ACCESS_KEY" -}}
{{- if .Values.storage.credentialsSecretRef.name }}
{{- $secret := lookup "v1" "Secret" (.Values.storage.credentialsSecretRef.namespace | default .Release.Namespace) .Values.storage.credentialsSecretRef.name }}
{{- if $secret }}
- FLYTE_AWS_SECRET_ACCESS_KEY: {{ index $secret.data (.Values.storage.credentialsSecretRef.secretKeyKey | default "secret_key") | b64dec | quote }}
{{- end }}
{{- else }}
{{- with .Values.storage.secretKey }}
- FLYTE_AWS_SECRET_ACCESS_KEY: {{ toYaml . }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "k8s.plugins.defaultEnvVariables" -}}
plugins:
  k8s:
    default-env-vars:
      {{- if and ($.Values.storage.injectPodEnvVars) (eq $.Values.storage.authType "accesskey") }}
      {{ include "var.FLYTE_AWS_ENDPOINT" . | indent 6 }}
      {{ include "var.FLYTE_AWS_S3_ADDRESSING_STYLE" . | indent 6 }}
      {{ include "var.FLYTE_AWS_ACCESS_KEY_ID" . | indent 6 }}
      {{ include "var.FLYTE_AWS_SECRET_ACCESS_KEY" . | indent 6 }}
      {{- end }}
      {{- range $k, $v := .Values.additionalPodEnvVars }}
      - {{ $k }}: {{ $v | quote }}
      {{- end }}
      {{- if not (dig "enabled" true (.Values.telemetry | default dict)) }}
      - DO_NOT_TRACK: "1"
      {{- end }}
      {{- $configDevEnvVars := index .Values.config.k8s.plugins.k8s "default-env-vars" }}
      {{- range $kk, $vv := $configDevEnvVars }}
      {{- range $k, $v := $vv }}
      - {{ $k }}: {{ $v | quote }}
      {{- end }}
      {{- end }}
{{- end -}}

{{/*
Set the default environment variables for the k8s plugin.  If access
key authentication is used, the appropriate environment variables to
access the storage is injected.
*/}}
{{- define "k8s.plugins" -}}
{{- $envVarsRendered := tpl (include "k8s.plugins.defaultEnvVariables" .) $ }}
{{- $plugins := $envVarsRendered | fromYaml }}
{{- $_ := merge $plugins .Values.config.k8s }}
{{- with $plugins }}
{{- (toYaml .) }}
{{- end }}
{{- end -}}

{{- define "prometheus.service.name" -}}
union-operator-prometheus
{{- end -}}

{{- /* Prometheus serves every route, its health check too, under prometheus.server.prefixURL. */ -}}
{{- define "prometheus.health.url" -}}
http://{{ include "prometheus.service.name" . }}:80{{ trimSuffix "/" (dig "server" "prefixURL" "" (.Values.prometheus | default dict)) }}/-/healthy
{{- end -}}

{{- define "prometheus.service.url" -}}
http://{{ include "prometheus.service.name" . }}:80
{{- end -}}

{{- define "propeller.health.url" -}}
http://flytepropeller:10254
{{- end -}}

{{- define "proxy.health.url" -}}
http://{{ include "union-operator.fullname" . }}-proxy:10254
{{- end -}}

{{- define "leaseworker.health.url" -}}
http://{{ include "union-operator.fullname" . }}-leaseworker:10254
{{- end -}}

{{- define "proxy.service.url" -}}
http://{{ include "union-operator.fullname" . }}-proxy:8080
{{- end -}}

{{- define "proxy.scheduling.topologySpreadConstraints" -}}
{{- with .Values.proxy.topologySpreadConstraints }}
topologySpreadConstraints:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "proxy.scheduling.affinity" -}}
{{- with .Values.proxy.affinity }}
affinity:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "proxy.scheduling.nodeSelector" -}}
{{- with (merge (dict) (.Values.proxy.nodeSelector | default dict) (.Values.scheduling.nodeSelector | default dict)) }}
nodeSelector:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "proxy.scheduling.nodeName" -}}
{{- with .Values.proxy.nodeName }}
nodeName: {{ toYaml . }}
{{- end }}
{{- end }}

{{- define "proxy.scheduling.tolerations" -}}
{{- with (concat (.Values.scheduling.tolerations | default list) (.Values.proxy.tolerations | default list)) }}
tolerations:
{{ toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "proxy.scheduling" -}}
{{- if .Values.proxy.topologySpreadConstraints }}
{{- include "proxy.scheduling.topologySpreadConstraints" . }}
{{- else }}
{{- include "global.scheduling.topologySpreadConstraints" . }}
{{- end }}
{{- if .Values.proxy.affinity }}
{{- include "proxy.scheduling.affinity" . }}
{{- else }}
{{- include "global.scheduling.affinity" . }}
{{- end }}
{{- if .Values.proxy.nodeSelector }}
{{- include "proxy.scheduling.nodeSelector" . }}
{{- else }}
{{- include "global.scheduling.nodeSelector" . }}
{{- end }}
{{- if .Values.proxy.nodeName }}
{{- include "proxy.scheduling.nodeName" . }}
{{- else }}
{{- include "global.scheduling.nodeName" . }}
{{- end }}
{{- if .Values.proxy.tolerations }}
{{- include "proxy.scheduling.tolerations" . }}
{{- else }}
{{- include "global.scheduling.tolerations" . }}
{{- end }}
{{- end -}}

{{- define "knative.proxy.service.url" -}}
http://kourier-internal
{{- end -}}

{{/*
Global pod annotations
*/}}
{{- define "global.podAnnotations" -}}
{{- with .Values.additionalPodAnnotations }}
{{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
Global pod labels
*/}}
{{- define "global.podLabels" -}}
{{- with .Values.additionalPodLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/*
Additional pod environment variables
*/}}
{{- define "global.podEnvVars.additionalPodEnvVars" -}}
{{- range $k, $v := .Values.additionalPodEnvVars }}
- name: {{ $k }}
  value: {{ $v | quote }}
{{- end }}
{{- end -}}

{{/*
Global pod environment variables
*/}}
{{- define "global.podEnvVars" -}}
- name: POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: POD_NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: GOMEMLIMIT
  valueFrom:
    resourceFieldRef:
      divisor: 1
      resource: limits.memory
- name: GOMAXPROCS
  valueFrom:
    resourceFieldRef:
      divisor: 1
      resource: limits.cpu
- name: CLUSTER_NAME
  valueFrom:
    secretKeyRef:
      name: operator-cluster-name
      key: cluster_name
- name: DEPLOYMENT_NAME
  value: operator
- name: PROXY_SERVICE_URL
  value: {{ include "proxy.service.url" . }}
- name: PROMETHEUS_SERVICE_URL
  value: {{ include "prometheus.service.url" . }}
- name: KNATIVE_PROXY_SERVICE_URL
  value: {{ include "knative.proxy.service.url" . }}
{{- include "global.podEnvVars.additionalPodEnvVars" . }}
{{- end -}}

{{- define "global.scheduling.topologySpreadConstraints" -}}
{{- with .Values.scheduling.topologySpreadConstraints }}
topologySpreadConstraints
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "global.scheduling.affinity" -}}
{{- with .Values.scheduling.affinity }}
affinity:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "global.scheduling.nodeSelector" -}}
{{- with .Values.scheduling.nodeSelector }}
nodeSelector:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "global.scheduling.tolerations" -}}
{{- with .Values.scheduling.tolerations }}
tolerations:
{{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "global.scheduling.nodeName" -}}
{{- with .Values.scheduling.nodeName }}
nodeName: {{- toYaml . }}
{{- end }}
{{- end -}}

{{/*
Global service account annotations
*/}}
{{- define "global.serviceAccountAnnotations" -}}
{{- with .Values.additionalServiceAccountAnnotations }}
{{- tpl (toYaml .) $ }}
{{- end }}
{{- end -}}

{{/*
Render RBAC that grants one service account use of an OpenShift SCC.
*/}}
{{- define "openshift.sccRbac" -}}
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: {{ .name }}
  namespace: {{ .root.Release.Namespace }}
  labels:
    {{- .labels | nindent 4 }}
rules:
  - apiGroups:
      - security.openshift.io
    resources:
      - securitycontextconstraints
    resourceNames:
      - {{ .name }}
    verbs:
      - use
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: {{ .name }}
  namespace: {{ .root.Release.Namespace }}
  labels:
    {{- .labels | nindent 4 }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: {{ .name }}
subjects:
  - kind: ServiceAccount
    name: {{ .serviceAccountName }}
    namespace: {{ .root.Release.Namespace }}
{{- end -}}

{{/*
Name of the fluentbit configMap
*/}}
{{- define "fluentbit.configMapName" -}}
{{- .Values.fluentbit.existingConfigMap }}
{{- end }}

{{- define "fluentbit.labels" -}}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "fluentbit.customParsers" -}}
[PARSER]
    Name docker_no_time
    Format json
    Time_Keep Off
    Time_Key time
    Time_Format %Y-%m-%dT%H:%M:%S.%L
{{- with .Values.fluentbit.extraParsers }}
{{ . }}
{{- end }}
{{- end }}

{{- define "fluentbit.service" -}}
[SERVICE]
    Parsers_File /fluent-bit/etc/parsers.conf
    Parsers_File /fluent-bit/etc/conf/custom_parsers.conf
    HTTP_Server On
    HTTP_Listen 0.0.0.0
    Health_Check On
{{- end }}

{{- define "fluentbit.inputs" -}}
[INPUT]
    Name                tail
    Tag                 namespace-<namespace_name>.pod-<pod_name>.cont-<container_name>
    Tag_Regex           (?<pod_name>[a-z0-9](?:[-a-z0-9]*[a-z0-9])?(?:\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*)_(?<namespace_name>[^_]+)_(?<container_name>.+)-
    Path                /var/log/containers/*.log
    DB                  {{ .Values.fluentbit.tailDBPath }}
    multiline.parser    docker, cri
    Mem_Buf_Limit       5MB
    Skip_Long_Lines     On
    Refresh_Interval    10
{{- end }}

{{- define "fluentbit.filters" -}}
{{- with .Values.fluentbit.additionalFilters }}
{{ . }}
{{- end }}
{{- end }}

{{- define "fluentbit.outputs" -}}
{{- if eq .Values.config.proxy.persistedLogs.sourceType "ObjectStore" }}
{{/* azure uses a different output plugin*/}}
{{- if and (hasKey .Values.storage "custom") (hasKey .Values.storage.custom "stow") (eq .Values.storage.custom.stow.kind "azure") }}
[OUTPUT]
    name                  azure_blob
    match                 *
{{- with .Values.storage.custom.stow.config.account }}
    account_name {{ tpl . $ }}
{{- end }}
    auth_type             key
{{/* fluent-bit's azure_blob output only supports key/sas auth (no workload
     identity), so it needs its own shared key independent of the dataplane's
     stow storage config. Prefer a dedicated fluentbit.azureBlobSharedKey (which
     may be a ${ENV} placeholder expanded by fluent-bit at runtime); fall back
     to the stow config key for backward compatibility. */}}
{{- $fbSharedKey := .Values.storage.custom.stow.config.key }}
{{- if .Values.fluentbit.azureBlobSharedKey }}
{{- $fbSharedKey = .Values.fluentbit.azureBlobSharedKey }}
{{- end }}
{{- with $fbSharedKey }}
    shared_key {{ tpl . $ }}
{{- end }}
    path                  {{ .Values.config.proxy.persistedLogs.objectStore.prefix }}
    container_name        {{ .Values.storage.custom.container }}
{{/* Default to block blobs: append blobs cap at 50,000 blocks per blob, which
     long-lived pods exhaust (409 BlockCountExceedsLimit). Block blobs commit
     far fewer, larger blocks. Override via fluentbit.azureBlobType if needed. */}}
    blob_type             {{ .Values.fluentbit.azureBlobType | default "blockblob" }}
    tls                   on
{{- else }}
[OUTPUT]
    Name s3
    Match *
    upload_timeout 1m
    s3_key_format /{{ .Values.config.proxy.persistedLogs.objectStore.prefix }}/$TAG
    static_file_path true
    json_date_key false
{{- with .Values.storage.region }}
    region {{ tpl . $ }}
{{- end }}
{{- with .Values.storage.bucketName }}
    bucket {{ tpl . $ }}
{{- end }}
{{- with .Values.storage.endpoint }}
    endpoint {{ tpl . $ }}
{{- end }}
{{- end }}
{{- end }}
{{- with .Values.fluentbit.additionalOutputs }}
{{ . }}
{{- end }}
{{- end }}

{{/*
Create a full name prefix for serving resources
*/}}
{{- define "serving.fullname" -}}
{{- $name := include "union-operator.fullname" . }}
{{- printf "%s-serving" $name }}
{{- end }}

{{/*
App serving toggle. Precedence: apps.enabled > serving.enabled (deprecated) > true.
Both default to null so an explicit setting is distinguishable from the default;
`kindIs "invalid"` is the Helm idiom for "is nil" (hasKey won't do — the keys are
present in values.yaml, just null).
Emits "true"/"" rather than "true"/"false" so callers can write
`if include "apps.enabled" .` — the literal string "false" is truthy.
*/}}
{{- define "apps.enabled" -}}
{{- $apps := .Values.apps | default dict -}}
{{- $serving := .Values.serving | default dict -}}
{{- if not (kindIs "invalid" $apps.enabled) -}}
{{- if $apps.enabled -}}true{{- end -}}
{{- else if not (kindIs "invalid" $serving.enabled) -}}
{{- if $serving.enabled -}}true{{- end -}}
{{- else -}}
true
{{- end -}}
{{- end -}}

{{/*
Name of the serving-envoy-bootstrap ConfigMap
*/}}
{{- define "serving.envoyBootstrapConfigMapName" -}}
{{- include "serving.fullname" . }}-envoy-bootstrap
{{- end }}

{{- define "serving.selectorLabels" -}}
app.kubernetes.io/name: serving
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "serving.labels" -}}
{{ include "unionai-dataplane.labels" . }}
app.kubernetes.io/component: serving
{{- end -}}

{{- define "serving.kourierGateway.openShiftSccName" -}}
{{- default (printf "%s-kourier-gateway" (include "serving.fullname" .)) .Values.serving.openShift.kourierGatewayScc.name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "3scale-kourier-gateway.selectorLabels" -}}
app.kubernetes.io/name: 3scale-kourier-gateway
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "3scale-kourier-gateway.labels" -}}
{{ include "unionai-dataplane.labels" . }}
app.kubernetes.io/component: 3scale-kourier-gateway
{{- end -}}

# Image Builder helpers

{{/*
The name of the buildkit deployment, service, etc
*/}}
{{- define "imagebuilder.buildkit.fullname" -}}
{{- if .Values.imageBuilder.buildkit.fullnameOverride }}
{{- .Values.imageBuilder.buildkit.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" (include "union-operator.fullname" .) "buildkit" | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "imagebuilder.buildkit.selectorLabels" -}}
app.kubernetes.io/name: imagebuilder-buildkit
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "imagebuilder.buildkit.labels" -}}
{{- include "imagebuilder.buildkit.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
The operator's proxy configuration (config.proxy). When the image lookup authenticates
with "basic", its credentials come from imageBuilder.basicAuth, unless
config.proxy.imageBuilderConfig.basicAuth is set. Without credentials the operator
rejects a "basic" lookup at startup. The registry host is left for the operator to
take from the repository it probes.
*/}}
{{- define "operator.proxyConfig" -}}
{{- with .Values.config.proxy -}}
{{- $proxy := deepCopy . -}}
{{- $lookup := $proxy.imageBuilderConfig | default dict -}}
{{- $type := tpl ($lookup.authenticationType | default "" | toString) $ -}}
{{- if and (eq $type "basic") (not (hasKey $lookup "basicAuth")) -}}
{{- $configured := $.Values.imageBuilder.basicAuth | default dict -}}
{{- $basicAuth := dict "username" ($configured.username | default "") -}}
{{- with $configured.passwordSecretName -}}
{{- $_ := set $basicAuth "passwordSecretName" . -}}
{{- end -}}
{{- with $configured.passwordPlainText -}}
{{- $_ := set $basicAuth "passwordPlainText" . -}}
{{- end -}}
{{- $_ := set $lookup "basicAuth" $basicAuth -}}
{{- $_ := set $proxy "imageBuilderConfig" $lookup -}}
{{- end -}}
{{- toYaml $proxy -}}
{{- end -}}
{{- end -}}

{{/*
Check if Depot should be enabled for image building.
True when imageBuilder is enabled, buildkit is not, and no custom buildkitUri is set.
*/}}
{{- define "operator.enableDepot" -}}
{{- if and .Values.imageBuilder.enabled (not .Values.imageBuilder.buildkit.enabled) (not .Values.imageBuilder.buildkitUri) -}}true{{- end -}}
{{- end -}}

{{/*
Check if both imageBuilder and imageBuilder.buildkit are enabled
*/}}
{{- define "imagebuilder.buildkit.enabled" -}}
{{- if and .Values.imageBuilder.enabled .Values.imageBuilder.buildkit.enabled }}
{{- true }}
{{- else }}
{{- end }}
{{- end }}

{{/*
The URI to connect to buildkit
*/}}
{{- define "imagebuilder.buildkit.uri" -}}
{{- if .Values.imageBuilder.buildkitUri -}}
{{- .Values.imageBuilder.buildkitUri -}}
{{- else -}}
tcp://{{ include "imagebuilder.buildkit.fullname" . }}.{{ .Release.Namespace }}.svc.cluster.local:{{ .Values.imageBuilder.buildkit.service.port }}
{{- end -}}
{{- end -}}

{{/*
Generate the buildkit image name with smart rootless suffixing.
Appends "-rootless" to the tag when rootless mode is enabled, unless the tag already contains "rootless".
*/}}
{{- define "imagebuilder.buildkit.image" -}}
{{- $repo := tpl .Values.imageBuilder.buildkit.image.repository . -}}
{{- $tag := .Values.imageBuilder.buildkit.image.tag -}}
{{- $nydus := .Values.imageBuilder.buildkit.nydus | default dict -}}
{{- if or $nydus.enabled .Values.imageBuilder.enableImageOptimization -}}
  {{- $repo = tpl $nydus.image.repository . -}}
  {{- $tag = $nydus.image.tag | default .Chart.AppVersion -}}
{{- end -}}
{{- $rootless := .Values.imageBuilder.buildkit.rootless -}}
{{- $suffix := "" -}}
{{- if and $rootless (not (hasSuffix "-rootless" $tag)) (ne $tag "rootless") -}}
  {{- $suffix = "-rootless" -}}
{{- end -}}
{{- printf "%s:%s%s" $repo $tag $suffix -}}
{{- end -}}

{{/*
The mirror serving an upstream registry, or the upstream itself when the
cluster has no mirror for it (global.imageMirrors is upstream host => mirror
prefix). docker.io also takes a mirror keyed registry-1.docker.io, as the
webhook rules below do. Call it with the chart context and the upstream host:

  repository: '{{ include "dataplane.mirror" (dict "root" . "upstream" "public.ecr.aws") }}/aws-cli/aws-cli'

Values that name an image run through tpl at their call sites, so this
resolves wherever the value is rendered.
*/}}
{{- define "dataplane.mirror" -}}
{{- $mirrors := (.root.Values.global | default dict).imageMirrors | default dict -}}
{{- $mirror := index $mirrors .upstream -}}
{{- if eq .upstream "docker.io" -}}
{{- $mirror = $mirror | default (index $mirrors "registry-1.docker.io") -}}
{{- end -}}
{{ $mirror | default .upstream }}
{{- end }}

{{/*
Where Union's own images (public.ecr.aws/unionai/<image>) are pulled from, as a
prefix to put "/<image>" after. A cluster with a us-docker.pkg.dev mirror pulls
Union's public Artifact Registry copy (us-docker.pkg.dev/union-public-images/unionai)
through it; any other cluster pulls from ECR Public, through its ECR Public
mirror if it has one.

  repository: '{{ include "dataplane.unionImages" (dict "root" .) }}/unionoperator'
*/}}
{{- define "dataplane.unionImages" -}}
{{- $mirrors := (.root.Values.global | default dict).imageMirrors | default dict -}}
{{- with index $mirrors "us-docker.pkg.dev" -}}
{{ . }}/union-public-images/unionai
{{- else -}}
{{ index $mirrors "public.ecr.aws" | default "public.ecr.aws" }}/unionai
{{- end -}}
{{- end }}

{{- /*
Managed-image webhook rules that pull task-pod images through the dataplane's
image mirror. Takes a dict:
  mirrors: global.imageMirrors, upstream host => mirror prefix
  paths:   flytepropellerwebhook.imageMirrorPaths, upstream host => namespaces to rewrite
Returns the rules as a YAML list, empty when there are no mirrors.

One rule per namespace whose upstream has a mirror; "*" rewrites the whole
registry. docker.io also matches registry-1.docker.io, and takes a mirror keyed
by either. Plus the Flyte v2 default task image when there is a ghcr.io mirror:
default-image resolution points it at the per-org orgs/<org>/flyte repository,
which nothing seeds and the 30-day cleanup empties, so an SDK version whose
image has aged out pulls a 404. Its source, ghcr.io/flyteorg/flyte, always has
it.

The mutator applies rules in order, so callers append these after the
configured ones: a configured rule that rewrites to an upstream is then routed
through the mirror as well.
*/}}
{{- define "dataplane.webhook.imageMirrorRules" -}}
{{- $mirrors := .mirrors | default dict }}
{{- $rules := list }}
{{- range $upstream, $namespaces := .paths | default dict }}
{{- $host := regexQuoteMeta $upstream }}
{{- $mirror := index $mirrors $upstream }}
{{- if eq $upstream "docker.io" }}
{{- $host = `(?:registry-1\.)?docker\.io` }}
{{- $mirror = $mirror | default (index $mirrors "registry-1.docker.io") }}
{{- end }}
{{- if $mirror }}
{{- range $namespace := $namespaces }}
{{- $path := ternary "(.+)" (printf "(%s/.+)" (regexQuoteMeta $namespace)) (eq $namespace "*") }}
{{- $rules = append $rules (dict "regex" (printf "^%s/%s$" $host $path) "replacementPattern" (printf "%s/$1" $mirror)) }}
{{- end }}
{{- end }}
{{- end }}
{{- with index $mirrors "ghcr.io" }}
{{- $rules = append $rules (dict "regex" `^.+/orgs/[^/]+/flyte:(py[0-9]+\.[0-9]+-v.+)$` "replacementPattern" (printf "%s/flyteorg/flyte:$1" .)) }}
{{- end }}
{{- toYaml $rules }}
{{- end }}

{{- /*
This chart's image-mirror rules for task pods, as a YAML list: empty without
global.imageMirrors, or when flytepropellerwebhook.webhook.webhooks.managedImage.enabled
is explicitly false.
*/}}
{{- define "dataplane.webhook.mirrorRules" -}}
{{- $managed := .Values.flytepropellerwebhook.webhook.webhooks.managedImage }}
{{- if and (hasKey $managed "enabled") (not $managed.enabled) }}
{{- toYaml list }}
{{- else }}
{{- include "dataplane.webhook.imageMirrorRules" (dict "mirrors" (.Values.global | default dict).imageMirrors "paths" .Values.flytepropellerwebhook.imageMirrorPaths) }}
{{- end }}
{{- end }}

{{- /*
Whether the chart-managed MutatingWebhookConfiguration registers the
managed-image path: managedImage.enabled when it is set, otherwise whenever
there are image-mirror rules for it to apply. "true" or empty.
*/}}
{{- define "dataplane.webhook.managedImageRegistered" -}}
{{- $managed := .Values.flytepropellerwebhook.webhook.webhooks.managedImage }}
{{- if hasKey $managed "enabled" }}
{{- if $managed.enabled }}true{{ end }}
{{- else if include "dataplane.webhook.mirrorRules" . | fromYamlArray }}true
{{- end }}
{{- end }}

{{- /*
The pod webhook's config with the image-mirror rules appended to
webhook.images.images (after the configured rules) and the managed-image
mutator enabled, when global.imageMirrors yields any. Takes a dict:
  root:    the chart context
  webhook: a copy of config.core.webhook, changed in place
*/}}
{{- define "dataplane.webhook.withImageMirrorRules" -}}
{{- $webhook := .webhook }}
{{- $rules := include "dataplane.webhook.mirrorRules" .root | fromYamlArray }}
{{- if $rules }}
{{- $images := $webhook.images | default dict }}
{{- $_ := set $images "enabled" true }}
{{- $_ := set $images "images" (concat ($images.images | default list) $rules) }}
{{- $_ := set $webhook "images" $images }}
{{- end }}
{{- end }}

{{- define "ingress.serving.host" -}}
{{- if .Values.ingress.serving.hostOverride }}
{{- tpl .Values.ingress.serving.hostOverride . | quote }}
{{- else }}
{{- $host := tpl (default "" .Values.ingress.host) . -}}
{{- if not $host }}{{- $host = include "dataplane.cp.host" . -}}{{- end }}
{{- printf "*.apps.%s" $host | quote }}
{{- end }}
{{- end -}}

{{- define "ingress.dataproxy.host" -}}
{{- if .Values.ingress.dataproxy.hostOverride }}
{{- .Values.ingress.dataproxy.hostOverride | quote }}
{{- else }}
{{- .Values.ingress.host -}}
{{- end }}
{{- end -}}

{{/*
TODO: Make these consistent with label sets in other components.
Added complexity here is necessary to support extra pod labels while maintaining the existing chart behavior.
*/}}
{{- define "leaseworker.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.leaseworker.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "leaseworker.selectorLabels" -}}
{{- if and .Values.leaseworker.selector .Values.leaseworker.selector.matchLabels -}}
{{- .Values.leaseworker.selector.matchLabels | toYaml }}
{{- else -}}
app: leaseworker
{{- end -}}
{{- end -}}

{{- define "leaseworker.labels" -}}
{{- include "leaseworker.selectorLabels" . }}
{{- end -}}

{{- define "leaseworker.podLabels" -}}
{{ include "global.podLabels" . }}
{{ $labels := include "leaseworker.labels" . | fromYaml -}}
{{- $podLabels := .Values.leaseworker.podLabels | default dict -}}
{{- tpl (mustMergeOverwrite $podLabels $labels | toYaml) . }}
{{- end -}}

{{/*
Webhook certificate helpers
*/}}

{{/*
Get the webhook service name
*/}}
{{- define "flytepropellerwebhook.serviceName" -}}
union-pod-webhook
{{- end -}}

{{- define "flytepropellerwebhook.registeredConfigName" -}}
{{- if .Values.flytepropeller.enabled -}}
{{- $webhook := (.Values.config.core | default dict).webhook | default dict -}}
{{- tpl (dig "serviceName" "flyte-pod-webhook" $webhook | toString) . -}}
{{- else -}}
{{- include "flytepropellerwebhook.serviceName" . -}}
{{- end -}}
{{- end -}}

{{/*
Get the webhook secret name
*/}}
{{- define "flytepropellerwebhook.secretName" -}}
union-pod-webhook
{{- end -}}

{{- define "flytepropellerwebhook.initCertsSecretName" -}}
{{- if .Values.flytepropeller.enabled -}}
{{- tpl (dig "secretName" "flyte-pod-webhook" (.Values.config.core.webhook | default dict) | toString) . -}}
{{- else -}}
{{- include "flytepropellerwebhook.secretName" . -}}
{{- end -}}
{{- end -}}

{{/*
Get the webhook service DNS names for certificate generation
*/}}
{{- define "flytepropellerwebhook.certDnsNames" -}}
{{- $serviceName := include "flytepropellerwebhook.serviceName" . -}}
{{- $namespace := .Release.Namespace -}}
- {{ $serviceName }}
- {{ $serviceName }}.{{ $namespace }}
- {{ $serviceName }}.{{ $namespace }}.svc
- {{ $serviceName }}.{{ $namespace }}.svc.cluster.local
{{- end -}}

{{/*
Check if cert-manager CRDs are available in the cluster.
Uses lookup to detect cert-manager, with fallback for template-only environments.
Returns "true" if cert-manager is available, empty string otherwise.
*/}}
{{- define "flytepropellerwebhook.certManagerAvailable" -}}
{{- if .Values.flytepropellerwebhook.certificate.certManager.issuerRef -}}
{{- /* User explicitly configured cert-manager issuer, assume it's available */ -}}
true
{{- else if .Capabilities.APIVersions.Has "cert-manager.io/v1" -}}
{{- /* cert-manager CRDs are registered */ -}}
true
{{- else -}}
{{- /* Try lookup as last resort - this works during helm install but not helm template */ -}}
{{- $crd := lookup "apiextensions.k8s.io/v1" "CustomResourceDefinition" "" "certificates.cert-manager.io" -}}
{{- if $crd -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Determine if we should use cert-manager based on configuration and availability.
For Flux/ArgoCD compatibility, when provider is "certManager", we trust the user's configuration.
*/}}
{{- define "flytepropellerwebhook.useCertManager" -}}
{{- if eq .Values.flytepropellerwebhook.certificate.provider "certManager" -}}
true
{{- end -}}
{{- end -}}

{{/*
Generate self-signed CA and server certificates for the webhook.
This uses Helm's genCA and genSignedCert functions.
The certificates are cached in a lookup to ensure consistency across template renders.
*/}}
{{- define "flytepropellerwebhook.generateCerts" -}}
{{- $serviceName := include "flytepropellerwebhook.serviceName" . -}}
{{- $namespace := .Release.Namespace -}}
{{- $secretName := include "flytepropellerwebhook.secretName" . -}}
{{- /* Check if secret already exists to maintain certificate stability */ -}}
{{- $existingSecret := lookup "v1" "Secret" $namespace $secretName -}}
{{- if and $existingSecret $existingSecret.data (index $existingSecret.data "ca.crt") -}}
{{- /* Reuse existing certificates (new key names) */ -}}
caCert: {{ index $existingSecret.data "ca.crt" }}
serverCert: {{ index $existingSecret.data "tls.crt" }}
serverKey: {{ index $existingSecret.data "tls.key" }}
{{- else if and $existingSecret $existingSecret.data (index $existingSecret.data "ca-cert.pem") -}}
{{- /* Reuse existing certificates (old key names - for backward compatibility) */ -}}
caCert: {{ index $existingSecret.data "ca-cert.pem" }}
serverCert: {{ index $existingSecret.data "server-cert.pem" }}
serverKey: {{ index $existingSecret.data "server-key.pem" }}
{{- else -}}
{{- /* Generate new certificates */ -}}
{{- $dnsNames := list $serviceName (printf "%s.%s" $serviceName $namespace) (printf "%s.%s.svc" $serviceName $namespace) (printf "%s.%s.svc.cluster.local" $serviceName $namespace) -}}
{{- $ca := genCA (printf "%s.%s.svc" $serviceName $namespace) 3650 -}}
{{- $cert := genSignedCert (printf "%s.%s.svc" $serviceName $namespace) nil $dnsNames 365 $ca -}}
caCert: {{ $ca.Cert | b64enc }}
serverCert: {{ $cert.Cert | b64enc }}
serverKey: {{ $cert.Key | b64enc }}
{{- end -}}
{{- end -}}

{{/*
Get the CA bundle for the webhook configuration.
This returns the base64-encoded CA certificate based on the certificate provider.
*/}}
{{- define "flytepropellerwebhook.caBundle" -}}
{{- if eq .Values.flytepropellerwebhook.certificate.provider "external" -}}
{{- .Values.flytepropellerwebhook.certificate.external.caCert -}}
{{- else if eq .Values.flytepropellerwebhook.certificate.provider "helm" -}}
{{- $certs := include "flytepropellerwebhook.generateCerts" . | fromYaml -}}
{{- $certs.caCert -}}
{{- else if eq .Values.flytepropellerwebhook.certificate.provider "certManager" -}}
{{- /* For cert-manager, caBundle is injected by cert-manager's cainjector */ -}}
{{- /* Return empty to signal that cainjector should handle it */ -}}
{{- end -}}
{{- end -}}
{{- define "useCommonServiceAccount" -}}
{{- if .Values.commonServiceAccount.enabled -}}true{{- end -}}
{{- end -}}

{{/*
Returns the common service account name.
*/}}
{{- define "common.serviceAccountName" -}}
{{- .Values.commonServiceAccount.name | default "union-system" -}}
{{- end -}}

{{/*
Returns the leaseworker service account name, using the common SA when enabled.
*/}}
{{- define "leaseworker.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
leaseworker
{{- end -}}
{{- end -}}

{{/*
Returns the webhook service account name, using the common SA when enabled.
*/}}
{{- define "webhook.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
union-webhook-system
{{- end -}}
{{- end -}}

{{/*
Returns the legacy webhook cleanup Job service account name, using the common SA when enabled.
*/}}
{{- define "webhook.cleanupServiceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
flyte-webhook-cleanup
{{- end -}}
{{- end -}}

{{/*
The service account the Prometheus server subchart runs as. templates/prometheus/rbac.yaml
binds it, and the quarantine guard compares it with the operator's account.
*/}}
{{- define "prometheus.serverServiceAccountName" -}}
{{- $prom := .Values.prometheus -}}
{{- default ($prom.server.fullnameOverride | trunc 63 | trimSuffix "-") ((($prom.serviceAccounts).server).name) -}}
{{- end -}}

{{/*
prometheus.extraScrapeConfigs, templated, with the GPU fault handling parts added to its
jobs. They are added here rather than written in the value, so a value from an older
chart (helm upgrade --reuse-values) or your own keeps them. Each keep rule on __name__
of the kube-state-metrics job also keeps every series the GPU alerts and the dashboard
read, so a chain of rules keeps them too, and other series stay as filtered. A keep rule
without a regex keeps all series, so it stays as written.
With the watcher, a union-gpufaultwatcher job scrapes the agent pods directly, since one
Endpoints object lists at most 1000. Its name is not gpufaultwatcher, the name of the
older chart's job, which scraped a Service the chart no longer renders and which
--reuse-values may keep. With quarantine, the union-services job gives the operator's
quarantine series without a namespace the release namespace, the only one it discovers.
Without either, the value renders as written.
*/}}
{{- define "prometheus.extraScrapeConfigs" -}}
{{- $configs := tpl (.Values.prometheus.extraScrapeConfigs | default "") . -}}
{{- $watcher := include "gpuFaultWatcher.enabled" . -}}
{{- $quarantine := include "gpuQuarantine.enabled" . -}}
{{- if or $watcher $quarantine -}}
{{- $jobs := fromYamlArray $configs -}}
{{- /* Every kube-state-metrics series the GPU alerts and the dashboard read. */ -}}
{{- $keep := list "kube_node_status_condition" "kube_node_info" -}}
{{- if $quarantine -}}
{{- $keep = append $keep "kube_node_spec_taint" -}}
{{- end -}}
{{- if $watcher -}}
{{- $keep = concat $keep (list "kube_node_created" "kube_pod_info" "kube_pod_created" "kube_pod_deletion_timestamp" "kube_pod_status_phase" "kube_pod_status_ready" "kube_daemonset_status_number_unavailable" "kube_daemonset_status_desired_number_scheduled" "kube_daemonset_status_current_number_scheduled" "kube_daemonset_status_number_ready") -}}
{{- end -}}
{{- if not (kindIs "map" (first $jobs | default dict)) -}}
{{- fail (printf "prometheus.extraScrapeConfigs is not a YAML list of scrape jobs, so the chart cannot add the GPU fault handling scrape settings: %v" (first $jobs)) -}}
{{- end -}}
{{- $names := list -}}
{{- range $job := $jobs -}}
{{- $names = append $names (toString $job.job_name) -}}
{{- if eq (toString $job.job_name) "kube-state-metrics" -}}
{{- range $rule := $job.metric_relabel_configs | default list -}}
{{- if and (eq (lower (toString $rule.action)) "keep") (eq (toJson $rule.source_labels) "[\"__name__\"]") (hasKey $rule "regex") -}}
{{- $regex := toString $rule.regex -}}
{{- range $name := $keep -}}
{{- if not (regexMatch (printf "^(?:%s)$" $regex) $name) -}}
{{- $regex = printf "%s|%s" $regex $name -}}
{{- end -}}
{{- end -}}
{{- $_ := set $rule "regex" $regex -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and $quarantine (eq (toString $job.job_name) "union-services") -}}
{{- $relabel := dict "source_labels" (list "__name__" "namespace") "regex" "union_gpuquarantine_.+;" "target_label" "namespace" "replacement" $.Release.Namespace -}}
{{- $_ := set $job "metric_relabel_configs" (append ($job.metric_relabel_configs | default list) $relabel) -}}
{{- end -}}
{{- end -}}
{{- if and $watcher (not (has "union-gpufaultwatcher" $names)) -}}
{{- $jobs = append $jobs (fromYaml (include "prometheus.gpuFaultWatcherJob" .)) -}}
{{- end -}}
{{- if $jobs -}}
{{- toYaml $jobs -}}
{{- end -}}
{{- else -}}
{{- $configs -}}
{{- end -}}
{{- end -}}

{{/*
The watcher's scrape job. It mirrors the union-gpufaultwatcher PodMonitor: the node the
watcher runs on becomes the node label, and honor_labels keeps the faulting pod's
namespace and pod on union_gpufaultwatcher_pod_faults_total.
*/}}
{{- define "prometheus.gpuFaultWatcherJob" -}}
job_name: union-gpufaultwatcher
metrics_path: /metrics
scrape_interval: 1m
honor_labels: true
kubernetes_sd_configs:
  - role: pod
    namespaces:
      own_namespace: true
    selectors:
      - role: pod
        label: {{ printf "app.kubernetes.io/name=union-node-agent,app.kubernetes.io/instance=%s" .Release.Name | quote }}
relabel_configs:
  - source_labels: [__meta_kubernetes_pod_container_port_name]
    regex: gpu-metrics
    action: keep
  - source_labels: [__meta_kubernetes_namespace]
    target_label: namespace
  - source_labels: [__meta_kubernetes_pod_node_name]
    target_label: node
{{- end -}}

{{/*
The kube-state-metrics subchart's full name and the account it runs as, for
templates/prometheus/rbac.yaml.
*/}}
{{- define "prometheus.kubeStateMetricsName" -}}
{{- $ksm := index .Values.prometheus "kube-state-metrics" | default dict -}}
{{- if $ksm.fullnameOverride -}}
{{- $ksm.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $n := default "kube-state-metrics" $ksm.nameOverride -}}
{{- ternary (.Release.Name | trunc 63 | trimSuffix "-") (printf "%s-%s" .Release.Name $n | trunc 63 | trimSuffix "-") (contains $n .Release.Name) -}}
{{- end -}}
{{- end -}}

{{- define "prometheus.kubeStateMetricsServiceAccountName" -}}
{{- $ksm := index .Values.prometheus "kube-state-metrics" | default dict -}}
{{- default (include "prometheus.kubeStateMetricsName" .) (($ksm.serviceAccount).name) -}}
{{- end -}}

{{/*
Returns the fluentbit service account name, using the common SA when enabled.
*/}}
{{- define "fluentbit.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
{{- .Values.fluentbit.serviceAccount.name | default "fluentbit-system" -}}
{{- end -}}
{{- end -}}

{{/*
Returns the buildkit service account name, using the common SA when enabled.
*/}}
{{- define "buildkit.serviceAccountName" -}}
{{- if .Values.imageBuilder.buildkit.serviceAccount.forceDedicated -}}
{{- .Values.imageBuilder.buildkit.serviceAccount.name | default "union-imagebuilder" -}}
{{- else if and .Values.imageBuilder.buildkit.openShift.enabled (include "useCommonServiceAccount" .) -}}
{{- fail "imageBuilder.buildkit.serviceAccount.forceDedicated must be true when imageBuilder.buildkit.openShift.enabled is true so the BuildKit SCC is not bound to the common service account" -}}
{{- else if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
{{- .Values.imageBuilder.buildkit.serviceAccount.name | default "union-imagebuilder" -}}
{{- end -}}
{{- end -}}

{{- define "knative.controller.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
knative-controller
{{- end -}}
{{- end -}}

{{- define "knative.webhook.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
knative-webhook
{{- end -}}
{{- end -}}

{{- define "knative.autoscaler.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
knative-autoscaler
{{- end -}}
{{- end -}}

{{- define "knative.activator.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
knative-activator
{{- end -}}
{{- end -}}

{{- define "knative.kourier.serviceAccountName" -}}
{{- if include "useCommonServiceAccount" . -}}
{{- include "common.serviceAccountName" . -}}
{{- else -}}
net-kourier
{{- end -}}
{{- end -}}

{{/*
Return true when the chart should create the BuildKit OpenShift SCC.
*/}}
{{- define "imagebuilder.buildkit.openShiftCreateScc" -}}
{{- $scc := .Values.imageBuilder.buildkit.openShift.securityContextConstraints -}}
{{- if and (include "imagebuilder.buildkit.enabled" .) .Values.imageBuilder.buildkit.openShift.enabled $scc.create (not $scc.existingName) -}}true{{- end -}}
{{- end -}}

{{/*
Create the name of OpenShift SecurityContextConstraints to use for buildkit.
*/}}
{{- define "imagebuilder.buildkit.openShiftSccName" -}}
{{- $scc := .Values.imageBuilder.buildkit.openShift.securityContextConstraints -}}
{{- $defaultName := printf "%s-rootless" (include "imagebuilder.buildkit.fullname" .) -}}
{{- if $scc.existingName -}}
{{- $scc.existingName | trunc 63 | trimSuffix "-" -}}
{{- else if and (not $scc.create) $scc.name -}}
{{- $scc.name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- default $defaultName $scc.name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "buildkit.serviceAccount.annotations" -}}
{{- include "global.serviceAccountAnnotations" . }}
{{- with .Values.imageBuilder.buildkit.serviceAccount.annotations }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/*
Returns the default container image registry hostname (the portion before
the first "/" in the repository URL). If imageBuilder.defaultRepository is
set, the host is parsed from it. Otherwise it is derived from the cloud
provider, region, and (for Azure) registryName.
Checks both storage.provider and the top-level provider field (Azure uses storage.provider=custom).
*/}}
{{- define "imagebuilder.defaultRegistry" -}}
{{- if .Values.imageBuilder.defaultRepository -}}
  {{- splitList "/" (tpl .Values.imageBuilder.defaultRepository .) | first -}}
{{- else if eq (tpl .Values.storage.provider .) "aws" -}}
  {{- $region := tpl .Values.storage.region . -}}
  {{- $accountId := default "" .Values.global.AWS_ACCOUNT_ID -}}
  {{- printf "%s.dkr.ecr.%s.amazonaws.com" $accountId $region -}}
{{- else if or (eq (tpl .Values.storage.provider .) "gcp") (eq (tpl .Values.storage.provider .) "gcs") (eq (.Values.provider | default "") "gcp") -}}
  {{- $region := tpl .Values.storage.region . -}}
  {{- printf "%s-docker.pkg.dev" $region -}}
{{- else if or (eq (tpl .Values.storage.provider .) "azure") (eq (.Values.provider | default "") "azure") -}}
  {{- printf "%s.azurecr.io" .Values.imageBuilder.registryName -}}
{{- else -}}
  {{- .Values.imageBuilder.registryName -}}
{{- end -}}
{{- end -}}

{{/*
Returns the default container image repository URL.
If imageBuilder.defaultRepository is set, use it as-is.
Otherwise, build it from imagebuilder.defaultRegistry plus the provider-specific path.
*/}}
{{- define "imagebuilder.defaultRepository" -}}
{{- if .Values.imageBuilder.defaultRepository -}}
  {{- tpl .Values.imageBuilder.defaultRepository . -}}
{{- else if eq (tpl .Values.storage.provider .) "aws" -}}
  {{- printf "%s/%s" (include "imagebuilder.defaultRegistry" .) .Values.imageBuilder.registryName -}}
{{- else if or (eq (tpl .Values.storage.provider .) "gcp") (eq (tpl .Values.storage.provider .) "gcs") (eq (.Values.provider | default "") "gcp") -}}
  {{- $projectId := tpl .Values.storage.gcp.projectId . -}}
  {{- printf "%s/%s/%s" (include "imagebuilder.defaultRegistry" .) $projectId .Values.imageBuilder.registryName -}}
{{- else -}}
  {{- include "imagebuilder.defaultRegistry" . -}}
{{- end -}}
{{- end -}}

{{- define "singleNamespace" -}}
{{- $set := dict -}}
{{- range $key := list "singleNamespace" "low_privilege" -}}
{{- $v := index $.Values $key -}}
{{- if not (kindIs "invalid" $v) -}}
{{- if not (kindIs "bool" $v) -}}
{{- fail (printf "%s must be a YAML boolean (true or false), not %q. A quoted string is truthy whatever it says, so the chart refuses it rather than guess which scope was meant." $key (toString $v)) -}}
{{- end -}}
{{- $_ := set $set $key $v -}}
{{- end -}}
{{- end -}}
{{- if and (hasKey $set "singleNamespace") (hasKey $set "low_privilege") (ne $set.singleNamespace $set.low_privilege) -}}
{{- fail (printf "singleNamespace is %v but low_privilege is %v. low_privilege is the older name for singleNamespace, so the two cannot disagree. Set singleNamespace alone, or set both to the same value." $set.singleNamespace $set.low_privilege) -}}
{{- end -}}
{{- $single := true -}}
{{- if hasKey $set "singleNamespace" -}}
{{- $single = $set.singleNamespace -}}
{{- else if hasKey $set "low_privilege" -}}
{{- $single = $set.low_privilege -}}
{{- end -}}
{{- if $single -}}true{{- end -}}
{{- end -}}

{{- define "dataplane.parseBool" -}}
{{- $v := .value -}}
{{- if kindIs "bool" $v -}}
{{- if $v -}}true{{- end -}}
{{- else if kindIs "string" $v -}}
{{- $s := tpl $v .ctx -}}
{{- if has $s (list "1" "t" "T" "TRUE" "true" "True") -}}true
{{- else if not (has $s (list "" "0" "f" "F" "FALSE" "false" "False")) -}}
{{- fail (printf "%s is %q, which the operator cannot read as a boolean. Use true or false." .key $s) -}}
{{- end -}}
{{- else if or (kindIs "int" $v) (kindIs "int64" $v) (kindIs "float64" $v) -}}
{{- if ne (float64 $v) 0.0 -}}true{{- end -}}
{{- else if not (kindIs "invalid" $v) -}}
{{- fail (printf "%s is %v, which the operator cannot read as a boolean. Use true or false." .key $v) -}}
{{- end -}}
{{- end -}}

{{/*
Resolves the namespace template shared by every component that maps a run to a
K8s namespace: the leaseworker (namespace-template) and the operator
(org.namespaceTemplate). Callers wrap the returned string in their own config
key.

Single-namespace mode pins to the release namespace so namespace-scoped RBAC is
never exceeded. Otherwise it returns namespace_mapping.template (the single
canonical input, per the selfmanaged namespace-mapping docs), or "" (callers omit
the key and the component falls back to its own {{ project }}-{{ domain }}
default).

Returns the raw value WITHOUT tpl so the single caller that re-templates its
config blob (leaseworker) renders the Terraform-escaped form exactly once;
the caller that emits directly (the operator) applies tpl itself.
*/}}
{{- define "dataplane.namespaceTemplate" -}}
{{- if include "singleNamespace" . -}}
{{- .Release.Namespace -}}
{{- else -}}
{{- with .Values.namespace_mapping -}}{{- with .template -}}{{- . -}}{{- end -}}{{- end -}}
{{- end -}}
{{- end -}}

{{- define "operator.dependenciesHeartbeat" -}}
{{- $heartbeat := dict }}
{{- range $key, $value := .Values.config.operator.dependenciesHeartbeat }}
{{- if and (eq $key "propeller") (not $.Values.flytepropeller.enabled) }}
{{- else if and (eq $key "leaseworker") (not $.Values.leaseworker.enabled) }}
{{- else if and (eq $key "prometheus") (not $.Values.prometheus.enabled) }}
{{- else }}
{{- $_ := set $heartbeat $key $value }}
{{- end }}
{{- end }}
{{- tpl (toYaml $heartbeat) $ | nindent 8 }}
{{- end -}}

{{- define "flyte-pod-webhook.name" -}}
union-pod-webhook
{{- end -}}

{{/*
  Webhook-only minimal config: webhook block with serviceName/secretName set to the chart webhook
  name and localCert true, plus the propeller flags the webhook process needs at runtime
  (e.g. limit-namespace in singleNamespace mode).
  Used when flytepropeller is disabled but flytepropellerwebhook is enabled.
*/}}
{{- define "propeller.webhookConfigMinimal" -}}
{{- $webhook := deepCopy .Values.config.core.webhook }}
{{- $_ := set $webhook "serviceName" (include "flytepropellerwebhook.serviceName" .) }}
{{- $_ := set $webhook "secretName" (include "flytepropellerwebhook.secretName" .) }}
{{- $_ := set $webhook "localCert" true }}
{{- include "dataplane.webhook.withImageMirrorRules" (dict "root" . "webhook" $webhook) }}
{{- if or (include "singleNamespace" .) (and .Values.flytepropellerwebhook.enabled .Values.flytepropellerwebhook.managedConfig) }}
{{- $_ := set $webhook "disableCreateMutatingWebhookConfig" true }}
{{- end }}
{{- if include "singleNamespace" . }}
propeller:
  limit-namespace: {{ .Release.Namespace }}
{{- end }}
webhook:
{{- tpl (toYaml $webhook) . | nindent 2 }}
{{- end -}}

{{/* Per-architecture workload names/selectors; shared config and identity keep their existing names. */}}
{{- define "imagebuilder.buildkit.workloadName" -}}
{{- if .buildkitArm -}}
{{- printf "%s-arm" (include "imagebuilder.buildkit.fullname" . | trunc 59 | trimSuffix "-") -}}
{{- else -}}
{{- include "imagebuilder.buildkit.fullname" . -}}
{{- end -}}
{{- end -}}

{{- define "imagebuilder.buildkit.workloadSelectorLabels" -}}
{{- if .buildkitArm }}
app.kubernetes.io/name: imagebuilder-buildkit-arm
app.kubernetes.io/instance: {{ .Release.Name }}
{{- else -}}
{{- include "imagebuilder.buildkit.selectorLabels" . -}}
{{- end -}}
{{- end -}}

{{- define "imagebuilder.buildkit.workloadLabels" -}}
{{- include "imagebuilder.buildkit.workloadSelectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "imagebuilder.buildkit.armUri" -}}
{{- if (.Values.imageBuilder.buildkit.arm | default dict).enabled -}}
{{- if not .Values.imageBuilder.buildkit.enabled -}}
{{- fail "imageBuilder.buildkit.arm.enabled requires imageBuilder.buildkit.enabled" -}}
{{- end -}}
{{- if .Values.imageBuilder.buildkitUriArm -}}
{{- fail "Set either imageBuilder.buildkit.arm.enabled or imageBuilder.buildkitUriArm, not both" -}}
{{- end -}}
tcp://{{ include "imagebuilder.buildkit.workloadName" (merge (dict "buildkitArm" true) .) }}.{{ .Release.Namespace }}.svc.cluster.local:{{ .Values.imageBuilder.buildkit.service.port }}
{{- else if .Values.imageBuilder.buildkitUriArm -}}
{{- if not (or .Values.imageBuilder.buildkit.enabled .Values.imageBuilder.buildkitUri) -}}
{{- fail "imageBuilder.buildkitUriArm requires a primary BuildKit endpoint (buildkitUri or buildkit.enabled)" -}}
{{- end -}}
{{- .Values.imageBuilder.buildkitUriArm -}}
{{- end -}}
{{- end -}}

{{/*
operator.pluginsConfig renders plugins.yaml for the operator's own ConfigMap: the
plugin configuration the cluster snapshot reports plugins and connectors from
(unionai/cloud operator/pkg/plugin_config.go), taken from the same values that
configure the leaseworker and propeller, so the operator reads it from memory like the
rest of its configuration rather than fetching their ConfigMaps. The operator loads its
configuration in strict mode and links only the sections rendered here: the enabled
plugin ids, the agent-service and connector-service sections, the task log link
configuration (the leaseworker's when it runs, propeller's otherwise), and the
manager's sharding. Everything else in config.enabled_plugins and config.core configures
plugins the operator does not link and stays out. As in the leaseworker ConfigMap, the
connector sections are rendered only while the connector is deployed. Renders nothing
when none of them is configured.
*/}}
{{- define "operator.pluginsConfig" -}}
{{- $values := .Values.config | default dict -}}
{{- $enabledPlugins := index $values "enabled_plugins" | default dict -}}
{{- $sections := dict -}}
{{- with index (index (index $enabledPlugins "tasks" | default dict) "task-plugins" | default dict) "enabled-plugins" -}}
{{- $_ := set $sections "tasks" (dict "task-plugins" (dict "enabled-plugins" .)) -}}
{{- end -}}
{{- $services := dict -}}
{{- if .Values.flyteconnector.enabled -}}
{{- $plugins := index $enabledPlugins "plugins" | default dict -}}
{{- range $id := list "agent-service" "connector-service" -}}
{{- with index $plugins $id -}}
{{- $_ := set $services $id . -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* The task logs of the dispatcher that runs: the leaseworker's, with no
     fallback to propeller's, which the leaseworker does not read either. */ -}}
{{- $taskLogs := dict -}}
{{- if .Values.leaseworker.enabled -}}
{{- $taskLogs = .Values.leaseworker.task_logs | default dict -}}
{{- else -}}
{{- $taskLogs = index $values "task_logs" | default dict -}}
{{- end -}}
{{- with index (index $taskLogs "plugins" | default dict) "logs" -}}
{{- $_ := set $services "logs" . -}}
{{- end -}}
{{- if $services -}}
{{- $_ := set $sections "plugins" $services -}}
{{- end -}}
{{- with index (index (index $values "core" | default dict) "manager" | default dict) "shard" -}}
{{- $_ := set $sections "manager" (dict "shard" .) -}}
{{- end -}}
{{- if $sections -}}
{{- tpl (toYaml $sections) $ -}}
{{- end -}}
{{- end -}}

{{/*
dataplane.componentLabel is the label the operator's cluster snapshot discovers Union
workloads by (unionai/cloud operator/pkg/components.go): every Deployment, DaemonSet and
StatefulSet this chart provisions carries it in metadata.labels and in its pod template,
with the component's id as the value (see CONVENTIONS.md). Emit it last in the labels
block, after the user-extensible labels, so a values layer that sets the same key cannot
override it: the last duplicate key wins. Never add it to a selector: a Deployment
selector is immutable. Call with the id, e.g.
{{ include "dataplane.componentLabel" "leaseworker" | nindent 4 }}.
*/}}
{{- define "dataplane.componentLabel" -}}
platform.union.ai/component: {{ . }}
{{- end -}}

{{/*
dataplane.configMapDataChecksum is the config hash the cluster health contract shares
with the operator: the hex sha256 of the ConfigMap's data serialized as JSON, with the
keys sorted (helm's toJson is Go's json.Marshal, which the operator uses too, see
unionai/cloud operator/common/componentconfig). Stamped as the configChecksum
annotation on the pod template of every workload that runs from a ConfigMap the
operator tracks, so the pods carry the hash of the data they were started on and the
operator can compare it with the live ConfigMap: ComponentConfig.config_hash in the
snapshot is the same value over the ConfigMap's current data, and a pod whose
PodInstanceInfo.config_hash differs from it does not run that data. The config syncer
stamps the same value when it rolls a workload onto a synced config. The same helper
lives in the union-operator and flyte-core charts of unionai/cloud; a change here is a
change there too.

Takes a dict: root (the top-level context), path (the rendered ConfigMap template's
path, as print .Template.BasePath "/propeller/configmap.yaml" gives it) and name (the
ConfigMap to hash, since a template may render several). Only the data is hashed,
never the manifest text, so a change of labels or whitespace does not roll the pods.

The data must be read exactly as the API server stores it, so the include output is
treated the way helm treats a rendered file: "<no value>" becomes "" (helm does that on
the final render but not on include), and each document keeps the newline that ends
it, which the split removes and a trailing block scalar's final line break needs.

A name that matches none of the ConfigMaps the template rendered is a template error,
not a hash: the stamp would otherwise be the constant sha256 of "{}", the pods would
stop rolling on config change and the snapshot would report them drifted for good. So
the helper fails the render then, and on a document that does not parse. A template
that rendered nothing (gated off by values) still hashes "{}", as the workload that
uses it is gated off with it.
*/}}
{{- define "dataplane.configMapDataChecksum" -}}
{{- $data := dict -}}
{{- $found := false -}}
{{- $seen := list -}}
{{- range $doc := splitList "\n---" (include .path .root | replace "<no value>" "") -}}
{{- $obj := fromYaml (print $doc "\n") -}}
{{- if hasKey $obj "Error" -}}
{{- fail (printf "configMapDataChecksum: %s does not parse: %s" $.path (get $obj "Error")) -}}
{{- end -}}
{{- if eq (get $obj "kind") "ConfigMap" -}}
{{- $cmName := dig "metadata" "name" "" $obj -}}
{{- $seen = append $seen $cmName -}}
{{- if eq $cmName $.name -}}
{{- $data = (get $obj "data") | default dict -}}
{{- $found = true -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and (not $found) $seen -}}
{{- fail (printf "configMapDataChecksum: %s renders no ConfigMap named %q (found %v)" $.path $.name $seen) -}}
{{- end -}}
{{- toJson $data | sha256sum -}}
{{- end -}}

{{/*
imageBuilder.enableImageOptimization makes every image the dataplane builds a
Nydus-only image, which a node without the Nydus snapshotter unpacks into a
broken root filesystem. So it requires nodeBootstrap.enabled, named on its own
rather than implied: node-bootstrap is a privileged DaemonSet that restarts
containerd and kubelet, and two flags let a cluster roll the snapshotter out
first and turn optimization on after. The in-chart builders (primary and ARM)
switch to the Nydus BuildKit image by themselves (imagebuilder.buildkit.image);
an external buildkitUri / buildkitUriArm must carry nydus-image already.
*/}}
{{- define "imagebuilder.imageOptimization" -}}
{{- if .Values.imageBuilder.enableImageOptimization -}}
{{- if not .Values.nodeBootstrap.enabled -}}
{{- fail "imageBuilder.enableImageOptimization needs nodeBootstrap.enabled: every image the dataplane builds becomes Nydus-only, and nodes without the Nydus snapshotter cannot run it" -}}
{{- end -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}

{{/*
workloadIdentity.appsEnabled: apps' pods authenticate as the app (workload identity on, apps on, and
config.operator.apps.controller.workloadIdentity.enabled not set to false). Gates the apps controller's
setting and the operator's ReplicaSet/Deployment informer rules.
*/}}
{{- define "workloadIdentity.appsEnabled" -}}
{{- if and .Values.workloadIdentity.enabled (include "apps.enabled" .) -}}
{{- $controller := get (.Values.config.operator.apps | default dict) "controller" | default dict -}}
{{- $wi := get $controller "workloadIdentity" | default dict -}}
{{- if or (not (hasKey $wi "enabled")) $wi.enabled -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
llmGatewayAlias.config is the operator's apps.controller.clusterAlias as YAML: from
config.configOverrides.operator, with config.operator winning per key: the operator merges its
config files by name, config-overrides.yaml before config.yaml. Both are read after templating, as
the operator ConfigMap renders them. A null reads as not set, at every level. It copies key by key
because merge takes a false for not set.
*/ -}}
{{- define "llmGatewayAlias.config" -}}
{{- $alias := dict -}}
{{- $overrides := fromYaml (tpl (toYaml (.Values.config.configOverrides | default dict)) .) -}}
{{- $apps := fromYaml (tpl (toYaml (.Values.config.operator.apps | default dict)) .) -}}
{{- range $operator := list (get $overrides "operator") (dict "apps" $apps) -}}
{{- $set := $operator | default dict -}}
{{- $path := "config.operator" -}}
{{- range $key := list "apps" "controller" "clusterAlias" -}}
{{- $set = index $set $key -}}
{{- $path = printf "%s.%s" $path $key -}}
{{- if kindIs "invalid" $set -}}
{{- $set = dict -}}
{{- else if not (kindIs "map" $set) -}}
{{- fail (printf "%s must be a map, not %s." $path (toJson $set)) -}}
{{- end -}}
{{- end -}}
{{- range $key, $value := $set -}}
{{- if not (kindIs "invalid" $value) -}}
{{- $_ := set $alias $key $value -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toYaml $alias -}}
{{- end -}}

{{- /*
llmGatewayAlias.enabled is "true" when the operator serves the cluster-local alias of the org's
default LLM gateway (apps.controller.clusterAlias.enabled in the operator config, off by default):
the chart then adds the alias Service in the release namespace, the union-llm-gateway ConfigMap the
operator publishes the alias URL in, and the rights on that ConfigMap: the operator's to update it
and the leaseworker's to read it. The alias goes through the gateway Envoy, so it needs
gateway.enabled.
*/ -}}
{{- define "llmGatewayAlias.enabled" -}}
{{- if include "apps.enabled" . -}}
{{- $alias := fromYaml (include "llmGatewayAlias.config" .) -}}
{{- if eq (include "dataplane.parseBool" (dict "value" (get $alias "enabled") "ctx" . "key" "config.operator.apps.controller.clusterAlias.enabled")) "true" -}}
{{- if not (include "serving.renderGateway" .) -}}
{{- fail "config.operator.apps.controller.clusterAlias.enabled needs gateway.enabled: the LLM gateway alias goes through the gateway Envoy" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
llmGatewayAlias.hostLabel is the alias Service's name, the operator's clusterAlias.hostLabel. It is
llm-gateway or starts with llm-gateway-. No other Service of the release has such a name
(llmGatewayAlias.checkNames), so the alias never replaces one.
*/ -}}
{{- define "llmGatewayAlias.hostLabel" -}}
{{- $label := dig "hostLabel" "" (fromYaml (include "llmGatewayAlias.config" .)) -}}
{{- if not (kindIs "string" $label) -}}
{{- fail (printf "config.operator.apps.controller.clusterAlias.hostLabel must be a string, not %s." (toJson $label)) -}}
{{- end -}}
{{- $label = $label | default "llm-gateway" -}}
{{- if or (gt (len $label) 63) (not (regexMatch "^llm-gateway(-[-a-z0-9]*[a-z0-9])?$" $label)) -}}
{{- fail (printf "config.operator.apps.controller.clusterAlias.hostLabel is %q: it must be llm-gateway, or llm-gateway- and more lowercase letters, digits and dashes (at most 63 characters, not a dash at the end)" $label) -}}
{{- end -}}
{{- if regexMatch "^llm(-gateway(-.*)?)?$" .Release.Name -}}
{{- fail (printf "The release name is %q, but the LLM gateway alias is on: subcharts name their Services <release>-<name>, and names that are llm-gateway, or start with llm-gateway-, are for its Service. Use another release name." .Release.Name) -}}
{{- end -}}
{{- include "llmGatewayAlias.checkNames" (dict "path" "" "values" .Values) -}}
{{- $label -}}
{{- end -}}

{{- /*
llmGatewayAlias.checkNames fails the render when a fullnameOverride, at any depth of the values and
also a subchart's, is llm-gateway or starts with llm-gateway-.
*/ -}}
{{- define "llmGatewayAlias.checkNames" -}}
{{- if and (kindIs "string" .name) (regexMatch "^llm-gateway(-|$)" (toString .name)) -}}
{{- fail (printf "%s is %q, but the LLM gateway alias is on: names that are llm-gateway, or start with llm-gateway-, are for its Service. Use another name." .path .name) -}}
{{- end -}}
{{- $path := .path -}}
{{- range $key, $value := .values -}}
{{- $at := ternary $key (printf "%s.%s" $path $key) (eq $path "") -}}
{{- if kindIs "map" $value -}}
{{- include "llmGatewayAlias.checkNames" (dict "path" $at "values" $value) -}}
{{- else if eq $key "fullnameOverride" -}}
{{- include "llmGatewayAlias.checkNames" (dict "path" $at "name" $value) -}}
{{- end -}}
{{- end -}}
{{- end -}}
