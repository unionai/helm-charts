{{/*
Radar: a per-project helper that watches runs in this dataplane, groups repeated failures and
waste into issues, and explains them in the Union console. It is off by default (radar.enabled).
Customer data stays in this dataplane: issues, feedback and the agent's memory live in this
cluster's bucket, and the control plane only relays requests to the operator proxy.

These templates mirror the union-operator chart in unionai/cloud
(operator/deploy/helm/templates/radar/*), including every guard; a change here is a change there.
One difference: here the agent runs in a namespace of its own (radar-agent.namespace), and there it
runs in the release namespace.
*/}}

{{- define "radar.labels" -}}
{{ include "radar.selectorLabels" . }}
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "radar.selectorLabels" -}}
app: radar
{{- end -}}

{{/*
A Radar pod's labels: the chart-wide additionalPodLabels (Azure workload identity's
azure.workload.identity/use, for example), then the component's podLabels, then its own labels,
which win so the selectors still match. Radar has no component id on the operator side yet, so a
platform.union.ai/component from the user labels is dropped (as the inline leaseworker does),
not left to report Radar as another component (charts/CONVENTIONS.md). Takes
(list <root> <own labels> <podLabels>).
*/}}
{{- define "radar.podLabels" -}}
{{- $user := mustMergeOverwrite (deepCopy ((index . 0).Values.additionalPodLabels | default dict)) (deepCopy (index . 2 | default dict)) }}
{{- toYaml (mustMergeOverwrite (omit $user "platform.union.ai/component") (index . 1)) }}
{{- end -}}

{{/*
A Radar pod's annotations: the chart-wide additionalPodAnnotations, then its own, which win, so no
key appears twice. Takes (list <root> <own annotations>).
*/}}
{{- define "radar.podAnnotations" -}}
{{- $global := deepCopy ((index . 0).Values.additionalPodAnnotations | default dict) }}
{{- toYaml (mustMergeOverwrite $global (index . 1)) }}
{{- end -}}

{{/*
The chart-wide additionalPodEnvVars for a Radar container, without the names Radar sets itself
(RADAR_*, and Go's GOMEMLIMIT and GOMAXPROCS), so no name appears twice and Radar's value stays.
*/}}
{{- define "radar.additionalEnv" -}}
{{- range $k, $v := .Values.additionalPodEnvVars }}
{{- if not (or (hasPrefix "RADAR_" $k) (has $k (list "GOMEMLIMIT" "GOMAXPROCS"))) }}
- name: {{ $k }}
  value: {{ $v | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "radar-agent.labels" -}}
app: radar-agent
platform.union.ai/service-group: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
radar.auth.appId after the tpl that the runtime's clientId and the agent's RADAR_AGENT_FLYTE_CLIENT_ID
give it, so the guards check the app the pods use.
*/}}
{{- define "radar.appId" -}}
{{- tpl (.Values.radar.auth.appId | default "" | toString) . | trim -}}
{{- end -}}

{{/*
Fails the render when radar.auth.appId, as the pods get it (radar.appId), is one of the client ids
the operator's pods can use (radar.operatorAppIds). Takes (list <root> <what needs Radar's own app,
for the message> <radar.operatorAppIds parsed>).
*/}}
{{- define "radar.appIdNotOperator" -}}
{{- $app := include "radar.appId" (index . 0) }}
{{- $what := index . 1 }}
{{- range $id := index . 2 }}
{{- if eq (len $id) 1 }}
{{- fail (printf "radar: %s need radar.auth.appId to be Radar's own app, but %s takes its client id from valueFrom, which the chart cannot compare: set it with value, so the chart can compare it with radar.auth.appId" $what (index $id 0)) }}
{{- else if and $app (eq $app (index $id 1)) }}
{{- fail (printf "radar: %s need radar.auth.appId to be Radar's own app, but it is the operator's app (%s): create the Radar app (provisionctl) and set its id" $what (index $id 0)) }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
Every client id the operator's pods can use, as JSON [[<where>, <id>], ...]; all of them, not only
the one a loader keeps, so the compare fails closed. Takes (list <root> <radar.podEnv parsed>
<radar.loadedConfig parsed>):
- secrets.admin.clientId and config.union.auth.clientId after tpl;
- each clientId or appId leaf (any key case, - and _ ignored, at any depth) in every *.yaml file
  of the ConfigMaps the loaders read (operator, clusterresourcesync, leaseworker, propeller, pod
  webhook), from radar.loadedConfig, so config.configOverrides (config-overrides.yaml) and every
  other values path that reaches a file count;
- each variable of radar.podEnv whose name holds CLIENT_ID or APP_ID (any case, _ ignored), as
  [<where>] when it comes from valueFrom. Cloud workload identities are not OAuth apps and are left
  out: AZURE_CLIENT_ID and DEFAULT_IDENTITY_CLIENT_ID (azure-sdk-for-go azidentity v1.15.0
  azidentity.go:31, managed_identity_client.go:25; aws-sdk-go-v2 config v1.33.26 reads none).
*/}}
{{- define "radar.operatorAppIds" -}}
{{- $root := index . 0 }}
{{- $ids := list }}
{{- range $path := list "secrets.admin.clientId" "config.union.auth.clientId" }}
{{- $v := $root.Values }}
{{- range $p := splitList "." $path }}{{ if kindIs "map" $v }}{{ $v = get $v $p }}{{ else }}{{ $v = "" }}{{ end }}{{ end }}
{{- if and $v (not (kindIs "map" $v)) }}{{ $ids = append $ids (list $path (tpl (toString $v) $root | trim)) }}{{ end }}
{{- end }}
{{- $ids = concat $ids ((index . 2).ids | default list) }}
{{- range $p := index . 1 }}
{{- $e := index $p 1 }}
{{- if kindIs "map" $e }}
{{- $n := upper (replace "_" "" (toString $e.name)) }}
{{- if and (or (contains "CLIENTID" $n) (contains "APPID" $n)) (not (has $n (list "AZURECLIENTID" "DEFAULTIDENTITYCLIENTID"))) }}
{{- $where := printf "%s, variable %s" (index $p 0) $e.name }}
{{- if hasKey $e "valueFrom" }}{{ $ids = append $ids (list $where) }}
{{- else }}{{ $ids = append $ids (list $where (trim (toString ($e.value | default "")))) }}{{ end }}
{{- end }}
{{- end }}
{{- end }}
{{- toJson $ids }}
{{- end -}}

{{/*
radar.operatorAppIds' search of one parsed file. Takes (list <node> <path>).
*/}}
{{- define "radar.idLeaves" -}}
{{- $node := index . 0 }}
{{- $path := index . 1 }}
{{- $out := list }}
{{- if kindIs "map" $node }}
{{- range $k, $v := $node }}
{{- $p := ternary (printf "%s %s" $path $k) (printf "%s.%s" $path $k) (hasSuffix ":" $path) }}
{{- if or (kindIs "map" $v) (kindIs "slice" $v) }}
{{- $out = concat $out (include "radar.idLeaves" (list $v $p) | fromJsonArray | default list) }}
{{- else if and (has (lower (replace "_" "" (replace "-" "" $k))) (list "clientid" "appid")) (not (kindIs "invalid" $v)) }}
{{- $out = append $out (list $p (trim (toString $v))) }}
{{- end }}
{{- end }}
{{- else if kindIs "slice" $node }}
{{- range $i, $v := $node }}
{{- $out = concat $out (include "radar.idLeaves" (list $v (printf "%s[%d]" $path $i)) | fromJsonArray | default list) }}
{{- end }}
{{- end }}
{{- toJson $out }}
{{- end -}}

{{/*
config.union.connection after the tpl the runtime's config.yaml gives it (templates/radar/configmap.yaml),
as YAML: radar.keySpelling and the agent's RADAR_AGENT_FLYTE_ENDPOINT read it here.
*/}}
{{- define "radar.connection" -}}
{{- tpl (toYaml (dig "union" "connection" dict (.Values.config | default dict))) . -}}
{{- end -}}

{{- define "radar.org" -}}
{{- tpl .Values.orgName . -}}
{{- end -}}

{{/*
The agent's own namespace. Knative's controllers must write Deployments and Services where the
agent's Service is, and on the vendored path they get those rights only in work namespaces. Here
they get them beside the agent's own secrets only, not beside Radar's keys and the operator proxy.
*/}}
{{- define "radar-agent.namespace" -}}
{{- printf "%s-radar-agent" .Release.Namespace -}}
{{- end -}}

{{/*
Radar's agent's cluster-local address, through Knative's internal gateway.
*/}}
{{- define "radar-agent.url" -}}
http://radar-agent.{{ include "radar-agent.namespace" . }}.svc.cluster.local
{{- end -}}

