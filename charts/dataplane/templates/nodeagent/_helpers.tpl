{{- /*
The Union node agent: one DaemonSet whose `nodeagent run` process runs the node
components that the values turn on. The helpers return "true" or "", so call them
with include.
*/}}

{{- /*
A component switch must be a YAML boolean. A quoted "false" is truthy whatever it
says, so a string fails. A missing value reads as off.
*/}}
{{- define "nodeAgent.bool" -}}
{{- $value := .value -}}
{{- if not (or (kindIs "invalid" $value) (kindIs "bool" $value)) -}}
{{- fail (printf "%s must be a YAML boolean (true or false), not %q. A quoted string is truthy whatever it says, so the chart refuses it." .key (toString $value)) -}}
{{- end -}}
{{- if $value }}true{{ end -}}
{{- end -}}

{{- define "nodeAgent.enabled" -}}
{{- if include "nodeAgent.bool" (dict "value" (.Values.unionNodeAgent | default dict).enabled "key" "unionNodeAgent.enabled") -}}
{{- include "nodeAgent.requireSettings" . -}}
true
{{- end -}}
{{- end -}}

{{- /*
helm upgrade --reuse-values keeps the values of the release, so a setting that a newer
chart added is missing there, and a null removes a default the same way. Each setting
below breaks the render or the pod's safety when it is missing, so it fails here,
before any template reads it. The scalars may also not be empty. Tolerations and
resources may be empty. The watcher alone takes the gpuFaultWatcher settings, and any
other shape the unionNodeAgent ones: a watcher affinity with no required node selector
term would put the privileged watcher on every node. The priority
value counts only when the chart creates the class. Settings that the templates read
with a default are left out.
*/}}
{{- define "nodeAgent.requireSettings" -}}
{{- $components := (.Values.unionNodeAgent | default dict).components | default dict -}}
{{- $on := dict -}}
{{- range $name := list "readiness" "broker" "gpuFaultWatcher" -}}
{{- $_ := set $on $name (eq (toString (index $components $name | default dict).enabled) "true") -}}
{{- end -}}
{{- $shape := ternary "gpuFaultWatcher" "unionNodeAgent" (and $on.gpuFaultWatcher (not $on.readiness) (not $on.broker)) -}}
{{- $scalars := list (printf "%s.maxUnavailable" $shape) -}}
{{- $collections := list (printf "%s.tolerations" $shape) (printf "%s.resources" $shape) -}}
{{- if not (index .Values $shape | default dict).priorityClassName -}}
{{- $scalars = append $scalars (printf "%s.priorityClass.value" $shape) -}}
{{- end -}}
{{- if eq $shape "gpuFaultWatcher" -}}
{{- $scalars = append $scalars "gpuFaultWatcher.startupFailureThreshold" -}}
{{- $collections = append $collections "gpuFaultWatcher.affinity" -}}
{{- end -}}
{{- if $on.gpuFaultWatcher -}}
{{- $scalars = concat $scalars (list "gpuFaultWatcher.metricsPort" "gpuFaultWatcher.config.kmsgPath" "gpuFaultWatcher.config.podResourcesSocket") -}}
{{- end -}}
{{- range $path := concat $scalars $collections -}}
{{- $value := $.Values -}}
{{- range $key := splitList "." $path -}}
{{- $value = index (ternary $value dict (kindIs "map" $value)) $key -}}
{{- end -}}
{{- if or (kindIs "invalid" $value) (and (has $path $scalars) (eq (toString $value) "")) -}}
{{- fail (printf "%s is unset%s, and the Union node agent needs it. helm upgrade --reuse-values keeps the values of the release, which may not have this setting: upgrade with --reset-then-reuse-values, or set it." $path (ternary " or empty" "" (has $path $scalars))) -}}
{{- end -}}
{{- end -}}
{{- if eq $shape "gpuFaultWatcher" -}}
{{- $affinity := .Values.gpuFaultWatcher.affinity -}}
{{- if not (and (kindIs "map" $affinity) (dig "nodeAffinity" "requiredDuringSchedulingIgnoredDuringExecution" "nodeSelectorTerms" list $affinity)) -}}
{{- fail "gpuFaultWatcher.affinity needs at least one term in nodeAffinity.requiredDuringSchedulingIgnoredDuringExecution.nodeSelectorTerms: without one the privileged watcher would run on every node." -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
A component runs only when the agent runs. Each switch is still checked for its type
when the agent is off, so a quoted value fails before anyone turns the agent on.
*/}}
{{- define "nodeAgent.componentEnabled" -}}
{{- $components := (.ctx.Values.unionNodeAgent | default dict).components | default dict -}}
{{- $switch := include "nodeAgent.bool" (dict "value" (index $components .name | default dict).enabled "key" (printf "unionNodeAgent.components.%s.enabled" .name)) -}}
{{- if and $switch (include "nodeAgent.enabled" .ctx) }}true{{ end -}}
{{- end -}}

