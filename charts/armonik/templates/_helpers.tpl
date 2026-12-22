{{/* Component -> enabled map, for NOTES.txt and the Grafana ConfigMaps. */}}
{{- define "armonik.dependencies" }}
controlPlane: {{ include "armonik.utils.index" (list .Values "control-plane" "enabled") | empty | not }}
computePlane: {{ include "armonik.utils.index" (list .Values "compute-plane" "enabled") | empty | not }}
ingress: {{ include "armonik.utils.index" (list .Values "ingress" "enabled") | empty | not }}
activemq: {{ include "armonik.utils.index" (list .Values "dependencies" "activemq" "enabled") | empty | not }}
redis: {{ include "armonik.utils.index" (list .Values "dependencies" "redis" "enabled") | empty | not }}
mongodb: {{ include "armonik.utils.index" (list .Values "dependencies" "mongodb" "enabled") | empty | not }}
postgresql: {{ include "armonik.utils.index" (list .Values "dependencies" "postgresql" "enabled") | empty | not }}
rabbitmq: {{ include "armonik.utils.index" (list .Values "dependencies" "rabbitmq" "enabled") | empty | not }}
grafana: {{ include "armonik.utils.index" (list .Values "dependencies" "grafana" "enabled") | empty | not }}
fluentBit: {{ include "armonik.utils.index" (list .Values "dependencies" "fluent-bit" "enabled") | empty | not }}
seq: {{ include "armonik.utils.index" (list .Values "dependencies" "seq" "enabled") | empty | not }}
{{- /* Operators are not listed here: see the armonik.operators helper. */}}
{{- end }}

{{/*
Types of the custom resources that are Helm hooks, their operator being installed by this release, as a
YAML array in deletion order. Read by uninstall-cleanup.yaml and NOTES.txt.
*/}}
{{- define "armonik.uninstall.types" -}}
{{- $ops := include "armonik.operators" $ | fromYaml -}}
{{- $types := list -}}
{{- if $ops.keda.deploy -}}
  {{- $types = append $types "scaledobjects.keda.sh" -}}
{{- end -}}
{{- if $ops.externalSecrets.deploy -}}
  {{- $types = concat $types (list "externalsecrets.external-secrets.io" "secretstores.external-secrets.io") -}}
{{- end -}}
{{- if $ops.certManager.deploy -}}
  {{- $types = concat $types (list "certificates.cert-manager.io" "issuers.cert-manager.io") -}}
{{- end -}}
{{- toYaml $types -}}
{{- end -}}