{{/*
The operator proxy's radar section (proxy.radar in the operator ConfigMap), rendered whenever
radar.enabled. Must match the Radar runtime's settings (templates/radar/configmap.yaml). enabled
is what the proxy and the operator read: without it they do nothing of Radar's (unionai/cloud
operator/dataproxy/radar_register.go, operator/cmd/radar.go). Keys: RadarProxyConfig in
operator/dataproxy/config.go; tests/test-radar-operator-config.py checks them.
*/}}
{{- define "radar.proxyConfig" -}}
{{- $s := .Values.radar -}}
enabled: true
{{- with $s.signing.secretName }}
signingKeyPath: /etc/union/radar-signing/{{ $s.signing.key }}
{{- end }}
storageContainer: {{ $s.storageContainer | quote }}
{{- with $s.callerAuth.secretName }}
callerKeyPath: /etc/union/radar-caller/{{ $s.callerAuth.key }}
{{- end }}
{{- if $s.callerAuth.requireDigest }}
{{- /* Refuse caller assertions that do not bind the request body. */}}
requireDigest: true
{{- end }}
{{- /* Caller assertions must name this org and cluster. */}}
organization: {{ include "radar.org" . | quote }}
cluster: {{ include "getClusterName" . | quote }}
{{- /* The runtime deletes conversations past radar.config.retention.conversations, and the proxy
       hides and deletes them past this, so both take the value as the runtime loads it. */}}
{{- $retention := dig "retention" dict (include "radar.runtimeConfig" . | fromJson) }}
{{- if and (kindIs "map" $retention) (hasKey $retention "conversations") }}
conversationRetention: {{ $retention.conversations | toString | quote }}
{{- end }}
{{- if $s.agent.enabled }}
{{- /* Questions in the console go to Radar's agent in this cluster. */}}
agent:
  url: {{ include "radar-agent.url" . }}
  answerTimeout: {{ printf "%ds" ($s.agent.timeoutSeconds | int) }}
  awakeFor: {{ $s.agent.scaleDownDelay }}
  dailyQuestions: {{ $s.agent.dailyQuestions | int }}
  dailyDiagnoses: {{ $s.agent.dailyTrackedRuns | int }}
  {{- /* The agent's model and key as people save them in the console, read from this cluster's
         secret store; see templates/radar/_agent.tpl. */}}
  modelFromSecret: {{ include "radar.agent.modelFromConsole" . | eq "true" }}
  anthropicOnly: {{ include "radar.agent.anthropicOnly" . | eq "true" }}
  {{- /* "Keep Radar warm": minScale 1 or more wins over the console's setting; the requests
         price one running replica. */}}
  minScale: {{ $s.agent.minScale | default 0 | int }}
  {{- with ($s.agent.resources | default dict).requests }}
  requests:
    cpu: {{ .cpu | default "" | quote }}
    memory: {{ .memory | default "" | quote }}
  {{- end }}
{{- end }}
{{- end -}}

{{/*
The cloud signals of the cluster, as JSON {provider, storage, prefix}, each "", aws, gcp, azure or
unknown. provider is the provider value after tpl. storage is the storage the Radar runtime and the
loaders load, read from the rendered storage config (the radar ConfigMap's storage.yaml, the same
text: tpl of the storage helper), keys in any case as the loader reads them: type s3, or stow of
kind s3, without an endpoint or with an amazonaws.com one, is aws; stow azure is azure; stow
google is gcp; anything else (minio, S3 elsewhere, local, a stow kind that cannot be read) is
unknown. prefix is the scheme of the rendered metadata prefix: s3 aws;
abfs, abfss, azblob, wasb, wasbs azure; gs gcp; another scheme unknown.
*/}}
{{- define "radar.cloudSignals" -}}
{{- $provider := lower (tpl (.Values.provider | default "" | toString) .) | trim -}}
{{- if and $provider (not (has $provider (list "aws" "gcp" "azure"))) }}{{ $provider = "unknown" }}{{ end -}}
{{- $file := tpl (include "storage" .) . | fromYaml -}}
{{- $st := dict -}}
{{- range $k, $v := $file }}{{ if and (eq (lower $k) "storage") (kindIs "map" $v) }}{{ $st = $v }}{{ end }}{{ end -}}
{{- $storage := include "radar.storageCloud" $st -}}
{{- $scheme := lower (regexFind "^[A-Za-z0-9+.-]+://" (include "storage.metadata-prefix" .)) | trimSuffix "://" -}}
{{- $prefix := "" -}}
{{- if eq $scheme "s3" }}{{ $prefix = "aws" -}}
{{- else if has $scheme (list "abfs" "abfss" "azblob" "wasb" "wasbs") }}{{ $prefix = "azure" -}}
{{- else if eq $scheme "gs" }}{{ $prefix = "gcp" -}}
{{- else if $scheme }}{{ $prefix = "unknown" }}{{ end -}}
{{- dict "provider" $provider "storage" $storage "prefix" $prefix | toJson -}}
{{- end -}}

{{/*
radar.cloudSignals' cloud of one storage section (a map, keys in any case): aws, azure, gcp or unknown.
*/}}
{{- define "radar.storageCloud" -}}
{{- $st := . -}}
{{- $type := "" -}}
{{- $stow := dict -}}
{{- $connection := dict -}}
{{- range $k, $v := $st -}}
{{- if eq (lower $k) "type" }}{{ $type = lower (toString $v) | trim }}{{ end -}}
{{- if and (eq (lower $k) "stow") (kindIs "map" $v) }}{{ $stow = $v }}{{ end -}}
{{- if and (eq (lower $k) "connection") (kindIs "map" $v) }}{{ $connection = $v }}{{ end -}}
{{- end -}}
{{- $kind := "" -}}
{{- $stowConfig := dict -}}
{{- range $k, $v := $stow -}}
{{- if eq (lower $k) "kind" }}{{ $kind = lower (toString $v) | trim }}{{ end -}}
{{- if and (eq (lower $k) "config") (kindIs "map" $v) }}{{ $stowConfig = $v }}{{ end -}}
{{- end -}}
{{- /* The S3 endpoint: the stow config's for stow, the connection's for type s3. S3 is AWS only
       without one or with an AWS one; S3-compatible storage elsewhere (MinIO, Ceph, R2, OCI) has no
       deny of Radar's bucket the chart knows of, so it is unknown. */ -}}
{{- $endpoint := "" -}}
{{- range $k, $v := (ternary $stowConfig $connection (eq $type "stow")) }}{{ if eq (lower $k) "endpoint" }}{{ $endpoint = $v | default "" | toString | trim }}{{ end }}{{ end -}}
{{- $host := regexReplaceAll ":[0-9]+$" (regexReplaceAll "[/?#].*$" (regexReplaceAll "^[A-Za-z][A-Za-z0-9+.-]*://" $endpoint "") "") "" | lower | trimSuffix "." -}}
{{- $awsEndpoint := or (not $host) (regexMatch "(^|\\.)amazonaws\\.com(\\.cn)?$" $host) -}}
{{- $storage := "unknown" -}}
{{- if and (or (eq $type "s3") (and (eq $type "stow") (eq $kind "s3"))) $awsEndpoint }}{{ $storage = "aws" -}}
{{- else if and (eq $type "stow") (eq $kind "azure") }}{{ $storage = "azure" -}}
{{- else if and (eq $type "stow") (eq $kind "google") }}{{ $storage = "gcp" }}{{ end -}}
{{- $storage -}}
{{- end -}}

{{/*
The cluster's cloud, what Radar prices issues for (radar.config.detectors.cost.cloud): provider,
else gcp or azure from the storage or the metadata prefix (radar.cloudSignals). Empty when none says
(the Radar runtime then takes the price table's own cloud, AWS). Fails when provider names another
cloud than the storage's gcp or azure.
*/}}
{{- define "radar.cloud" -}}
{{- $s := include "radar.cloudSignals" . | fromJson -}}
{{- $fromStorage := "" -}}
{{- range $c := list $s.storage $s.prefix }}{{ if and (not $fromStorage) (has $c (list "gcp" "azure")) }}{{ $fromStorage = $c }}{{ end }}{{ end -}}
{{- $provider := ternary "" $s.provider (eq $s.provider "unknown") -}}
{{- /* provider wins over the storage settings, so a provider that names another cloud than the
       storage would price issues for the wrong cloud and skip the write guard on GCP and Azure. */ -}}
{{- if and $provider $fromStorage (ne $provider $fromStorage) -}}
{{- fail (printf "radar: provider is %s but the storage settings name %s: Radar prices issues and checks the bucket deny for one cloud. Correct provider or the storage settings" $provider $fromStorage) -}}
{{- end -}}
{{- $provider | default $fromStorage -}}
{{- end -}}

{{/*
The cloud the write guard checks the bucket deny for: gcp or azure when any signal says so, or
"unknown" when one cannot be told (fail closed: only AWS has the deny without
radar.storageDenyConfigured). "" for AWS. The guard checks radar.endpointEnv beside it: an
AWS endpoint variable in the pods' env makes S3 go elsewhere.
The operator and its proxy (which reads and writes Radar's storageContainer) load every file of
union-operator, so a storage section another file sets (config.configOverrides, any key case)
counts too, read alone: when its cloud is not the storage's, the cloud is unknown. A section
without type, stow or connection keys does not move the storage.
Takes (list <root> <radar.loadedConfig parsed>).
*/}}
{{- define "radar.denyCloud" -}}
{{- $root := index . 0 -}}
{{- $s := include "radar.cloudSignals" $root | fromJson -}}
{{- $cloud := include "radar.cloud" $root -}}
{{- $moved := false -}}
{{- range $st := (index . 1).storages | default list -}}
{{- $v := index $st 1 -}}
{{- $moves := not (kindIs "map" $v) -}}
{{- if kindIs "map" $v }}{{ range $k, $_ := $v }}{{ if has (lower $k) (list "type" "stow" "connection") }}{{ $moves = true }}{{ end }}{{ end }}{{ end -}}
{{- if and $moves (ne (include "radar.storageCloud" (ternary $v dict (kindIs "map" $v))) $s.storage) }}{{ $moved = true }}{{ end -}}
{{- end -}}
{{- if has $cloud (list "gcp" "azure") }}{{ $cloud -}}
{{- else if or $moved (has "unknown" (list $s.provider $s.storage $s.prefix)) }}unknown{{ end -}}
{{- end -}}

