{{- define "uvolBroker.serviceAccountConflict" -}}
{{- fail (printf "uvolMountBroker.serviceAccount.name must identify a dedicated broker ServiceAccount: ServiceAccount %q in namespace %q conflicts with %s %q" .account .namespace .kind .name) -}}
{{- end -}}

{{- define "uvolBroker.checkServiceAccountManifest" -}}
{{- $object := .object -}}
{{- if and (kindIs "map" $object) $object.kind -}}
  {{- $kind := $object.kind -}}
  {{- if and (hasSuffix "List" $kind) (kindIs "slice" $object.items) -}}
    {{- range $item := $object.items -}}
      {{/* Kubernetes leaves type metadata out of typed list items. */}}
      {{- if and (ne $kind "List") (kindIs "map" $item) (not $item.kind) (not $item.apiVersion) -}}
        {{- $item = merge (dict "kind" (trimSuffix "List" $kind) "apiVersion" $object.apiVersion) $item -}}
      {{- end -}}
      {{- include "uvolBroker.checkServiceAccountManifest" (dict "object" $item "namespace" $.namespace "account" $.account) -}}
    {{- end -}}
  {{- else -}}
    {{- $metadata := $object.metadata | default dict -}}
    {{- if eq ($metadata.namespace | default .namespace) .namespace -}}
      {{- $podSpec := dict -}}
      {{- if has $kind (list "Pod" "Prometheus" "PrometheusAgent" "Alertmanager" "ThanosRuler") -}}
        {{- $podSpec = $object.spec | default dict -}}
      {{- else if eq $kind "PodTemplate" -}}
        {{- $podSpec = dig "template" "spec" dict $object | default dict -}}
      {{- else if eq $kind "CronJob" -}}
        {{- $podSpec = dig "spec" "jobTemplate" "spec" "template" "spec" dict $object | default dict -}}
      {{- else if or (has $kind (list "Deployment" "DeploymentConfig" "DaemonSet" "StatefulSet" "Job" "ReplicaSet" "ReplicationController")) (and (eq $kind "Service") (hasPrefix "serving.knative.dev/" ($object.apiVersion | default ""))) -}}
        {{- $podSpec = dig "spec" "template" "spec" dict $object | default dict -}}
      {{- end -}}
      {{- $account := $podSpec.serviceAccountName | default $podSpec.serviceAccount -}}
      {{- if eq $kind "ServiceAccount" -}}
        {{- $account = $metadata.name -}}
      {{- end -}}
      {{- if eq ($account | toString) .account -}}
        {{- include "uvolBroker.serviceAccountConflict" (dict "account" .account "namespace" .namespace "kind" $kind "name" ($metadata.name | default $metadata.generateName | default "<unnamed>")) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{- define "uvolBroker.validateServiceAccount" -}}
{{- $root := .root -}}
{{- $name := .name -}}
{{- $namespace := $root.Release.Namespace -}}
{{- if or
  (eq $name "default")
  (and (include "singleNamespace" $root) (eq $name "union"))
  (and (include "useCommonServiceAccount" $root) (eq $name (include "common.serviceAccountName" $root))) -}}
  {{- include "uvolBroker.serviceAccountConflict" (dict "account" $name "namespace" $namespace "kind" "ServiceAccount" "name" $name) -}}
{{- end -}}

{{/* Use the inline leaseworker's helpers so validation does not repeat its storage lookup. */}}
{{- if and (include "inline-leaseworker.enabled" $root) (eq $name (include "leaseworker.serviceAccountName" $root)) -}}
  {{- include "uvolBroker.serviceAccountConflict" (dict "account" $name "namespace" $namespace "kind" "Deployment" "name" "inline-leaseworker") -}}
{{- end -}}

{{- $inventory := $root.Files.Get "files/uvol-broker-account-templates.yaml" | fromYaml -}}
{{- if or (not $inventory) (hasKey $inventory "Error") -}}
  {{- fail "cannot decode files/uvol-broker-account-templates.yaml for uvol broker ServiceAccount validation" -}}
{{- end -}}
{{- range $chart, $templates := $inventory -}}
  {{- $scope := $root -}}
  {{- $base := $root.Template.BasePath -}}
  {{- if ne $chart "." -}}
    {{- range $alias := splitList "/" $chart -}}
      {{- if $scope -}}
        {{- $scope = index $scope.Subcharts $alias -}}
        {{- $base = printf "%s/charts/%s/templates" (dir $base) $alias -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- if $scope -}}
    {{- range $templates -}}
      {{- $path := printf "%s/%s" $base . -}}
      {{- $context := merge (dict "Template" (dict "Name" $path "BasePath" $base) "Values" (deepCopy $scope.Values)) $scope -}}
      {{- $rendered := include $path $context | replace "<no value>" "" -}}
      {{- range regexSplit "(?m)^---([ \t]+|\r?$)" $rendered -1 -}}
        {{- $object := fromYaml . -}}
        {{- if hasKey $object "Error" -}}
          {{- fail (printf "cannot decode manifest from %s for uvol broker ServiceAccount validation" $path) -}}
        {{- end -}}
        {{- include "uvolBroker.checkServiceAccountManifest" (dict "object" $object "namespace" $namespace "account" $name) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- end -}}