{{- /* The components the agent runs. nodeAgent.validate refuses any other name. */}}
{{- define "nodeAgent.componentNames" -}}
readiness broker gpuFaultWatcher
{{- end -}}

{{- define "nodeAgent.readiness.enabled" -}}
{{- include "nodeAgent.componentEnabled" (dict "ctx" . "name" "readiness") -}}
{{- end -}}

{{- define "nodeAgent.broker.enabled" -}}
{{- include "nodeAgent.componentEnabled" (dict "ctx" . "name" "broker") -}}
{{- end -}}

{{- /* The broker's host directories, in either shape. */}}
{{- define "uvolBroker.validateDirs" -}}
{{- range $key := list "kubeletDir" "socketDir" "stateDir" -}}
{{- include "dataplane.hostDir" (dict "key" (printf "uvolMountBroker.%s" $key) "path" (index $.Values.uvolMountBroker $key)) -}}
{{- end -}}
{{- if (.Values.uvolMountBroker.nodeCache | default dict).enabled -}}
{{- include "dataplane.hostDir" (dict "key" "uvolMountBroker.nodeCache.hostPath" "path" .Values.uvolMountBroker.nodeCache.hostPath) -}}
{{- end -}}
{{- end -}}

{{- /* "true" when the broker runs in either shape, for the objects both shapes need. */}}
{{- define "uvolBroker.runs" -}}
{{- if or .Values.uvolMountBroker.enabled (include "nodeAgent.broker.enabled" .) }}true{{ end -}}
{{- end -}}

{{- /*
"true" when the GPU watcher is the only component. The pod is then the watcher in all
but name, and it takes the watcher's placement, priority class, resources, probes and
rolling update budget. Every other component that the agent runs counts.
*/}}
{{- define "nodeAgent.gpuFaultWatcherOnly" -}}
{{- if include "gpuFaultWatcher.enabled" . -}}
{{- $others := false -}}
{{- range $name := include "nodeAgent.componentNames" . | splitList " " -}}
{{- if and (ne $name "gpuFaultWatcher") (include "nodeAgent.componentEnabled" (dict "ctx" $ "name" $name)) -}}
{{- $others = true -}}
{{- end -}}
{{- end -}}
{{- if not $others }}true{{ end -}}
{{- end -}}
{{- end -}}

{{- /* "true" when a component of the agent calls the Kubernetes API. The broker does not. */}}
{{- define "nodeAgent.usesAPI" -}}
{{- if or (include "nodeAgent.readiness.enabled" .) (include "gpuFaultWatcher.enabled" .) }}true{{ end -}}
{{- end -}}

{{- /*
The first union release whose image runs the agent with `nodeagent run` and one
config file with a section for each component.
*/}}
{{- define "nodeAgent.minVersion" -}}
2026.10.0
{{- end -}}

{{- /*
The first union release whose watcher serves /readyz, which the readiness probe of the
agent reads, and union_gpufaultwatcher_last_fault_timestamp_seconds, which
UnionDPGPUFaultDetected reads.
*/}}
{{- define "nodeAgent.gpuFaultWatcherMinVersion" -}}
2026.11.3
{{- end -}}