{{/*
The dataplane dataproxy's radar section (zero trust): it serves this cluster's Radar issues and
signs who the caller is for the operator proxy. Keys: RadarConfig in unionai/cloud
dataproxy/config/config.go, as the union-operator chart renders them
(operator/deploy/helm/templates/configmap.yaml); tests/test-radar-operator-config.py checks them.
*/}}
{{- define "radar.dataproxyConfig" -}}
{{- $s := .Values.radar -}}
enabled: true
clusterName: {{ include "getClusterName" . | quote }}
{{- with $s.callerAuth.secretName }}
callerKeyPath: /etc/union/radar-caller/{{ $s.callerAuth.key }}
{{- end }}
{{- /* The console's fix requests and decisions come in here, so the runtime's fix switch and orgs
       turn them on too, and authz checks the domain the runtime writes in. The values as the
       runtime reads them, after tpl. */}}
{{- $fix := include "radar.fix" . | fromYaml }}
{{- if include "radar.fixEnabled" . }}
fix:
  enabled: true
  orgs: {{ dig "orgs" list $fix | toJson }}
  developmentDomain: {{ include "radar.devDomain" . | quote }}
{{- end }}
{{- end -}}

{{/*
Radar's own config as the runtime loads it, as JSON: the radar section of config.yaml in the
rendered radar ConfigMap (templates/radar/configmap.yaml), so after the tpl and with the chart's
agent and cloud settings. Every reader of radar.config reads this, so a templated key or value
means to the guards what it means to the runtime. Fails when a file is not valid YAML, or when
another file or key case also sets radar.
*/}}
{{- define "radar.runtimeConfig" -}}
{{- $cm := include (print .Template.BasePath "/radar/configmap.yaml") . | fromYaml }}
{{- $radar := dict }}
{{- range $name, $data := ($cm.data | default dict) }}
{{- $file := fromYaml (toString $data) }}
{{- if hasKey $file "Error" }}
{{- fail (printf "radar: the runtime's %s is not valid YAML after the tpl of radar.config: %s" $name $file.Error) }}
{{- end }}
{{- range $k, $v := $file }}
{{- if and (eq (lower $k) "radar") (or (ne $name "config.yaml") (ne $k "radar")) }}
{{- fail (printf "radar: the runtime's %s sets %s outside radar.config, which Radar's guards check: remove it" $name $k) }}
{{- end }}
{{- end }}
{{- if eq $name "config.yaml" }}{{ $radar = get $file "radar" }}{{ end }}
{{- end }}
{{- toJson $radar }}
{{- end -}}

{{/*
Fails the render when a config file Radar's guards read has two keys in one mapping that differ
only in case, at any depth. The loaders (viper) fold keys to lower case and keep one of the two in
Go map order, so which one wins is random. Takes (list <node> <file for the message> <key path>).
*/}}
{{- define "radar.caseDups" -}}
{{- $node := index . 0 }}
{{- $where := index . 1 }}
{{- $path := index . 2 }}
{{- if kindIs "map" $node }}
{{- $seen := dict }}
{{- range $k, $v := $node }}
{{- $l := lower $k }}
{{- if hasKey $seen $l }}
{{- fail (printf "radar: %s%s and %s%s in %s differ only in case: the config loaders read keys in any case and keep one of the two at random. Keep one" $path (get $seen $l) $path $k $where) }}
{{- end }}
{{- $_ := set $seen $l $k }}
{{- include "radar.caseDups" (list $v $where (printf "%s%s." $path $k)) }}
{{- end }}
{{- else if kindIs "slice" $node }}
{{- range $i, $v := $node }}
{{- include "radar.caseDups" (list $v $where (printf "%s[%d]." (trimSuffix "." $path) $i)) }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
The keys templates/radar/configmap.yaml writes in the radar section from the values, as JSON (not
agent or detectors, which it merges into radar.config's). tests/test-radar-guards.sh checks the
list against the rendered ConfigMap with each of them on.
*/}}
{{- define "radar.ownKeys" -}}
{{- list "organization" "cluster" "storageContainer" "signingKeyPath" "enablePprof" | toJson -}}
{{- end -}}

{{/*
Fails the render when Radar's runtime config cannot be read one way: radar.config setting, in any
case, a key the chart writes in the radar section itself (templates/radar/configmap.yaml), which
would give the runtime that key twice (checked after the tpl the ConfigMap gives radar.config's
keys); a key the chart reads in another case (radar.keySpelling); or any other two keys that differ
only in case in the ConfigMap's files (radar.caseDups).
*/}}
{{- define "radar.runtimeConfigChecks" -}}
{{- $cm := include (print .Template.BasePath "/radar/configmap.yaml") . | fromYaml }}
{{- $user := tpl (toYaml (.Values.radar.config | default dict)) . | fromYaml }}
{{- range $k, $_ := $user }}
{{- range $own := include "radar.ownKeys" . | fromJsonArray }}
{{- if eq (lower $k) (lower $own) }}
{{- fail (printf "radar: remove radar.config.%s: the chart writes radar.%s itself from the values (radar.*, orgName, the cluster name), which Radar's guards check" $k $own) }}
{{- end }}
{{- end }}
{{- end }}
{{- include "radar.keySpelling" . }}
{{- range $name, $data := ($cm.data | default dict) }}
{{- include "radar.caseDups" (list (fromYaml (toString $data)) (printf "the radar ConfigMap's %s" $name) "") }}
{{- end }}
{{- end -}}

{{/*
radar.config.fix as the runtime reads it (radar.runtimeConfig), as YAML, so the dataproxy and the
agent read the values the runtime reads.
*/}}
{{- define "radar.fix" -}}
{{- $fix := dig "fix" dict (include "radar.runtimeConfig" . | fromJson) }}
{{- /* radar.keySpelling refuses a fix that is not a mapping. */}}
{{- if kindIs "map" $fix }}{{ toYaml $fix }}{{ end -}}
{{- end -}}

{{/*
The development domain, the only domain Radar starts runs in: radar.config.fix.developmentDomain, or
"development" when it is unset or empty, as the runtime's FixConfig.DevDomain (radar/config/fix.go
in unionai/cloud) reads it. The agent gets it as RADAR_AGENT_DEV_DOMAIN (radar_agent/config.py, same
default) and the zero-trust dataproxy as dataproxy.radar.fix.developmentDomain, so Ask and the
dataproxy's authz use the domain the runtime writes in.
*/}}
{{- define "radar.devDomain" -}}
{{- dig "developmentDomain" "" (include "radar.fix" . | fromYaml) | default "" | toString | trim | default "development" -}}
{{- end -}}

{{/*
"true" when a switch is on as strconv.ParseBool reads it (true, t, 1; false, f, 0, empty or null
are off). Anything else fails the render, so the chart, the dataproxy and the runtime cannot
disagree. Takes (list <value> <path for the message>). For a value as a loader reads it (from
radar.runtimeConfig or radar.loadedLeaves), which has had its tpl.
*/}}
{{- define "radar.parseBool" -}}
{{- $v := index . 0 }}
{{- $s := "" }}
{{- if not (kindIs "invalid" $v) }}{{ $s = toString $v | trim | lower }}{{ end }}
{{- if has $s (list "true" "t" "1") -}}
true
{{- else if not (has $s (list "" "false" "f" "0")) }}
{{- fail (printf "radar: %s is %q; write true or false" (index . 1) $s) }}
{{- end }}
{{- end -}}

{{/*
radar.parseBool of a values setting that its config file gets through tpl: the value after tpl.
Takes (list <value> <root> <path for the message>).
*/}}
{{- define "radar.isTrue" -}}
{{- $v := index . 0 }}
{{- if not (kindIs "invalid" $v) }}{{ $v = tpl (toString $v) (index . 1) }}{{ end }}
{{- include "radar.parseBool" (list $v (index . 2)) }}
{{- end -}}

{{/*
"true" when radar.config.fix.enabled turns fixes on, as the runtime reads it. The guards, the
dataproxy and radar.writes all read it here.
*/}}
{{- define "radar.fixEnabled" -}}
{{- include "radar.parseBool" (list (dig "enabled" nil (include "radar.fix" . | fromYaml)) "radar.config.fix.enabled") }}
{{- end -}}

{{/*
Fails the render when Radar's config spells a key of Radar's that the chart reads in another case,
or gives one of these sections as something other than a mapping. The runtime's config loader
matches keys in any case, so Fix.Enabled or connection.Host would reach it while the chart, which
reads the exact key, saw nothing. Each row is a path and the keys the chart reads or writes there
(the agent's: templates/radar/configmap.yaml). The radar.config rows read the config as the runtime
loads it (radar.runtimeConfig), so a key that a template writes is checked too. Namespace templates
are not here: radar.loadedConfig reads them from the rendered config files, in any case.
*/}}
{{- define "radar.keySpelling" -}}
{{- $roots := dict "radar.config" (include "radar.runtimeConfig" . | fromJson) "config.union.connection" (include "radar.connection" . | fromYaml) }}
{{- $rows := list
      (list "radar.config" "" (list "fix" "jobs" "agent" "retention" "detectors"))
      (list "radar.config" "agent" (list "enabled" "url" "dailyDiagnoses" "timeout"))
      (list "radar.config" "fix" (list "enabled" "orgs" "developmentDomain" "writer"))
      (list "radar.config" "fix.writer" (list "useRuntimeCredentials"))
      (list "radar.config" "retention" (list "conversations"))
      (list "radar.config" "detectors" (list "cost"))
      (list "radar.config" "detectors.cost" (list "cloud"))
      (list "config.union.connection" "" (list "host")) }}
{{- range $row := $rows }}
{{- $path := index $row 0 }}
{{- $m := get $roots $path }}
{{- range $p := compact (splitList "." (index $row 1)) }}
{{- $path = printf "%s.%s" $path $p }}
{{- if and (kindIs "map" $m) (hasKey $m $p) }}{{ $m = get $m $p }}{{ else }}{{ $m = first (list nil) }}{{ end }}
{{- if not (or (kindIs "map" $m) (kindIs "invalid" $m)) }}
{{- fail (printf "radar: %s is %q, not a mapping: the runtime cannot read it, so the chart does not guess (as the runtime loads it, after the tpl)" $path (toString $m)) }}
{{- end }}
{{- end }}
{{- if kindIs "map" $m }}
{{- range $k, $_ := $m }}
{{- range $want := index $row 2 }}
{{- if and (eq (lower $k) (lower $want)) (ne $k $want) }}
{{- fail (printf "radar: write %s.%s as %s.%s: the config loaders read keys in any case, but the chart reads only this spelling (as the runtime loads it, after the tpl)" $path $k $path $want) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
The Knative pods that may open connections to the agent: the activator (while it wakes), the
autoscaler (metrics) and the internal gateway, which is this chart's Envoy (app: gateway) on the
vendored path and Kourier's 3scale-kourier-gateway on the knative-operator path.
*/}}
{{- define "radar-agent.knativeApps" -}}
{{- $apps := .Values.radar.agent.networkPolicy.knativeApps -}}
{{- if not $apps -}}
{{- $gateway := ternary "gateway" "3scale-kourier-gateway" (eq (include "serving.useVendoredGateway" .) "true") -}}
{{- $apps = list "activator" "autoscaler" $gateway -}}
{{- end -}}
{{- toYaml $apps -}}
{{- end -}}

