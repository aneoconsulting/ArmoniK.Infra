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

{{/* In-cluster address of this release's control plane, empty when it is disabled. Umbrella root only. */}}
{{- define "armonik.controlPlane.url" -}}
  {{- with index .Subcharts "control-plane" -}}
    {{- printf "%s-control-plane.%s.svc.%s:%d"
          (include "armonik.controlPlane.source" $)
          (include "armonik.namespace" .)
          (include "armonik.clusterDomain" $)
          (include "armonik.controlPlane.servicePort" $ | int) -}}
  {{- end -}}
{{- end -}}

{{/*
Fails on every conf source that only External Secrets can serve when it is unavailable, naming the value
to change: a plain conf Secret cannot copy another Secret. mongodb-exporter has its own check
(secrets/mongodb-exporter-secret.yaml), externalPostgresql too (storage/_externalPostgresql.tpl).
*/}}
{{- define "armonik.conf.requireExternalSecrets" -}}
  {{- $ops := include "armonik.operators" $ | fromYaml -}}
  {{- if not $ops.externalSecrets.available -}}
    {{- $flag := "global.armonik.operators.externalSecrets.available=false" -}}
    {{- range $dep := list "mongodb" "postgresql" "activemq" "rabbitmq" "redis" "s3" -}}
      {{- $conf := include (printf "armonik.%s.conf" $dep) $ | fromYaml -}}
      {{- if or $conf.envFromSecret $conf.envSecret $conf.mountSecret -}}
        {{- if eq $dep "s3" -}}
          {{- printf "dependencies.s3.credentials needs External Secrets, but %s: leave credentials.secret empty to use the pod's cloud identity." $flag | fail -}}
        {{- end -}}
        {{- printf "dependencies.%s needs External Secrets to pass its credentials to the pods, but %s: set dependencies.%s.enabled=false and use a managed backend (externalPostgresql with global.armonik.database, s3 or gcs, sqs or pubsub)." $dep $flag $dep | fail -}}
      {{- end -}}
    {{- end -}}
    {{- $namespace := include "armonik.namespace" $ -}}
    {{- range $layer := list "core" "log" "control" "compute" "worker" "polling" "metrics" "pdc" "init" -}}
      {{- $conf := include (printf "armonik.conf.%s" $layer) $ | fromYaml -}}
      {{- $sources := dict -}}
      {{- range $name, $ref := $conf.envFromSecret -}}
        {{- $_ := set $sources (printf "envFromSecret %q" $name) $ref -}}
      {{- end -}}
      {{- range $field := list "envSecret" "mountSecret" -}}
        {{- range $ref := index $conf $field -}}
          {{- $_ := set $sources (printf "%s %q" $field $ref.secret) $ref -}}
        {{- end -}}
      {{- end -}}
      {{- range $source, $ref := $sources -}}
        {{- $label := printf "conf layer %q, %s" $layer $source -}}
        {{- if $ref.storeName -}}
          {{- printf "%s: reading store %q needs External Secrets, but %s." $label $ref.storeName $flag | fail -}}
        {{- end -}}
        {{- if and $ref.namespace (ne (tpl $ref.namespace $) $namespace) -}}
          {{- printf "%s: reading namespace %q needs External Secrets, but %s: create the Secret in namespace %q." $label $ref.namespace $flag $namespace | fail -}}
        {{- end -}}
        {{- printf "%s: a conf layer needs External Secrets to read a Secret, but %s: reference it on the pods instead, under control-plane.conf, control-plane.init.conf, compute-plane.init.conf or compute-plane.partitionCommon.agent.conf." $label $flag | fail -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