{{- /*
The render checks, run once from the DaemonSet:
- Each component switch and restrictNodeWrites is a YAML boolean, also with the agent
  off.
- gpuFaultWatcher.enabled is the switch of the standalone watcher, which the chart no
  longer has. A value that turns it on fails with the new switches spelled out.
- A component name the agent does not run fails, so a typo does not change the shape.
- The agent with no component would crash at start.
- The components share the pod network, so the ports they bind must differ.
- The broker's host directories must be absolute and not the node's root.
- With the broker in the agent, the readiness list may not wait for union-uvol-broker,
  which no longer exists.
- No other workload may run as union-node-agent, which every agent creates and the
  admission policies match, also when they are pre-installed without the agent.
- The component configs may not set a key that the chart writes into the same section:
  enabled, the broker settings that its mounts, probe and scrape follow, and the
  watcher's metricsBindAddress.
- A component that is on in both shapes fails. Two brokers on one node rebind the same
  kubelet CSI socket and write the same journal. Two readiness components race to
  remove the same taint.
- An image release older than nodeAgent.minVersion has no `nodeagent run`, and one
  older than nodeAgent.gpuFaultWatcherMinVersion has no watcher /readyz. Tags that are
  not SemVer 2.0.0, such as a commit SHA, are not checked.
*/}}
{{- define "nodeAgent.validate" -}}
{{- $known := include "nodeAgent.componentNames" . | splitList " " -}}
{{- range $name := $known -}}
{{- $_ := include "nodeAgent.componentEnabled" (dict "ctx" $ "name" $name) -}}
{{- end -}}
{{- $_ := include "nodeAgent.restrictNodeWrites" . -}}
{{- range $name, $_ := (.Values.unionNodeAgent | default dict).components | default dict -}}
{{- if not (has $name $known) -}}
{{- fail (printf "unionNodeAgent.components.%s is not a component of the Union node agent. The components are %s." $name (join ", " $known)) -}}
{{- end -}}
{{- end -}}
{{- $legacy := (.Values.gpuFaultWatcher | default dict).enabled -}}
{{- if include "nodeAgent.bool" (dict "value" $legacy "key" "gpuFaultWatcher.enabled") -}}
{{- fail "gpuFaultWatcher.enabled is not supported: the GPU fault watcher runs as a component of the Union node agent. Remove gpuFaultWatcher.enabled and set unionNodeAgent.enabled and unionNodeAgent.components.gpuFaultWatcher.enabled to true. The other gpuFaultWatcher settings still configure the watcher." -}}
{{- end -}}
{{- if include "nodeAgent.enabled" . -}}
{{- if not (or (include "nodeAgent.readiness.enabled" .) (include "nodeAgent.broker.enabled" .) (include "gpuFaultWatcher.enabled" .)) -}}
{{- fail "unionNodeAgent.enabled is true but no component is. The agent does not start with nothing to run: set at least one of unionNodeAgent.components.readiness.enabled, unionNodeAgent.components.broker.enabled or unionNodeAgent.components.gpuFaultWatcher.enabled, or set unionNodeAgent.enabled to false." -}}
{{- end -}}
{{- if and (include "nodeAgent.broker.enabled" .) .Values.uvolMountBroker.enabled -}}
{{- fail "uvolMountBroker.enabled and unionNodeAgent.components.broker.enabled are both true. Two brokers on one node rebind the same kubelet CSI socket and write the same journal, which breaks the Volumes mounted through them. Move the broker in two upgrades: drain the task pods that use Volumes, set uvolMountBroker.enabled to false and wait until no union-uvol-broker pod is left, then turn the broker component on (README, Union node agent)." -}}
{{- end -}}
{{- $ports := list -}}
{{- if include "nodeAgent.broker.enabled" . -}}
{{- $ports = append $ports (dict "key" "uvolMountBroker.profilerPort" "port" (atoi (include "dataplane.wholeNumber" (dict "key" "uvolMountBroker.profilerPort" "value" .Values.uvolMountBroker.profilerPort "min" 1 "max" 65535 "what" "a whole TCP port")))) -}}
{{- else if include "nodeAgent.readiness.enabled" . -}}
{{- /* Next to the broker, readiness binds no port of its own (nodeagent/pkg/cli/cli.go in unionai/cloud). 0 turns its profiler off. */}}
{{- $readiness := fromYaml (tpl (toYaml (.Values.nodeobserver.config | default dict)) $) -}}
{{- $ports = append $ports (dict "key" "nodeobserver.config.profilerPort" "port" (atoi (include "dataplane.wholeNumber" (dict "key" "nodeobserver.config.profilerPort" "value" (dig "profilerPort" 10254 $readiness) "min" 0 "max" 65535 "what" "a whole TCP port")))) -}}
{{- end -}}
{{- if include "gpuFaultWatcher.enabled" . -}}
{{- $ports = append $ports (dict "key" "gpuFaultWatcher.metricsPort" "port" (atoi (include "dataplane.wholeNumber" (dict "key" "gpuFaultWatcher.metricsPort" "value" .Values.gpuFaultWatcher.metricsPort "min" 1 "max" 65535 "what" "a whole TCP port")))) -}}
{{- end -}}
{{- if and (eq (len $ports) 2) (gt (index $ports 0).port 0) (eq (index $ports 0).port (index $ports 1).port) -}}
{{- fail (printf "%s and %s are both %d. The components of the agent share the pod network, so they need different ports." (index $ports 0).key (index $ports 1).key (index $ports 1).port) -}}
{{- end -}}
{{- if include "nodeAgent.gpuFaultWatcherOnly" . -}}
{{- $_ := include "dataplane.wholeNumber" (dict "key" "gpuFaultWatcher.startupFailureThreshold" "value" .Values.gpuFaultWatcher.startupFailureThreshold "min" 1 "max" 2147483647) -}}
{{- end -}}
{{- if include "nodeAgent.broker.enabled" . -}}
{{- include "uvolBroker.validateDirs" . -}}
{{- /* The broker's podEnv goes into the shared container after the chart's own env, and the last entry of a name wins for every component. */}}
{{- if or (include "nodeAgent.readiness.enabled" .) (include "gpuFaultWatcher.enabled" .) -}}
{{- range (kindIs "slice" .Values.uvolMountBroker.podEnv | ternary .Values.uvolMountBroker.podEnv list) -}}
{{- $name := toString (and (kindIs "map" .) .name) -}}
{{- if has $name (list "KUBE_NODE_NAME" "LOG_LEVEL" "GPU_FAULT_WATCHER_NODE_EVENTS") -}}
{{- fail (printf "uvolMountBroker.podEnv sets %s, which the chart sets for every component of the Union node agent. Next to readiness or the GPU fault watcher it would change their value too: remove it%s." $name (ternary " and set logging.level" "" (eq $name "LOG_LEVEL"))) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and (include "nodeAgent.broker.enabled" .) (or (include "nodeAgent.readiness.enabled" .) .Values.nodeobserver.enabled) -}}
{{- range (fromYaml (tpl (toYaml (.Values.nodeobserver.config | default dict)) $)).criticalDaemonSets -}}
{{- if and (eq (toString .name) "union-uvol-broker") (eq (toString .namespace) $.Release.Namespace) -}}
{{- fail (printf "nodeobserver.config.criticalDaemonSets lists union-uvol-broker in %s, but the broker runs in the Union node agent, so that DaemonSet does not exist and new nodes would keep their startup taint. List union-node-agent instead." $.Release.Namespace) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $switch := dict "enabled" "unionNodeAgent.components" -}}
{{- $brokerKeys := merge (dict "driverName" "uvolMountBroker.driverName" "kubeletDir" "uvolMountBroker.kubeletDir" "socketDir" "uvolMountBroker.socketDir" "stateDir" "uvolMountBroker.stateDir" "nodeCacheDir" "uvolMountBroker.nodeCache.hostPath" "blockAllow" "uvolMountBroker.block.allow" "blockFreezeMax" "uvolMountBroker.block.freezeMax" "metricsScope" "uvolMountBroker.metricsScope" "profilerPort" "uvolMountBroker.profilerPort") $switch -}}
{{- range $component := list (dict "on" (include "nodeAgent.readiness.enabled" .) "key" "nodeobserver.config" "value" .Values.nodeobserver.config "reserved" $switch) (dict "on" (include "nodeAgent.broker.enabled" .) "key" "uvolMountBroker.config" "value" .Values.uvolMountBroker.config "reserved" $brokerKeys) (dict "on" (include "gpuFaultWatcher.enabled" .) "key" "gpuFaultWatcher.config" "value" (.Values.gpuFaultWatcher | default dict).config "reserved" (merge (dict "metricsBindAddress" "gpuFaultWatcher.metricsPort") $switch)) -}}
{{- if $component.on -}}
{{- $config := fromYaml (tpl (toYaml ($component.value | default dict)) $) -}}
{{- range $key, $source := $component.reserved -}}
{{- if hasKey $config $key -}}
{{- fail (printf "%s sets %s, which the chart writes from %s, so the agent's mounts, probes and switches agree with it. Remove it and use %s instead." $component.key $key $source $source) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and (include "nodeAgent.readiness.enabled" .) .Values.nodeobserver.enabled -}}
{{- fail "nodeobserver.enabled and unionNodeAgent.components.readiness.enabled are both true. Set nodeobserver.enabled to false: the readiness component replaces it and reads nodeobserver.config." -}}
{{- end -}}
{{- $minimum := include "nodeAgent.minVersion" . -}}
{{- if include "dataplane.unionTagBelow" (dict "ctx" . "minimum" $minimum) -}}
{{- fail (printf "unionNodeAgent.enabled needs union image %s or later: image %s has no `nodeagent run`. Set image.union.tag to a newer release." $minimum (include "dataplane.unionTag" .)) -}}
{{- end -}}
{{- $minimum = include "nodeAgent.gpuFaultWatcherMinVersion" . -}}
{{- if and (include "gpuFaultWatcher.enabled" .) (include "dataplane.unionTagBelow" (dict "ctx" . "minimum" $minimum)) -}}
{{- fail (printf "unionNodeAgent.components.gpuFaultWatcher.enabled needs union image %s or later: the watcher in image %s has no /readyz for the readiness probe and no union_gpufaultwatcher_last_fault_timestamp_seconds for the alerts. Set image.union.tag to a newer release." $minimum (include "dataplane.unionTag" .)) -}}
{{- end -}}
{{- end -}}
{{- /*
The chart creates this account for every agent, the broker alone included, and the
admission policies, also pre-installed without the agent, match it. Another workload
that names it would share the agent's grants and token settings, or have its node and
event writes held by the policies.
*/ -}}
{{- $agent := include "nodeAgent.enabled" . -}}
{{- if or $agent (include "nodeAgent.admissionPoliciesRender" .) -}}
{{- $shared := include "dataplane.accountSharers" (dict "ctx" . "account" "union-node-agent" "self" "the Union node agent") -}}
{{- if $shared -}}
{{- fail (printf "%s as union-node-agent, the service account of the Union node agent, and %s. Give the other workloads accounts of their own." $shared (ternary "would get its grants and token settings" "the agent's admission policies would hold its node and event writes" (not (empty $agent)))) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "nodeAgent.selectorLabels" -}}
app.kubernetes.io/name: union-node-agent
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}

