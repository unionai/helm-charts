{{- /*
With Radar on, Radar's series stay in the data plane: radar_* (agent, watcher), radar:* (the
runtime's flyte scope) and <scope>:radar_storage:* (the proxy's Radar store). The chart's own
prometheus ConfigMap (configmap.yaml) puts a drop of them first in every remote_write it renders.
Some remote_writes are rendered by subcharts straight from the values, so the chart cannot add the
drop there:

- kube-prometheus-stack's, monitoring.prometheus.prometheusSpec.remoteWrite and
  additionalRemoteWrite, which it appends (when monitoring is on);
- the upstream prometheus ConfigMap's, prometheus.server.remoteWrite, when
  prometheus.server.configMapOverrideName is emptied.

Both Prometheus servers scrape the operator proxy's and the Radar runtime's debug ports, so a
queue there without the drop ships them out. NOTES.txt names each such queue, and so does the
ConfigMap union-radar-metrics-warning (radar-metrics-warning.yaml), because ArgoCD renders with
helm template and never shows NOTES. It warns and never fails the render (owner decisions 2026-11-13 18:08 and
18:40 IST). Checked by tests/test-metrics-drop.sh.
*/ -}}

{{- /* The regex of Radar's series, as the operator chart in unionai/cloud drops them. */ -}}
{{- define "dataplane.radarMetrics.regex" -}}
radar[_:].*|.+:radar_storage:.*
{{- end -}}

{{- /* "true" when the first rule of the list (dict "rules" <list> "key" <source labels key>) is the
       drop: action drop, regex dataplane.radarMetrics.regex, source labels [__name__]. Only first:
       an earlier rule may rename __name__, and then the drop no longer matches Radar's series. */ -}}
{{- define "dataplane.radarMetrics.hasDrop" -}}
{{- $key := .key }}
{{- $rules := .rules }}
{{- if and (kindIs "slice" $rules) $rules }}
{{- $r := first $rules }}
{{- if and (kindIs "map" $r) (eq (lower (toString (get $r "action"))) "drop") (eq (toString (get $r "regex")) (include "dataplane.radarMetrics.regex" $)) (eq (toString (get $r $key)) "[__name__]") }}true{{ end }}
{{- end }}
{{- end -}}

{{- /* A remote_write URL without the user, password, query or fragment it may carry, for the
       warning: the ConfigMap is readable by anyone who reads ConfigMaps in the namespace. */ -}}
{{- define "dataplane.radarMetrics.safeUrl" -}}
{{- $url := toString . }}
{{- $url = regexReplaceAll "^([A-Za-z][A-Za-z0-9+.-]*://)[^/?#]*@" $url "${1}" }}
{{- regexReplaceAll "[?#].*$" $url "" }}
{{- end -}}

{{- /* One line per remote_write that would ship Radar's metrics: "<where> <url>". It reads the
       rendered configs, so every way a queue gets there counts (prometheus.server.remoteWrite,
       serverFiles["prometheus.yml"].remote_write, extraScrapeConfigs, kube-prometheus-stack's
       remoteWrite, additionalRemoteWrite, additionalConfig and additionalConfigString), also through
       tpl: the chart's own prometheus ConfigMap (configmap.yaml, which adds the drop), or the upstream
       prometheus ConfigMap when prometheus.server.configMapOverrideName is emptied, and
       kube-prometheus-stack's Prometheus. Nothing with Radar off: no Radar series exist then. */ -}}
{{- define "dataplane.radarMetrics.leaks" -}}
{{- if (.Values.radar | default dict).enabled }}
{{- $mon := .Values.monitoring | default dict }}
{{- if and $mon.enabled (dig "prometheus" "enabled" true $mon) }}
{{- range $doc := regexSplit "(?m)^---\\s*$" (include "dataplane.radarMetrics.subchart" (list $ "monitoring" "prometheus/prometheus.yaml")) -1 }}
{{- $obj := fromYaml $doc }}
{{- if has (toString $obj.kind) (list "Prometheus" "PrometheusAgent") }}
{{- $queues := dig "spec" "remoteWrite" list $obj }}
{{- if not (kindIs "slice" $queues) }}{{ $queues = list }}{{ end }}
{{- range $i, $rw := $queues }}
{{- if not (kindIs "map" $rw) }}{{ $rw = dict }}{{ end }}
{{- if not (include "dataplane.radarMetrics.hasDrop" (dict "rules" (get $rw "writeRelabelConfigs") "key" "sourceLabels")) }}
- kube-prometheus-stack {{ $obj.kind }} {{ dig "metadata" "name" "" $obj }} spec.remoteWrite[{{ $i }}] {{ include "dataplane.radarMetrics.safeUrl" (get $rw "url") }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- $prom := .Values.prometheus | default dict }}
{{- if $prom.enabled }}
{{- $rendered := "" }}
{{- if ($prom.server | default dict).configMapOverrideName }}
{{- $rendered = include (print $.Template.BasePath "/prometheus/configmap.yaml") $ }}
{{- else }}
{{- $rendered = include "dataplane.radarMetrics.subchart" (list $ "prometheus" "cm.yaml") }}
{{- end }}
{{- range $doc := regexSplit "(?m)^---\\s*$" $rendered -1 }}
{{- $cm := fromYaml $doc }}
{{- with get ($cm.data | default dict) "prometheus.yml" }}
{{- $config := fromYaml (toString .) }}
{{- $queues := get $config "remote_write" }}
{{- if not (kindIs "slice" $queues) }}{{ $queues = list }}{{ end }}
{{- range $i, $rw := $queues }}
{{- if not (kindIs "map" $rw) }}{{ $rw = dict }}{{ end }}
{{- if not (include "dataplane.radarMetrics.hasDrop" (dict "rules" (get $rw "write_relabel_configs") "key" "source_labels")) }}
- ConfigMap {{ dig "metadata" "name" "" $cm }} prometheus.yml remote_write[{{ $i }}] {{ include "dataplane.radarMetrics.safeUrl" (get $rw "url") }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{- /* A subchart's template rendered as the subchart renders it: (list <root> <alias> <path under
       its templates>), with the subchart's values. Only what the template writes from its values
       is read; its labels may differ from the real render, as .Chart is not the subchart's. */ -}}
{{- define "dataplane.radarMetrics.subchart" -}}
{{- $root := index . 0 }}
{{- $alias := index . 1 }}
{{- $base := printf "%s/charts/%s/templates" (dir $root.Template.BasePath) $alias }}
{{- $name := printf "%s/%s" $base (index . 2) }}
{{- $ctx := dict "Values" (get $root.Values $alias) "Release" $root.Release "Chart" (dict "Name" $alias "Version" "" "AppVersion" "") "Capabilities" $root.Capabilities "Template" (dict "BasePath" $base "Name" $name) "Files" $root.Files }}
{{- include $name $ctx }}
{{- end -}}