{{/*
"true" when the values ask for jobs: the job task's image (radar.jobs.image.repository), which the
runtime turns jobs on with, or a jobs section in Radar's config as the runtime loads it. Jobs are
not available in this chart, so the guards fail the render then (see radar.guards).
*/}}
{{- define "radar.jobs" -}}
{{- if or (dig "jobs" "image" "repository" "" (.Values.radar | default dict)) (hasKey (include "radar.runtimeConfig" . | fromJson) "jobs") -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when Radar is set up to write: fixes or jobs, turned on in any place the config can
say so (radar.config.fix.enabled, radar.config.jobs, radar.jobs.image.repository). Every guard that
protects writes keys off this, so no setting can turn writes on around them.
*/}}
{{- define "radar.writes" -}}
{{- if or (include "radar.fixEnabled" .) (include "radar.jobs" .) -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" on a serverless cluster, which runs tasks for many orgs. The serverless dataplane values mark
it in the cluster resource manager's config (clusterResourcesPrivate.app.isServerless), as a
boolean (radar.isTrue: --set-string ...=false is off). The rendered clusterresourcesync files count
too, in any key case (radar.loadedLeaves), and the cluster is serverless when either says so.
*/}}
{{- define "radar.serverless" -}}
{{- $crm := dig "config" dict (.Values.clusterresourcesync | default dict) -}}
{{- $on := list -}}
{{- $on = append $on (include "radar.isTrue" (list (dig "clusterResourcesPrivate" "app" "isServerless" nil $crm) $ "clusterresourcesync.config.clusterResourcesPrivate.app.isServerless")) -}}
{{- $on = append $on (include "radar.isTrue" (list (dig "cluster_resources" "isServerless" nil $crm) $ "clusterresourcesync.config.cluster_resources.isServerless")) -}}
{{- range $key := list "clusterresourcesprivate.app.isserverless" "cluster_resources.isserverless" -}}
{{- range $v := include "radar.loadedLeaves" (list $ "union-clusterresourcesync-config" $key) | fromJsonArray -}}
{{- $on = append $on (include "radar.parseBool" (list $v (printf "union-clusterresourcesync-config %s" $key))) -}}
{{- end -}}
{{- end -}}
{{- if has "true" $on }}true{{ end -}}
{{- end -}}

{{/*
"true" when templates/radar/networkpolicy-proxy.yaml renders. The template and the guard both use
this, so the guard checks the policy that is actually rendered.
*/}}
{{- define "radar.proxyNetworkPolicy.rendered" -}}
{{- if and .Values.radar.enabled (dig "proxyNetworkPolicy" "enabled" false .Values.radar) -}}
true
{{- end -}}
{{- end -}}

{{/*
The values a ConfigMap's files give a key, in any key case, as JSON (null where a parent or the
value is not what the loader can read). Takes (list <root> <ConfigMap name> <key in lower case>).
It renders the ConfigMap's template with the real values and radarInspect set in the context
(not in the values, so no setting can set it), which leaves out only the sections Radar writes
there (proxy.radar, dataproxy.radar): no Radar helper (this one's callers among them) runs inside
it, and a template in the values sees what it sees in the real render.
*/}}
{{- define "radar.loadedLeaves" -}}
{{- $root := index . 0 }}
{{- $name := index . 1 }}
{{- $keys := splitList "." (index . 2) }}
{{- $file := get (dict "union-operator" "operator/configmap.yaml" "union-clusterresourcesync-config" "clusterresourcesync/configmap.yaml") $name }}
{{- $ctx := dict "Values" $root.Values "Release" $root.Release "Chart" $root.Chart "Capabilities" $root.Capabilities "Template" $root.Template "Files" $root.Files "radarInspect" true }}
{{- $out := list }}
{{- range $doc := regexSplit "(?m)^---\\s*$" (include (print $root.Template.BasePath "/" $file) $ctx) -1 }}
{{- $cm := fromYaml $doc }}
{{- if eq (dig "metadata" "name" "" $cm) $name }}
{{- range $k, $data := ($cm.data | default dict) }}
{{- if hasSuffix ".yaml" $k }}
{{- $out = concat $out (include "radar.leavesAt" (list (fromYaml (toString $data)) $keys) | fromJsonArray | default list) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- toJson $out }}
{{- end -}}

{{/*
radar.loadedLeaves' search of one file: the values at <keys> (list <node> <keys>), null for a
present parent that is not a map.
*/}}
{{- define "radar.leavesAt" -}}
{{- $node := index . 0 }}
{{- $keys := index . 1 }}
{{- $out := list }}
{{- if not $keys }}
{{- $out = append $out $node }}
{{- else if kindIs "map" $node }}
{{- range $k, $v := $node }}
{{- if eq (lower $k) (first $keys) }}
{{- $out = concat $out (include "radar.leavesAt" (list $v (rest $keys)) | fromJsonArray | default list) }}
{{- end }}
{{- end }}
{{- else }}
{{- $out = append $out nil }}
{{- end }}
{{- toJson $out }}
{{- end -}}

{{/*
"true" when the loader's files set the key and every value they give it is true (the conservative
reading of a switch that relaxes a guard: a false, null or broken value anywhere counts as off,
whichever file the loader reads last). Takes radar.loadedLeaves' (list <root> <ConfigMap> <key>).
*/}}
{{- define "radar.loadedAllTrue" -}}
{{- $leaves := include "radar.loadedLeaves" . | fromJsonArray }}
{{- $on := gt (len $leaves) 0 }}
{{- range $v := $leaves }}
{{- if ne (lower (toString $v)) "true" }}{{ $on = false }}{{ end }}
{{- end }}
{{- if $on }}true{{ end }}
{{- end -}}

{{/*
Environment variables the operator, its proxy, the dataproxy and Radar's runtime read directly
(os.Getenv, not through a config file the guards check), as JSON: for each, the one entry the
chart sets ({} when the chart never sets it) and, for the guard's message, what the chart sets it
from. In unionai/cloud:
RADAR_SIGNING_ACCEPT_UNSIGNED_UNTIL radar/seal/seal.go:87 (accepts unsigned calls until then);
POD_NAMESPACE operator/cmd/root.go:320,1031, operator/dataproxy/reverse_proxy.go:473,
log_service.go:1504, spark_history_handler.go:24, operator/support/run.go:174;
POD_NAME operator/dataproxy/radar_service.go:212; CLUSTER_NAME dataproxy/service/hooks.go:475;
TUNNEL_TOKEN_FILE operator/cmd/tunnel.go:25. KUBERNETES_SERVICE_HOST and _PORT are not here:
clusters without kube-proxy set them for every pod, and the proxy reads them directly only for
jobs (operator/dataproxy/radar_job_netcheck.go:324), which this chart refuses.
*/}}
{{- define "radar.directEnv" -}}
{{- $unsigned := dict }}
{{- with .Values.radar.signing.acceptUnsignedUntil }}{{ $unsigned = dict "name" "RADAR_SIGNING_ACCEPT_UNSIGNED_UNTIL" "value" (toString .) }}{{ end }}
{{- dict
      "RADAR_SIGNING_ACCEPT_UNSIGNED_UNTIL" (dict "entry" $unsigned "from" "radar.signing.acceptUnsignedUntil, in the operator proxy and Radar's runtime only")
      "POD_NAMESPACE" (dict "entry" (dict "name" "POD_NAMESPACE" "valueFrom" (dict "fieldRef" (dict "fieldPath" "metadata.namespace"))) "from" "the pod's namespace (fieldRef metadata.namespace)")
      "POD_NAME" (dict "entry" (dict "name" "POD_NAME" "valueFrom" (dict "fieldRef" (dict "fieldPath" "metadata.name"))) "from" "the pod's name (fieldRef metadata.name)")
      "CLUSTER_NAME" (dict "entry" (dict "name" "CLUSTER_NAME" "valueFrom" (dict "secretKeyRef" (dict "name" "operator-cluster-name" "key" "cluster_name"))) "from" "the Secret operator-cluster-name")
      "TUNNEL_TOKEN_FILE" (dict "entry" dict "from" "")
    | toJson }}
{{- end -}}

{{/*
"true" unless the env entry (list <root> <entry>) names, in any case, a variable of radar.directEnv
and is not the entry the chart sets for it.
*/}}
{{- define "radar.directEnvAllowed" -}}
{{- $e := index . 1 }}
{{- $direct := include "radar.directEnv" (index . 0) | fromJson }}
{{- $name := upper (toString $e.name) }}
{{- if not (hasKey $direct $name) -}}
true
{{- else if and (get $direct $name).entry (eq (toJson $e) (toJson (get $direct $name).entry)) -}}
true
{{- end }}
{{- end -}}