{{- define "nodeAgent.labels" -}}
{{- include "nodeAgent.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
{{- end -}}

{{- /* The agent's priority class when another component runs next to the watcher, or no watcher runs. */}}
{{- define "nodeAgent.priorityClassName" -}}
{{- .Values.unionNodeAgent.priorityClassName | default (printf "%s-union-node-agent" .Release.Namespace | lower) -}}
{{- end -}}

{{- /*
The host directory that holds kubelet's pod-resources socket. The kubelet recreates
the socket, so the watcher reaches it through its directory. The directory is mounted
into a privileged pod, so it must be absolute and not the node's root.
*/}}
{{- define "nodeAgent.podResourcesDir" -}}
{{- $socket := .Values.gpuFaultWatcher.config.podResourcesSocket -}}
{{- $dir := $socket | trimPrefix "unix://" | dir -}}
{{- include "dataplane.hostDir" (dict "key" (printf "the directory of gpuFaultWatcher.config.podResourcesSocket %q" $socket) "path" $dir) -}}
{{- $dir -}}
{{- end -}}

{{- /*
"true" when the watcher needs its own pod-resources mount. It does not when the
broker in the same container already mounts the kubelet directory that holds the
socket. That mount is Bidirectional, so a second mount nested in it propagates back
to the host and is copied onto every earlier copy on each container start (1, 3, 7,
15 and so on). On a dogfood node this reached 32767 stacked mounts and stopped
containerd from starting containers. The watcher reaches the socket at the same path
through the broker's mount.
*/}}
{{- define "nodeAgent.podResourcesMount" -}}
{{- if include "gpuFaultWatcher.enabled" . -}}
{{- if not (include "nodeAgent.inBrokerKubeletDir" (dict "ctx" . "path" (include "nodeAgent.podResourcesDir" .))) -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* "true" when the broker runs in the agent and .path is at or below its kubelet mount. */}}
{{- define "nodeAgent.inBrokerKubeletDir" -}}
{{- if and (include "nodeAgent.broker.enabled" .ctx) (include "dataplane.pathWithin" (dict "path" .path "dir" .ctx.Values.uvolMountBroker.kubeletDir)) }}true{{ end -}}
{{- end -}}

{{- /*
The host directory where the watcher keeps its place in the kernel log. The default
is one directory for each release namespace, so two releases that watch the same
node never share a checkpoint. An explicit gpuFaultWatcher.config.stateDir is used as
it is. It is the one read-write host mount of the watcher, in a privileged pod, so it
must be absolute and not the node's root.
*/}}
{{- define "gpuFaultWatcher.stateDir" -}}
{{- $stateDir := .Values.gpuFaultWatcher.config.stateDir | default (printf "/var/lib/union/gpufaultwatcher/%s" .Release.Namespace) -}}
{{- include "dataplane.hostDir" (dict "key" "gpuFaultWatcher.config.stateDir" "path" $stateDir) -}}
{{- clean $stateDir -}}
{{- end -}}
