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
{{- include "nodeAgent.bool" (dict "value" (.Values.unionNodeAgent | default dict).enabled "key" "unionNodeAgent.enabled") -}}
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
The render checks, run once from the DaemonSet:
- Each component switch is a YAML boolean, also with the agent off.
- gpuFaultWatcher.enabled is the switch of the standalone watcher, which the chart no
  longer has. A value that turns it on fails with the new switches spelled out.
- A component name the agent does not run fails, so a typo does not change the shape.
- The agent with no component would crash at start.
- The broker and the watcher share the pod network, so their ports must differ.
- With the broker in the agent, the readiness list may not wait for union-uvol-broker,
  which no longer exists.
- No other workload may run as union-node-agent while the agent calls the API, and the
  component configs may not set enabled, which the agent reserves for its switches.
- A component that is on in both shapes fails. Two brokers on one node rebind the same
  kubelet CSI socket and write the same journal. Two readiness components race to
  remove the same taint.
- An image release older than nodeAgent.minVersion has no `nodeagent run`. Tags that
  are not SemVer 2.0.0, such as a commit SHA, are not checked.
*/}}
{{- define "nodeAgent.validate" -}}
{{- $known := include "nodeAgent.componentNames" . | splitList " " -}}
{{- range $name := $known -}}
{{- $_ := include "nodeAgent.componentEnabled" (dict "ctx" $ "name" $name) -}}
{{- end -}}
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
{{- if and (include "nodeAgent.broker.enabled" .) (include "gpuFaultWatcher.enabled" .) (eq (int .Values.uvolMountBroker.profilerPort) (int .Values.gpuFaultWatcher.metricsPort)) -}}
{{- fail (printf "uvolMountBroker.profilerPort and gpuFaultWatcher.metricsPort are both %d. The broker and the watcher share the pod network of the agent, so they need different ports." (int .Values.gpuFaultWatcher.metricsPort)) -}}
{{- end -}}
{{- if and (include "nodeAgent.broker.enabled" .) (or (include "nodeAgent.readiness.enabled" .) .Values.nodeobserver.enabled) -}}
{{- range (fromYaml (tpl (toYaml (.Values.nodeobserver.config | default dict)) $)).criticalDaemonSets -}}
{{- if and (eq (toString .name) "union-uvol-broker") (eq (toString .namespace) $.Release.Namespace) -}}
{{- fail (printf "nodeobserver.config.criticalDaemonSets lists union-uvol-broker in %s, but the broker runs in the Union node agent, so that DaemonSet does not exist and new nodes would keep their startup taint. List union-node-agent instead." $.Release.Namespace) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if include "nodeAgent.usesAPI" . -}}
{{- $shared := include "dataplane.accountSharers" (dict "ctx" . "account" "union-node-agent" "self" "the Union node agent") -}}
{{- if $shared -}}
{{- fail (printf "%s also run as union-node-agent, the service account of the Union node agent, and would get its node grants. Give them another service account." $shared) -}}
{{- end -}}
{{- end -}}
{{- range $component := list (dict "on" (include "nodeAgent.readiness.enabled" .) "key" "nodeobserver.config" "value" .Values.nodeobserver.config) (dict "on" (include "nodeAgent.broker.enabled" .) "key" "uvolMountBroker.config" "value" .Values.uvolMountBroker.config) -}}
{{- if and $component.on (hasKey (fromYaml (tpl (toYaml ($component.value | default dict)) $)) "enabled") -}}
{{- fail (printf "%s sets enabled, which the Union node agent reserves for its component switch. Remove it and use unionNodeAgent.components instead." $component.key) -}}
{{- end -}}
{{- end -}}
{{- if and (include "nodeAgent.readiness.enabled" .) .Values.nodeobserver.enabled -}}
{{- fail "nodeobserver.enabled and unionNodeAgent.components.readiness.enabled are both true. Set nodeobserver.enabled to false: the readiness component replaces it and reads nodeobserver.config." -}}
{{- end -}}
{{- $tag := .Values.image.union.tag | default .Chart.AppVersion | toString -}}
{{- $minimum := include "nodeAgent.minVersion" . -}}
{{- $number := `(0|[1-9][0-9]*)` -}}
{{- $identifier := `(0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)` -}}
{{- $release := printf `^v?%s\.%s\.%s(-%s(\.%s)*)?$` $number $number $number $identifier $identifier -}}
{{- if and (regexMatch $release $tag) (semverCompare (printf "<%s-0" $minimum) $tag) -}}
{{- fail (printf "unionNodeAgent.enabled needs union image %s or later: image %s has no `nodeagent run`. Set image.union.tag to a newer release." $minimum $tag) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "nodeAgent.selectorLabels" -}}
app.kubernetes.io/name: union-node-agent
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "nodeAgent.labels" -}}
{{- include "nodeAgent.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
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
{{- if or (not (hasPrefix "/" $dir)) (eq $dir "/") -}}
{{- fail (printf "gpuFaultWatcher.config.podResourcesSocket must be an absolute path to a socket inside a directory on the node, since that directory is mounted into a privileged pod; got %q" $socket) -}}
{{- end -}}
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
{{- $dir := include "nodeAgent.podResourcesDir" . -}}
{{- $kubeletDir := .Values.uvolMountBroker.kubeletDir | clean | trimSuffix "/" -}}
{{- if not (and (include "nodeAgent.broker.enabled" .) (or (eq $dir $kubeletDir) (hasPrefix (printf "%s/" $kubeletDir) $dir))) -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
The host directory where the watcher keeps its place in the kernel log. The default
is one directory for each release namespace, so two releases that watch the same
node never share a checkpoint. An explicit gpuFaultWatcher.config.stateDir is used as
it is. It is the one read-write host mount of the watcher, in a privileged pod, so it
must be absolute and not the node's root. It must also not be under the broker's
Bidirectional kubelet mount, for the reason in nodeAgent.podResourcesMount.
*/}}
{{- define "gpuFaultWatcher.stateDir" -}}
{{- $stateDir := .Values.gpuFaultWatcher.config.stateDir | default (printf "/var/lib/union/gpufaultwatcher/%s" .Release.Namespace) -}}
{{- if or (not (hasPrefix "/" $stateDir)) (eq (clean $stateDir) "/") -}}
{{- fail (printf "gpuFaultWatcher.config.stateDir must be an absolute directory on the node other than its root, since it is mounted read-write into a privileged pod; got %q" $stateDir) -}}
{{- end -}}
{{- $kubeletDir := .Values.uvolMountBroker.kubeletDir | clean | trimSuffix "/" -}}
{{- if and (include "nodeAgent.broker.enabled" .) (or (eq (clean $stateDir) $kubeletDir) (hasPrefix (printf "%s/" $kubeletDir) (clean $stateDir))) -}}
{{- fail (printf "gpuFaultWatcher.config.stateDir %q is inside uvolMountBroker.kubeletDir %q. With the broker in the same agent that directory is a Bidirectional mount, and a mount nested in it doubles on the host on every restart. Choose a directory outside it." $stateDir .Values.uvolMountBroker.kubeletDir) -}}
{{- end -}}
{{- clean $stateDir -}}
{{- end -}}