{{/*
Environment variables that a config loader would read as config keys, as JSON
[[<where>, <name>], ...]. flytestdlib binds each config key to the variable named by the key in
upper case with "-" as "_" and the dots kept (flyte/flytestdlib/config/viper/viper.go:117, then
AutomaticEnv at :131), so RADAR.FIX.ENABLED sets radar.fix.enabled and NAMESPACE_MAPPING.TEMPLATE
sets namespace_mapping.template, beside the files the guards read. Every config key is nested,
so a name without a dot is never one; any name with a dot, in any case, counts. It reads the env
of the rendered Deployments whose loaders the guards check (the operator, its proxy, the
dataproxy, the leaseworkers, propeller, clusterresourcesync, the pod webhook) and the chart-wide
variables Radar's runtime and agent get (radar.additionalEnv). envFrom there counts too, as the
name "envFrom": the guards cannot see the names it brings. No chart value renders envFrom in these
Deployments, but additionalPodSpec reaches the whole pod spec of most of them (its containers or
initContainers would replace the chart's), so the rendered pods are read, not the values.
Variables the services read directly (radar.directEnv) count too, as [<where>, <name>, "direct"],
unless the entry is the one the chart sets. Called with (list $ <radar.podEnv parsed>).
*/}}
{{- define "radar.configEnv" -}}
{{- $ctx := index . 0 }}
{{- $found := list }}
{{- range $p := index . 1 }}
{{- $where := index $p 0 }}
{{- $e := index $p 1 }}
{{- if not (kindIs "map" $e) }}
{{- $found = append $found (list $where "envFrom") }}
{{- else if contains "." (toString $e.name) }}
{{- $found = append $found (list $where $e.name) }}
{{- else if not (include "radar.directEnvAllowed" (list $ctx $e)) }}
{{- $found = append $found (list $where $e.name "direct") }}
{{- end }}
{{- end }}
{{- toJson $found }}
{{- end -}}

{{/*
Every env entry of the pods whose config the guards check, as JSON [[<where>, <entry>], ...]: each
container and init container of the rendered Deployments of the operator, its proxy, the
dataproxy, the leaseworkers, propeller, clusterresourcesync and the pod webhook, and the
chart-wide variables Radar's runtime and agent get (radar.additionalEnv; their other variables
are the chart's own). envFrom counts as the entry "envFrom", whose names cannot be read.
*/}}
{{- define "radar.podEnv" -}}
{{- $found := list }}
{{- range $file := list "operator/deployment.yaml" "operator/deployment-proxy.yaml" "dataproxy/deployment.yaml" "leaseworker/deployment.yaml" "inline-leaseworker/deployment.yaml" "propeller/deployment.yaml" "clusterresourcesync/deployment.yaml" "webhook/deployment.yaml" }}
{{- range $doc := regexSplit "(?m)^---\\s*$" (include (print $.Template.BasePath "/" $file) $) -1 }}
{{- $obj := fromYaml $doc }}
{{- $pod := dig "spec" "template" "spec" dict $obj }}
{{- range $c := concat ($pod.containers | default list) ($pod.initContainers | default list) }}
{{- $where := printf "%s %s, container %s" $obj.kind (dig "metadata" "name" "" $obj) $c.name }}
{{- if $c.envFrom }}{{ $found = append $found (list $where "envFrom") }}{{ end }}
{{- range $e := $c.env | default list }}{{ $found = append $found (list $where $e) }}{{ end }}
{{- end }}
{{- end }}
{{- end }}
{{- range $e := include "radar.additionalEnv" $ | fromYamlArray }}
{{- $found = append $found (list "Radar's runtime and agent (additionalPodEnvVars)" $e) }}
{{- end }}
{{- toJson $found }}
{{- end -}}

{{/*
The first env variable of radar.podEnv that sends the AWS SDK (aws-sdk-go-v2 config, which stow's
S3 client uses: flyteorg/stow s3/config.go) to another S3 endpoint, or to a shared config file
that may name one, as "<where>: <name>", any key case. In aws-sdk-go-v2/config v1.33.26
env_config.go: AWS_ENDPOINT_URL (:76, read at :417), AWS_ENDPOINT_URL_<SERVICE> such as
AWS_ENDPOINT_URL_S3 (:706), AWS_CONFIG_FILE (:43), AWS_SHARED_CREDENTIALS_FILE (:41), AWS_PROFILE
(:38) and AWS_DEFAULT_PROFILE (:39), which pick a profile of a shared config file. Called with
radar.podEnv parsed.
*/}}
{{- define "radar.endpointEnv" -}}
{{- $hit := "" }}
{{- range $p := . }}
{{- $e := index $p 1 }}
{{- if and (not $hit) (kindIs "map" $e) }}
{{- $n := upper (toString $e.name) }}
{{- if or (regexMatch "^AWS_ENDPOINT_URL(_.+)?$" $n) (has $n (list "AWS_CONFIG_FILE" "AWS_SHARED_CREDENTIALS_FILE" "AWS_PROFILE" "AWS_DEFAULT_PROFILE")) }}
{{- $hit = printf "%s: %s" (index $p 0) $e.name }}
{{- end }}
{{- end }}
{{- end }}
{{- $hit -}}
{{- end -}}

{{/*
The loaders and the config sections each reads for task placement and secret stores, with the key
in lower case. A loader reads the files of all its ConfigMaps that render (each is mounted exactly
when it renders, Radar refusing singleNamespace); it counts when its first ConfigMap renders.
Without a string there the loader uses its default: {{ project }}-{{ domain }} for templates
(unionai/cloud operator/pkg/config/config.go:224, leaseworker/config/config.go:164, flyteadmin
namespace_mapping, which the proxy reads: operator/dataproxy/agent_handler.go:303), and for
secretStores the webhook's flyte (flyteplugins pluginmachinery/secret/config
DefaultSecretsNamespace). The proxy's own store default is "", with which its k8s store cannot
write, so checking flyte for it only refuses more. Propeller and the webhook read no namespace
template; the propeller ConfigMap is here for the webhook's store.
*/}}
{{- define "radar.loaders" -}}
- configMaps: [union-operator]
  templates: [operator.org.namespacetemplate]
  secretStores: [proxy.smconfig.k8sconfig.namespace]
- configMaps: [union-operator, union-clusterresourcesync-config]
  templates: [namespace_mapping.template]
- configMaps: [leaseworker]
  templates: [leaseworker.namespace-template]
  secretStores: [webhook.embeddedsecretmanagerconfig.k8sconfig.namespace]
- configMaps: [flyte-propeller-config]
  secretStores: [webhook.embeddedsecretmanagerconfig.k8sconfig.namespace]
- configMaps: [union-pod-webhook-config]
  secretStores: [webhook.embeddedsecretmanagerconfig.k8sconfig.namespace]
- configMaps: [union-clusterresourcesync-config]
  templates: [namespace_mapping.template]
{{- end -}}

{{/*
Where (list <node> <keys>) leads, matching each key in any case: "string" when it reaches a
string, "broken" when a key on the way is present but not a map or the last one not a string
(null, for example), "" when a key is missing. A broken path counts as the default although the
loader may keep another file's map (a later null does not replace a map; one in the first file
that sets the key does), so the rule refuses more, never less. Several spellings of one key give each result once.
*/}}
{{- define "radar.pathState" -}}
{{- $node := index . 0 }}
{{- $keys := index . 1 }}
{{- if not $keys }}
{{- ternary "string" "broken" (kindIs "string" $node) }}
{{- else if kindIs "map" $node }}
{{- range $k, $v := $node }}
{{- if eq (lower $k) (first $keys) }}{{ include "radar.pathState" (list $v (rest $keys)) }}{{ end }}
{{- end }}
{{- else }}broken
{{- end }}
{{- end -}}

