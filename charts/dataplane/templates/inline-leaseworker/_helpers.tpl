{{/*
Whether the inline leaseworker renders: beside the leaseworker only, and not where the
control plane's certificate is not verified (config.union.connection.insecureSkipVerify),
as the worker verifies against the system roots and has no way to skip that.
*/}}
{{- define "inline-leaseworker.enabled" -}}
{{- if and .Values.leaseworker.enabled .Values.inlineLeaseworker.enabled (not .Values.config.union.connection.insecureSkipVerify) -}}
true
{{- end -}}
{{- end -}}

{{- define "inline-leaseworker.selectorLabels" -}}
app: inline-leaseworker
{{- end -}}

{{/*
The control plane endpoint, the leaseworker's (config.union.connection.host). The worker
dials `dns:///host` and a bare host over TLS, and an http:// URL in the clear, which is
how config.union.connection.insecure reaches it.
*/}}
{{- define "inline-leaseworker.endpoint" -}}
{{- $connection := .Values.config.union.connection -}}
{{- $host := tpl ($connection.host | toString) . -}}
{{- if and $connection.insecure (not (hasPrefix "http://" $host)) -}}
{{- printf "http://%s" ($host | trimPrefix "dns:///" | trimPrefix "https://") -}}
{{- else -}}
{{- $host -}}
{{- end -}}
{{- end -}}

{{/*
Static S3 keys, as FLYTE_AWS_ACCESS_KEY_ID and FLYTE_AWS_SECRET_ACCESS_KEY. From
storage.credentialsSecretRef when it is set: by reference when the Secret is in the
release namespace, and read at render time (as the storage config does) when it is in
another, which a pod cannot reference. Otherwise the accessKey and secretKey given.
Call with (dict "root" $ "accessKey" ... "secretKey" ...).
*/}}
{{- define "inline-leaseworker.s3KeyEnv" -}}
{{- $ref := .root.Values.storage.credentialsSecretRef -}}
{{- $idKey := $ref.accessKeyIdKey | default "access_key_id" -}}
{{- $secretKey := $ref.secretKeyKey | default "secret_key" -}}
{{- if $ref.name }}
{{- $namespace := $ref.namespace | default .root.Release.Namespace }}
{{- if eq $namespace .root.Release.Namespace }}
- name: FLYTE_AWS_ACCESS_KEY_ID
  valueFrom:
    secretKeyRef:
      name: {{ $ref.name }}
      key: {{ $idKey }}
- name: FLYTE_AWS_SECRET_ACCESS_KEY
  valueFrom:
    secretKeyRef:
      name: {{ $ref.name }}
      key: {{ $secretKey }}
{{- else }}
{{- with lookup "v1" "Secret" $namespace $ref.name }}
- name: FLYTE_AWS_ACCESS_KEY_ID
  value: {{ index .data $idKey | b64dec | quote }}
- name: FLYTE_AWS_SECRET_ACCESS_KEY
  value: {{ index .data $secretKey | b64dec | quote }}
{{- end }}
{{- end }}
{{- else if and .accessKey .secretKey }}
- name: FLYTE_AWS_ACCESS_KEY_ID
  value: {{ tpl (toString .accessKey) .root | quote }}
- name: FLYTE_AWS_SECRET_ACCESS_KEY
  value: {{ tpl (toString .secretKey) .root | quote }}
{{- end }}
{{- end -}}

{{/*
The inline leaseworker's object storage settings, from `storage`. The worker reads and
writes action inputs and outputs itself and picks the store from each URI's protocol,
as flyte-sdk does, so it takes the variables flyte-sdk reads: for S3 and S3-compatible
stores AWS_REGION, FLYTE_AWS_ENDPOINT and the FLYTE_AWS_* keys, for Azure the storage
account. Without keys, credentials come from the pod's identity (IRSA, GKE or Azure
workload identity), which is the leaseworker's service account. GCS needs nothing.
*/}}
{{- define "inline-leaseworker.storageEnv" -}}
{{- $storage := .Values.storage -}}
{{- if has $storage.provider (list "compat" "oci" "aws") }}
{{- with tpl ($storage.region | default "" | toString) . }}
- name: AWS_REGION
  value: {{ . | quote }}
{{- end }}
{{- if ne $storage.provider "aws" }}
{{- with tpl ($storage.endpoint | default "" | toString) . }}
- name: FLYTE_AWS_ENDPOINT
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- if or (ne $storage.provider "aws") (eq ($storage.authType | default "") "accesskey") }}
{{- include "inline-leaseworker.s3KeyEnv" (dict "root" . "accessKey" $storage.accessKey "secretKey" $storage.secretKey) }}
{{- end }}
{{- else if eq $storage.provider "custom" }}
{{- $stow := ($storage.custom | default dict).stow | default dict }}
{{- $config := $stow.config | default dict }}
{{- if eq ($stow.kind | default "") "s3" }}
{{- with tpl ($config.region | default "" | toString) . }}
- name: AWS_REGION
  value: {{ . | quote }}
{{- end }}
{{- with tpl ($config.endpoint | default "" | toString) . }}
- name: FLYTE_AWS_ENDPOINT
  value: {{ . | quote }}
{{- end }}
{{- include "inline-leaseworker.s3KeyEnv" (dict "root" . "accessKey" $config.access_key_id "secretKey" $config.secret_key) }}
{{- else if eq ($stow.kind | default "") "azure" }}
{{- with tpl ($config.account | default "" | toString) . }}
- name: AZURE_STORAGE_ACCOUNT_NAME
  value: {{ . | quote }}
{{- end }}
{{- with tpl ($config.key | default "" | toString) . }}
- name: AZURE_STORAGE_ACCOUNT_KEY
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}
