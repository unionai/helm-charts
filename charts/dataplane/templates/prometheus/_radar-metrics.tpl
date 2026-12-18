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

{{- /* One line per remote_write that would ship Radar's metrics: "<values path>[i] <url>".
       Nothing with Radar off: no Radar series exist then. */ -}}
{{- define "dataplane.radarMetrics.leaks" -}}
{{- if (.Values.radar | default dict).enabled }}
{{- $mon := .Values.monitoring | default dict }}
{{- if and $mon.enabled (dig "prometheus" "enabled" true $mon) }}
{{- range $field := list "remoteWrite" "additionalRemoteWrite" }}
{{- $kpQueues := dig "prometheus" "prometheusSpec" $field list $mon }}
{{- if not (kindIs "slice" $kpQueues) }}{{ $kpQueues = list }}{{ end }}
{{- range $i, $rw := $kpQueues }}
{{- if not (kindIs "map" $rw) }}{{ $rw = dict }}{{ end }}
{{- if not (include "dataplane.radarMetrics.hasDrop" (dict "rules" (get $rw "writeRelabelConfigs") "key" "sourceLabels")) }}
- monitoring.prometheus.prometheusSpec.{{ $field }}[{{ $i }}] {{ include "dataplane.radarMetrics.safeUrl" (get $rw "url") }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- $prom := .Values.prometheus | default dict }}
{{- $server := $prom.server | default dict }}
{{- if and $prom.enabled (not $server.configMapOverrideName) }}
{{- $queues := $server.remoteWrite }}
{{- if not (kindIs "slice" $queues) }}{{ $queues = list }}{{ end }}
{{- range $i, $rw := $queues }}
{{- if not (kindIs "map" $rw) }}{{ $rw = dict }}{{ end }}
{{- if not (include "dataplane.radarMetrics.hasDrop" (dict "rules" (get $rw "write_relabel_configs") "key" "source_labels")) }}
- prometheus.server.remoteWrite[{{ $i }}] {{ include "dataplane.radarMetrics.safeUrl" (get $rw "url") }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}