{{/*
What the operator, its proxy, the leaseworker, propeller, the pod webhook and clusterresourcesync
read from their config files, as JSON {"templates": [[<where>, <template>], ...], "buckets": [...],
"secretStores": [...]} (each entry [<where>, <value>]).
It renders their ConfigMaps and reads each *.yaml file in them as its loader does, so every values
path that reaches a file (namespace_mapping, leaseworker.config and raw_config, config.configOverrides,
config.k8s, config.admin, config.core, ...) is covered, at any depth and in any key case, as the
loaders read keys.
- templates: namespaceTemplate and namespace-template (operator.org, the leaseworker, the image
  builder's org depot), and namespace_mapping.template (propeller, clusterresourcesync, the proxy).
  The operator puts apps (user code) in operator.org.namespaceTemplate (unionai/cloud
  operator/apps/controller.go AppNamespace); the others place tasks. A key whose value is not a
  string (null, for example) is the loader's default, {{ project }}-{{ domain }}, and is recorded as "".
- buckets: the buckets task pods write. The container of each storage and fastRegistrationStorage
  block (storage.custom.container included), and the bucket of each URL in a key that ends in
  prefix (rawoutput-prefix, metadataBucketPrefix, ...), as radar.bucketName gives them.
- secretStores: each k8sConfig.namespace (the proxy's smConfig, the webhook's
  embeddedSecretManagerConfig), recorded as "" when it is not a string. It is checked whatever
  the store's type: for AWS, GCP or Azure stores the value has no effect, so this only refuses more.
Each section in radar.loaderSections that no file sets to a string is recorded too, as "" (the
loader's default), however the values remove it (null key, null or missing parent).
A ConfigMap or file that does not parse fails the render, as its loader would not start.
Variables named like config keys (NAMESPACE_MAPPING.TEMPLATE) are refused (radar.configEnv).
Known limits: config that reaches a loader outside these ConfigMaps (flytepropeller.extraArgs, another
flytepropeller.configPath, operator.additionalVolumes mounted in a config directory) is not read.
Nor is the raw output path a v2 run takes from the control plane (the org's raw data settings), so
Radar's bucket must also stay out of those.
*/}}
{{- define "radar.loadedConfig" -}}
{{- $found := dict "templates" list "buckets" list "secretStores" list "ids" list "storages" list }}
{{- $filesBy := dict }}
{{- range $file := list "operator/configmap.yaml" "clusterresourcesync/configmap.yaml" "leaseworker/configmap.yaml" "propeller/configmap.yaml" "webhook/configmap.yaml" }}
{{- range $doc := regexSplit "(?m)^---\\s*$" (include (print $.Template.BasePath "/" $file) $) -1 }}
{{- $cm := fromYaml $doc }}
{{- if and (trim $doc) (hasKey $cm "Error") }}
{{- fail (printf "radar: a document of %s does not parse, so Radar's guards cannot check it: %s" $file $cm.Error) }}
{{- end }}
{{- /* union-clusterresource-template holds resource templates, not config. */}}
{{- if and (eq (toString $cm.kind) "ConfigMap") (ne (dig "metadata" "name" "" $cm) "union-clusterresource-template") }}
{{- $files := list }}
{{- range $key, $data := ($cm.data | default dict) }}
{{- if hasSuffix ".yaml" $key }}
{{- $parsed := fromYaml (toString $data) }}
{{- if hasKey $parsed "Error" }}
{{- fail (printf "radar: ConfigMap %s, %s does not parse, so Radar's guards cannot check it: %s" $cm.metadata.name $key $parsed.Error) }}
{{- end }}
{{- include "radar.caseDups" (list $parsed (printf "ConfigMap %s, %s" $cm.metadata.name $key) "") }}
{{- $files = append $files $parsed }}
{{- $where := printf "ConfigMap %s, %s:" $cm.metadata.name $key }}
{{- $in := include "radar.configIn" (list $parsed $where) | fromJson }}
{{- $_ := set $found "ids" (concat $found.ids (include "radar.idLeaves" (list $parsed $where) | fromJsonArray | default list)) }}
{{- if eq $cm.metadata.name "union-operator" }}
{{- range $k, $v := $parsed }}{{ if eq (lower $k) "storage" }}{{ $_ := set $found "storages" (append $found.storages (list (printf "%s %s" $where $k) $v)) }}{{ end }}{{ end }}
{{- end }}
{{- with $in.templates }}{{ $_ := set $found "templates" (concat $found.templates .) }}{{ end }}
{{- with $in.buckets }}{{ $_ := set $found "buckets" (concat $found.buckets .) }}{{ end }}
{{- with $in.secretStores }}{{ $_ := set $found "secretStores" (concat $found.secretStores .) }}{{ end }}
{{- end }}
{{- end }}
{{- $_ := set $filesBy $cm.metadata.name $files }}
{{- end }}
{{- end }}
{{- end }}
{{- /* A section its loader reads that no file of its ConfigMaps sets to a string, or that a file
       breaks: the loader may use its default, recorded as "". */}}
{{- range $loader := include "radar.loaders" $ | fromYamlArray }}
{{- if hasKey $filesBy (first $loader.configMaps) }}
{{- $files := list }}
{{- $names := list }}
{{- range $name := $loader.configMaps }}
{{- if hasKey $filesBy $name }}
{{- $files = concat $files (get $filesBy $name) }}
{{- $names = append $names $name }}
{{- end }}
{{- end }}
{{- range $kind := list "templates" "secretStores" }}
{{- range $key := get $loader $kind | default list }}
{{- $states := "" }}
{{- range $f := $files }}
{{- $states = print $states (include "radar.pathState" (list $f (splitList "." $key))) }}
{{- end }}
{{- if or (not (contains "string" $states)) (contains "broken" $states) }}
{{- $_ := set $found $kind (append (get $found $kind) (list (printf "ConfigMap %s: %s (unset, the loader's default)" (join " + " $names) $key) "")) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- toJson $found }}
{{- end -}}

{{/*
radar.loadedConfig's search of one parsed file. Takes (list <node> <path>).
*/}}
{{- define "radar.configIn" -}}
{{- $node := index . 0 }}
{{- $path := index . 1 }}
{{- $t := list }}
{{- $b := list }}
{{- $s := list }}
{{- $children := list }}
{{- if kindIs "map" $node }}
{{- range $k, $v := $node }}
{{- $p := ternary (printf "%s %s" $path $k) (printf "%s.%s" $path $k) (hasSuffix ":" $path) }}
{{- $lk := lower $k }}
{{- if has $lk (list "namespacetemplate" "namespace-template") }}
{{- $t = append $t (list $p (ternary $v "" (kindIs "string" $v))) }}
{{- end }}
{{- if and (hasSuffix "prefix" (lower (replace "_" "" (replace "-" "" $k)))) (kindIs "string" $v) (contains "://" $v) }}
{{- $b = append $b (list $p (include "radar.bucketName" $v)) }}
{{- end }}
{{- if kindIs "map" $v }}
{{- range $k2, $v2 := $v }}
{{- if and (eq $lk "namespace_mapping") (eq (lower $k2) "template") }}
{{- $t = append $t (list (printf "%s.%s" $p $k2) (ternary $v2 "" (kindIs "string" $v2))) }}
{{- end }}
{{- if and (eq $lk "k8sconfig") (eq (lower $k2) "namespace") }}
{{- $s = append $s (list (printf "%s.%s" $p $k2) (ternary $v2 "" (kindIs "string" $v2))) }}
{{- end }}
{{- if and (has $lk (list "storage" "fastregistrationstorage")) (eq (lower $k2) "container") (kindIs "string" $v2) }}
{{- $b = append $b (list (printf "%s.%s" $p $k2) (include "radar.bucketName" $v2)) }}
{{- end }}
{{- end }}
{{- end }}
{{- if or (kindIs "map" $v) (kindIs "slice" $v) }}
{{- $children = append $children (list $v $p) }}
{{- end }}
{{- end }}
{{- else if kindIs "slice" $node }}
{{- range $i, $v := $node }}
{{- $children = append $children (list $v (printf "%s[%d]" $path $i)) }}
{{- end }}
{{- end }}
{{- range $c := $children }}
{{- $in := include "radar.configIn" $c | fromJson }}
{{- with $in.templates }}{{ $t = concat $t . }}{{ end }}
{{- with $in.buckets }}{{ $b = concat $b . }}{{ end }}
{{- with $in.secretStores }}{{ $s = concat $s . }}{{ end }}
{{- end }}
{{- toJson (dict "templates" $t "buckets" $b "secretStores" $s) }}
{{- end -}}

{{/*
A bucket or container name as the stores compare it: lower case, without a scheme or a path.
s3://b/x, gs://b/x and b give b. Azure: abfs[s]://c@account.dfs.core.windows.net/x and
wasb[s]://c@account.blob.core.windows.net/x give c, and so does
https://account.blob.core.windows.net/c/x (the container is the first path segment).
Limit: other http(s) URLs (S3 path style https://s3.amazonaws.com/b/x, MinIO http://minio:9000/b/x)
give the host, not the bucket. The chart's Flyte prefixes use s3:// or gs://.
*/}}
{{- define "radar.bucketName" -}}
{{- $s := lower (trim (toString .)) }}
{{- if regexMatch "^https?://[^/]+\\.(blob|dfs)\\.core\\.windows\\.net/" $s }}
{{- regexReplaceAll "^https?://[^/]+/([^/]*).*$" $s "${1}" -}}
{{- else }}
{{- regexReplaceAll "@.*$" (regexReplaceAll "/.*$" (regexReplaceAll "^[a-z0-9+.-]+://" $s "") "") "" -}}
{{- end }}
{{- end -}}

{{/*
Radar's boolean switches in the values, as JSON. The securityContext booleans are not here: the
chart passes them to Kubernetes, which reads them as booleans.
*/}}
{{- define "radar.switches" -}}
{{- list "radar.enabled" "radar.enablePprof" "radar.runtimeNetworkPolicy.enabled" "radar.serviceAccount.create" "radar.callerAuth.requireDigest" "radar.proxyNetworkPolicy.enabled" "radar.storageDenyConfigured" "radar.agent.enabled" "radar.agent.namespace.create" "radar.agent.model.refusalFallback" "radar.agent.readLogs" "radar.agent.networkPolicy.enabled" "radar.agent.networkPolicy.egress.enabled" | toJson -}}
{{- end -}}

