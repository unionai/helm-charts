{{/*
Fails the render when Radar's agent cannot reach its model as configured, so a bad setting stops
the install instead of a pod that fails at startup. tests/test-radar-guards.sh checks each case.
Mirrors operator/deploy/helm/templates/radar/_agent.tpl in unionai/cloud.
*/}}
{{- define "radar.agent.modelGuards" -}}
{{- $agent := .Values.radar.agent }}
{{- $model := $agent.model }}
{{- $provider := $model.provider | default "openai" }}
{{- if not (has $provider (list "anthropic" "openai")) }}
{{- fail (printf "radar.agent.model.provider must be anthropic or openai, not %q" $provider) }}
{{- end }}
{{- /* With a secret store, people can set the model and its key in the console instead. */}}
{{- $console := include "radar.agent.modelFromConsole" . }}
{{- if and (eq $provider "anthropic") (not $model.apiKeySecret.name) (not $console) }}
{{- fail "radar.agent.model.provider anthropic needs radar.agent.model.apiKeySecret.name: a secret in the release namespace holding an Anthropic API key, or a secret store (proxy.secretManager) so people can set the key in the console" }}
{{- end }}
{{- if and (eq $provider "openai") (not $model.baseURL) (not $console) }}
{{- fail "radar.agent.model.provider openai needs radar.agent.model.baseURL: an LLM gateway or a local OpenAI-compatible endpoint, or a secret store (proxy.secretManager) so people can set it in the console" }}
{{- end }}
{{- if not (has ($model.effort | default "") (list "" "low" "medium" "high" "xhigh" "max")) }}
{{- fail (printf "radar.agent.model.effort must be low, medium, high, xhigh, max or empty, not %q" $model.effort) }}
{{- end }}
{{- if and (hasKey $agent "maxScale") (lt (int $agent.maxScale) 1) }}
{{- fail (printf "radar.agent.maxScale must be 1 or more, not %v" $agent.maxScale) }}
{{- end }}
{{- $minScale := $agent.minScale | default 0 }}
{{- if or (ne (toString $minScale) (toString (int $minScale))) (lt (int $minScale) 0) }}
{{- fail (printf "radar.agent.minScale must be a whole number, 0 or more, not %v" $minScale) }}
{{- end }}
{{- if gt (int $minScale) (int ($agent.maxScale | default 1)) }}
{{- fail (printf "radar.agent.minScale must be at most radar.agent.maxScale (%v), not %v" ($agent.maxScale | default 1) $minScale) }}
{{- end }}
{{- $np := $agent.networkPolicy }}
{{- $egress := $np.egress | default dict }}
{{- if $egress.enabled }}
{{- if not $np.enabled }}
{{- fail "radar.agent.networkPolicy.egress.enabled needs radar.agent.networkPolicy.enabled: egress is part of that policy" }}
{{- end }}
{{- if not $egress.controlPlaneCIDRs }}
{{- fail "radar.agent.networkPolicy.egress needs controlPlaneCIDRs: the addresses of the control plane host (global.CONTROLPLANE_HOST), where the agent reads runs" }}
{{- end }}
{{- if $console }}
{{- /* People may pick either provider in the console: allow what they may pick. */}}
{{- if and (not $egress.model) (not $egress.anthropicCIDRs) }}
{{- fail "radar.agent.networkPolicy.egress needs anthropicCIDRs or model rules for the model people set in the console" }}
{{- end }}
{{- else }}
{{- if and (include "radar.agent.modelEgressFromValues" .) (not $egress.model) }}
{{- fail "radar.agent.networkPolicy.egress needs model rules for the model endpoint at radar.agent.model.baseURL" }}
{{- end }}
{{- if and (eq $provider "anthropic") (not $model.baseURL) (not $egress.anthropicCIDRs) }}
{{- fail "radar.agent.networkPolicy.egress needs anthropicCIDRs for the anthropic provider" }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{/*
"true" when the model endpoint's egress comes from networkPolicy.egress.model rather than a
built-in rule: any openai endpoint, or a proxy at baseURL in front of the Anthropic API.
*/}}
{{- define "radar.agent.modelEgressFromValues" -}}
{{- $model := .Values.radar.agent.model }}
{{- if or (ne ($model.provider | default "openai") "anthropic") $model.baseURL -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when the agent takes the model people save in the console (Radar > Settings > Agent): the
settings the operator proxy saves in this cluster's secret store (radar__<org>__agent-model, out
of tasks' reach). Off when these values mount a key or gateway headers (they decide then), or when
the proxy has no secret store (config.proxy.smConfig.enabled, from proxy.secretManager.enabled),
since it would have nowhere to save them.
*/}}
{{- define "radar.agent.modelFromConsole" -}}
{{- $model := .Values.radar.agent.model }}
{{- $store := tpl (toString (dig "proxy" "smConfig" "enabled" false (.Values.config | default dict))) . }}
{{- if and (not $model.apiKeySecret.name) (not $model.headersSecret.name) (eq $store "true") -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when the agent takes the console's model settings but its network policy lets it reach only
the Anthropic API: egress is on and radar.agent.networkPolicy.egress.model adds no other endpoint.
The operator proxy then refuses any other model endpoint in SetAgentModel (agent.anthropicOnly), so a
person cannot save one the agent could not reach.
*/}}
{{- define "radar.agent.anthropicOnly" -}}
{{- $np := .Values.radar.agent.networkPolicy }}
{{- $egress := $np.egress | default dict }}
{{- if and (include "radar.agent.modelFromConsole" .) $np.enabled $egress.enabled (not $egress.model) -}}
true
{{- end -}}
{{- end -}}

{{/*
Radar's images, as the workloads and the image pre-warm Job (templates/image-prewarm/job.yaml)
pull them, so the two cannot drift. The runtime runs Union's image; the agent its own, through
global.imageMirrors (values radar.agent.image.repository), with Union's tag by default.
*/}}
{{- define "radar.image" -}}
{{ tpl .Values.image.union.repository . }}:{{ .Values.image.union.tag | default .Chart.AppVersion }}
{{- end -}}
{{- define "radar.agent.image" -}}
{{ tpl .Values.radar.agent.image.repository . }}:{{ .Values.radar.agent.image.tag | default .Values.image.union.tag | default .Chart.AppVersion }}
{{- end -}}

{{/*
The installer's warning while the agent runs on the vendored Knative path (gateway.enabled): the
Knative controllers have write rights only in work namespaces, not in the release namespace where
the agent's Service is, so it does not become ready. Granting them those rights beside Radar's keys
is an open decision (helm-charts #643). Empty otherwise. NOTES.txt prints it and the agent's
Service carries it as union.ai/warning, so ArgoCD users see it too.
*/}}
{{- define "radar.agent.vendoredKnativeWarning" -}}
{{- if and .Values.radar.enabled .Values.radar.agent.enabled (include "serving.useVendoredGateway" .) -}}
Radar's agent (radar-agent) will not become ready on the vendored Knative path (gateway.enabled) yet: the Knative controllers have no rights in the release namespace, where the agent's Service is. Use the knative-operator path (gateway.enabled=false, knative-operator.enabled=true; not with zero trust), or leave radar.agent.enabled off until the agent runs in a namespace of its own.
{{- end -}}
{{- end -}}