{{/*
Fails the render when Radar's settings are unsafe or inconsistent. Fixes and jobs act on objects
other processes write and hold write credentials, so they need everything the security review asks
for (unionai/cloud radar/README.md, Security).
*/}}
{{- define "radar.guards" -}}
{{- if .Values.radar.enabled }}
{{- /* Radar's templates test these switches as Go templates do, where any string but "" is true,
       so a quoted "false" (--set-string) would turn on what it means to turn off. They must be
       booleans. tests/test-radar-guards.sh checks that the list holds every boolean under radar
       in values.yaml. */}}
{{- range $path := include "radar.switches" . | fromJsonArray }}
{{- $v := $.Values }}
{{- range $p := splitList "." $path }}
{{- if and (kindIs "map" $v) (hasKey $v $p) }}{{ $v = get $v $p }}{{ else }}{{ $v = first (list nil) }}{{ end }}
{{- end }}
{{- if not (or (kindIs "bool" $v) (kindIs "invalid" $v)) }}
{{- fail (printf "radar: %s is %q; write true or false, not a string (Radar's templates read any string but \"\" as true)" $path (toString $v)) }}
{{- end }}
{{- end }}
{{- if not (include "radar.org" .) }}
{{- fail "radar: needs orgName (global.ORG_NAME): Radar's issues and the caller assertions the operator proxy checks name the organization" }}
{{- end }}
{{- /* The caller key is per cluster. On a cluster shared by many orgs, the operator proxy could
       not tell one org's signed calls from another's key, so Radar stays off there until caller
       keys are per org. */}}
{{- if include "radar.serverless" . }}
{{- fail "radar: Radar cannot run on a serverless (multi-org) cluster yet: caller keys are per cluster, not per org. Leave radar.enabled off" }}
{{- end }}
{{- /* Tasks never share a namespace with Radar's signing, caller and model keys, Radar's app
       secrets and service account, or the operator proxy: a task pod can mount any Secret and
       name any service account of its own namespace, and every pod there passes a policy that
       admits the namespace. In single-namespace mode (singleNamespace, or its older name low_privilege,
       true or unset) tasks run in the release namespace, so Radar stays off; so does a namespace template that
       sends every task to the release namespace, the agent's namespace or a secret store namespace
       (the proxy's is where the console saves the agent's model key). */}}
{{- include "radar.runtimeConfigChecks" . }}
{{- /* The runtime's agent section turns the agent on and names its URL, so it comes only with
       radar.agent, whose guards (signing key, view-only app, app serving, model) then apply. */}}
{{- if and (not .Values.radar.agent.enabled) (include "radar.parseBool" (list (dig "agent" "enabled" nil (include "radar.runtimeConfig" . | fromJson)) "radar.config.agent.enabled")) }}
{{- fail "radar: radar.config.agent.enabled needs radar.agent.enabled: the agent is set up with radar.agent, so its guards apply. Remove radar.config.agent.enabled or turn on radar.agent" }}
{{- end }}
{{- /* Radar's sections of the proxy's config (proxy.radar, dataproxy.radar) come only from radar.*
       values, which the guards check. Rendered with Radar off (radar.loadedLeaves), the
       union-operator files hold none, so any there came from elsewhere (config.configOverrides,
       config.proxy, ...) and could set what the guards do not see (proxy.radar.agent.url). */}}
{{- range $section := list "proxy.radar" "dataproxy.radar" }}
{{- if include "radar.loadedLeaves" (list $ "union-operator" $section) | fromJsonArray }}
{{- fail (printf "radar: the union-operator config sets %s outside radar.* values (config.configOverrides or another config value, in some key case). Radar's settings for the operator proxy come only from radar.* values, which Radar's guards check: remove it" $section) }}
{{- end }}
{{- end }}
{{- /* radar.podEnv renders the loader Deployments, so it is read once for both checks. */}}
{{- $podEnv := include "radar.podEnv" . | fromJsonArray }}
{{- with include "radar.configEnv" (list . $podEnv) | fromJsonArray }}
{{- $e := first . }}
{{- if eq (len $e) 3 }}
{{- $from := (get (include "radar.directEnv" $ | fromJson) (upper (index $e 1))).from }}
{{- $why := "the chart never sets it, and the service would act on it around Radar's guards" }}
{{- if $from }}{{ $why = printf "the chart sets it itself, from %s" $from }}{{ end }}
{{- fail (printf "radar: %s sets the environment variable %s, which the service reads directly (it is not in a config file the guards check). Remove it: %s" (index $e 0) (index $e 1) $why) }}
{{- end }}
{{- if eq (index $e 1) "envFrom" }}
{{- fail (printf "radar: %s takes environment variables from envFrom, whose names Radar's guards cannot check (flytestdlib reads a dotted name such as RADAR.FIX.ENABLED as a config key). Set them with env, or leave radar.enabled off" (index $e 0)) }}
{{- end }}
{{- fail (printf "radar: %s sets the environment variable %s, which the config loader reads as the config key %s, so it would bypass Radar's guards, which check the config files. Set it in the chart's config values instead (or leave radar.enabled off)" (index $e 0) (index $e 1) (lower (index $e 1))) }}
{{- end }}
{{- if include "singleNamespace" . }}
{{- fail (printf "radar: Radar needs tasks in namespaces of their own (singleNamespace: false; low_privilege is its older name). In single-namespace mode tasks run in %s beside Radar's signing, caller and model keys and the operator proxy, and a task could read them. Leave radar.enabled off" .Release.Namespace) }}
{{- end }}
{{- /* Each namespace template in the config files the operator, its proxy, the leaseworker,
       propeller and clusterresourcesync load (radar.loadedConfig), however the values
       put it there, and the loaders' defaults where the config leaves a section unset
       (radar.loaderSections). Each placeholder ({{ project }}, {{ domain }}) stands for any project
       or domain name, so a template fails when some project or domain makes it the release
       namespace, the agent's namespace or a secret store namespace (project union, domain
       production gives union-production). */}}
{{- $loaded := include "radar.loadedConfig" . | fromJson }}
{{- $templates := $loaded.templates | default list }}
{{- /* The namespaces tasks must never reach: the release namespace, the agent's namespace and
       each secret store namespace (k8sConfig.namespace: the proxy's smConfig, where the console
       saves the agent's model key, and the webhook's embeddedSecretManagerConfig). "" is checked as
       flyte, the webhook's default (see radar.loaderSections for the proxy's). */}}
{{- $namespaces := list (list .Release.Namespace "the release namespace, beside Radar's keys and the operator proxy") }}
{{- if .Values.radar.agent.enabled }}
{{- $namespaces = append $namespaces (list (include "radar-agent.namespace" .) "the agent's namespace, beside the Radar app's secret and the agent's model keys") }}
{{- end }}
{{- range $store := $loaded.secretStores | default list }}
{{- $namespaces = append $namespaces (list (index $store 1 | toString | trim | default "flyte") (printf "a secret store namespace (%s)" (index $store 0))) }}
{{- end }}
{{- $placeholder := "\\{\\{[^}]*\\}\\}" }}
{{- range $t := $templates }}
{{- $source := index $t 0 }}
{{- $taskNamespace := index $t 1 | toString | trim }}
{{- if not $taskNamespace }}
{{- $taskNamespace = "{{ project }}-{{ domain }}" }}
{{- end }}
{{- $literals := list }}
{{- range (regexSplit $placeholder $taskNamespace -1) }}
{{- $literals = append $literals (regexQuoteMeta .) }}
{{- end }}
{{- $pattern := printf "^%s$" (join "[a-z0-9-]+" $literals) }}
{{- range $n := $namespaces }}
{{- $ns := index $n 0 }}
{{- if regexMatch $pattern $ns }}
{{- /* A loader's default needs the way to set it. */}}
{{- $hint := "" }}
{{- if contains "(unset, the loader's default)" (print $source (index $n 1)) }}
{{- if and (contains "union-operator" $source) (contains "namespace_mapping.template" $source) }}
{{- $hint = " The operator proxy reads namespace_mapping from union-operator and, when clusterresourcesync is on, from its ConfigMap: set config.configOverrides.namespace_mapping.template, or turn clusterresourcesync on." }}
{{- else }}
{{- $hint = " That key is unset, so the loader uses its default: set it in that ConfigMap's config (for union-operator, config.configOverrides)." }}
{{- end }}
{{- end }}
{{- if regexMatch $placeholder $taskNamespace }}
{{- fail (printf "radar: Radar needs tasks in namespaces of their own, but %s %s puts a project's tasks in %s for some project or domain name: %s. Use a template no project or domain can turn into %s (a fixed prefix such as tasks-{{ project }}-{{ domain }}), or leave radar.enabled off.%s" $source $taskNamespace $ns (index $n 1) $ns $hint) }}
{{- end }}
{{- fail (printf "radar: Radar needs tasks in namespaces of their own, but %s puts every task in %s: %s. Use a template per project and domain, or leave radar.enabled off.%s" $source $ns (index $n 1) $hint) }}
{{- end }}
{{- end }}
{{- end }}
{{- $config := include "radar.runtimeConfig" . | fromJson }}
{{- /* Jobs are not available in this chart. A job needs a cloud credential made for it alone, the
       jobs network check and Radar's model relay, which only the union-operator chart in
       unionai/cloud has. A shared job identity on a service account any task can name (the design
       the union-operator chart removed) would let a task read and change every project's jobs. The
       runtime turns jobs on whenever it has a job image, so radar.config.jobs, which would reach
       the runtime around these guards, is refused too. */}}
{{- if hasKey $config "jobs" }}
{{- fail "radar: remove radar.config.jobs: jobs are not available in this chart yet, and the runtime would turn them on around the chart's guards" }}
{{- end }}
{{- if include "radar.jobs" . }}
{{- fail "radar: jobs are not available in this chart yet: each job needs its own cloud credential, the jobs network check and Radar's model relay, which only the union-operator chart (unionai/cloud) has. Leave radar.jobs.image.repository empty" }}
{{- end }}
{{- /* The proxy NetworkPolicy admits named pods only. The chart's ingress routes to the proxy, so
       its controller must be admitted: the chart's own ingress-nginx is, by its name label in the
       release namespace; any other, or the chart's under another name or namespace, is listed in
       radar.proxyNetworkPolicy.from. */}}
{{- $nginx := index .Values "ingress-nginx" | default dict }}
{{- /* As ingress-nginx's own helpers make them (ingress-nginx.name, ingress-nginx.namespace), with
       no tpl. */}}
{{- $nginxNamespace := toString ($nginx.namespaceOverride | default .Release.Namespace) | trunc 63 | trimSuffix "-" }}
{{- $nginxName := toString ($nginx.nameOverride | default "ingress-nginx") | trunc 63 | trimSuffix "-" }}
{{- $nginxAdmitted := and $nginx.enabled (eq $nginxNamespace .Release.Namespace) (eq $nginxName "ingress-nginx") }}
{{- if and (include "radar.proxyNetworkPolicy.rendered" .) .Values.ingress.enabled (not $nginxAdmitted) (not .Values.radar.proxyNetworkPolicy.from) }}
{{- fail "radar: the proxy NetworkPolicy admits named pods only, and ingress.enabled routes to the operator proxy: list the ingress controller in radar.proxyNetworkPolicy.from (e.g. its namespace), or turn on the chart's ingress-nginx without ingress-nginx.nameOverride or ingress-nginx.namespaceOverride" }}
{{- end }}
{{- /* Radar's bucket is for objects task pods cannot write, so it is never one of the buckets
       they write (radar.loadedConfig buckets: the storage containers and the buckets of the
       metadata, raw output and other prefixes in the loaded config). */}}
{{- with .Values.radar.storageContainer }}
{{- $radarBucket := include "radar.bucketName" . }}
{{- range $b := prepend ($loaded.buckets | default list) (list "storage.metadata-prefix" (include "radar.bucketName" (include "storage.metadata-prefix" $))) }}
{{- if eq $radarBucket (index $b 1) }}
{{- fail (printf "radar: radar.storageContainer %s is a bucket task pods write (%s). Use a bucket of Radar's own that user task roles cannot reach" $radarBucket (index $b 0)) }}
{{- end }}
{{- end }}
{{- end }}
{{- /* Radar's pods (the runtime, through an allow list) and the operator proxy and dataproxy that
       hold its keys must not share the node's network, PID or IPC namespaces: a host-network pod is
       outside the proxy NetworkPolicy on many network plugins, and the others expose its memory.
       additionalPodSpec reaches the proxy and the dataproxy whole. */}}
{{- range $field := list "hostNetwork" "hostPID" "hostIPC" }}
{{- if eq (lower (toString (get ($.Values.additionalPodSpec | default dict) $field))) "true" }}
{{- fail (printf "radar: additionalPodSpec.%s puts the operator proxy and the dataproxy, which hold Radar's keys, in the node's namespaces, outside the proxy NetworkPolicy. Remove it, or leave radar.enabled off" $field) }}
{{- end }}
{{- end }}
{{- /* additionalPodSpec goes into the pod spec of the operator, its proxy, the dataproxy and the
       config loaders whole: containers or initContainers would replace their containers, whose
       env and envFrom the guards check, and volumes would replace the config volumes the guards
       read. */}}
{{- range $k, $_ := ($.Values.additionalPodSpec | default dict) }}
{{- if has (lower $k) (list "containers" "initcontainers" "volumes") }}
{{- fail (printf "radar: additionalPodSpec.%s would replace the %s of the operator proxy, the dataproxy and the config loaders, which Radar's guards check. Remove it, or leave radar.enabled off" $k $k) }}
{{- end }}
{{- end }}
{{- if and .Values.radar.signing.acceptUnsignedUntil (not .Values.radar.storageContainer) }}
{{- fail "radar: radar.signing.acceptUnsignedUntil needs radar.storageContainer; in the metadata bucket a task pod could plant unsigned objects during the window" }}
{{- end }}
{{- if and .Values.radar.storageContainer (not (include "radar.loadedAllTrue" (list . "union-operator" "storage.enable-multicontainer"))) }}
{{- fail "radar: radar.storageContainer needs storage.enableMultiContainer (enable-multicontainer: true in every union-operator file, config.configOverrides included), or Radar cannot reach its bucket" }}
{{- end }}
{{- /* Without a caller key the operator proxy refuses every call but its agent's, so Radar's pages
       show it as not set up; a cluster whose key comes on a later sync still renders. The proxy
       NetworkPolicy admits only the proxy's own callers. Radar needs one of the two, whatever
       else is on. */}}
{{- if and (not .Values.radar.callerAuth.secretName) (not (include "radar.proxyNetworkPolicy.rendered" .)) }}
{{- fail "radar: Radar needs radar.callerAuth.secretName or radar.proxyNetworkPolicy.enabled, so a pod that reaches the operator proxy cannot read every project's issues" }}
{{- end }}
{{- /* Both app checks below compare with the same ids, so they are read once. */}}
{{- $opIds := list }}
{{- if or (include "radar.writes" .) .Values.radar.agent.enabled }}
{{- $opIds = include "radar.operatorAppIds" (list . $podEnv $loaded) | fromJsonArray }}
{{- end }}
{{- if include "radar.writes" . }}
{{- /* Only AWS has a deny on Radar's bucket for every other identity and a role of its own for
       job pods. Elsewhere a later broad grant to a task identity would reach Radar's objects,
       so writes stay off unless the values say the deny in radar/README.md (Radar's bucket,
       step 4) is in place. */}}
{{- $cloud := include "radar.denyCloud" (list . $loaded) }}
{{- with include "radar.endpointEnv" $podEnv }}
{{- if not $.Values.radar.storageDenyConfigured }}
{{- fail (printf "radar: fixes and jobs need radar.storageDenyConfigured here: %s can send S3 to another endpoint or shared config file (aws-sdk-go-v2), so the chart cannot tell the cloud of Radar's bucket, and only AWS has Radar's bucket deny for other identities. Remove the variable, or set the deny in radar/README.md (Radar's bucket) and radar.storageDenyConfigured" .) }}
{{- end }}
{{- end }}
{{- if and (eq $cloud "unknown") (not .Values.radar.storageDenyConfigured) }}
{{- fail "radar: fixes and jobs need radar.storageDenyConfigured here: the chart cannot tell the cloud of the storage (provider, the rendered storage config, a storage section in the operator's config files such as config.configOverrides, the metadata prefix, the AWS endpoint variables in the pods' env), and only AWS has Radar's bucket deny for other identities. Set the deny in radar/README.md (Radar's bucket) and radar.storageDenyConfigured, or leave them off" }}
{{- else if and $cloud (not .Values.radar.storageDenyConfigured) }}
{{- fail (printf "radar: fixes and jobs are not available on %s yet: Radar's bucket has no deny for other identities. Set the deny in radar/README.md (Radar's bucket) and radar.storageDenyConfigured, or leave them off" $cloud) }}
{{- end }}
{{- if not (include "radar.appId" .) }}
{{- fail "radar: fixes and jobs need radar.auth.appId (the cluster's Radar app), not the operator's app" }}
{{- end }}
{{- include "radar.appIdNotOperator" (list . "fixes and jobs" $opIds) }}
{{- if not .Values.radar.signing.secretName }}
{{- fail "radar: fixes and jobs need radar.signing.secretName, so a task pod cannot forge approvals" }}
{{- end }}
{{- if .Values.radar.signing.acceptUnsignedUntil }}
{{- fail "radar: fixes and jobs stay off while radar.signing.acceptUnsignedUntil keeps unsigned objects readable" }}
{{- end }}
{{- if not .Values.radar.callerAuth.secretName }}
{{- fail "radar: fixes and jobs need radar.callerAuth.secretName, so the operator proxy can check who the dataproxy says is calling" }}
{{- end }}
{{- if not .Values.radar.storageContainer }}
{{- fail "radar: fixes and jobs need radar.storageContainer, a bucket user task roles cannot reach" }}
{{- end }}
{{- if not .Values.radar.serviceAccount.create }}
{{- fail "radar: fixes and jobs need radar.serviceAccount.create, so Radar does not run as the operator" }}
{{- end }}
{{- $runtimeCredentials := include "radar.parseBool" (list (dig "writer" "useRuntimeCredentials" nil (include "radar.fix" . | fromYaml)) "radar.config.fix.writer.useRuntimeCredentials") }}
{{- /* The runtime refuses useRuntimeCredentials outside Union's own org (radar/config/fix.go), so
       the chart does not take it in place of the writer anywhere else. */}}
{{- if and $runtimeCredentials (ne (include "radar.org" .) "dogfood") }}
{{- fail "radar: radar.config.fix.writer.useRuntimeCredentials is for the dogfood org only; set radar.fixWriter.secretName" }}
{{- end }}
{{- if and (include "radar.fixEnabled" .) (not .Values.radar.fixWriter.secretName) (not $runtimeCredentials) }}
{{- fail "radar: fixes need radar.fixWriter.secretName, the development-only writer app (provisionctl create radarfixwriter)" }}
{{- end }}
{{- if not (include "radar.proxyNetworkPolicy.rendered" .) }}
{{- fail "radar: fixes and jobs need radar.proxyNetworkPolicy.enabled, so only the operator proxy's own callers reach it" }}
{{- end }}
{{- end }}
{{- if .Values.radar.agent.enabled }}
{{- /* The agent writes back with tokens signed with Radar's key, and reads with the cluster's
       view-only Radar app, never the operator's. */}}
{{- if not .Values.radar.signing.secretName }}
{{- fail "radar.agent needs radar.signing.secretName: the operator proxy checks the agent's tokens with that key" }}
{{- end }}
{{- if not (include "radar.appId" .) }}
{{- fail "radar.agent needs radar.auth.appId, the cluster's view-only Radar app; it never reads with the operator's app" }}
{{- end }}
{{- include "radar.appIdNotOperator" (list . "the reads of radar.agent" $opIds) }}
{{- include "radar.agent.modelGuards" . }}
{{- with include "radar-agent.namespace" . }}
{{- if gt (len .) 63 }}
{{- fail (printf "radar.agent runs in the namespace %s, which is longer than 63 characters: use a release namespace of 51 characters or less" .) }}
{{- end }}
{{- end }}
{{- if not (include "apps.enabled" .) }}
{{- fail "radar.agent runs as a Knative service and needs app serving: set apps.enabled" }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
The pods of the chart's Prometheus, in the release namespace: the prometheus subchart's server and
kube-prometheus-stack's Prometheus (monitoring) both carry this label. The union-services job
scrapes the operator proxy's and the Radar runtime's debug ports.
*/}}
{{- define "radar.prometheusSelectorLabels" -}}
app.kubernetes.io/name: prometheus
{{- end -}}
