{{/*
Control-plane conf: the authorization of the selected model (armonik.control.authorizationEnv with
grants, the Authenticator flags with legacy), and Submitter__DefaultPartition set to defaultPartition
when it is one of extraPartitions, else to an arbitrary one of them (keys is unordered), else empty.
*/}}
{{- define "armonik.control.confHelper" }}
{{- $defaultPartition := .Values.defaultPartition }}
{{- $partitionNames := .Values.extraPartitions | default dict | keys | default list }}
{{- include "armonik.control.authorizationModelGuard" . }}
env:
  {{- if eq (include "armonik.coreAuthorization" .) "grants" }}
  {{- include "armonik.control.authorizationEnv" . | nindent 2 }}
  {{- if ne (include "armonik.control.authentication" .Values) "None" }}
  # Read only by a Core before the grants authorization, deployed by mistake with this model: it then
  # refuses every caller, having no users, instead of allowing every request.
  Authenticator__RequireAuthentication: "true"
  {{- end }}
  {{- else }}
  {{- include "armonik.control.rbac.env" . | nindent 2 }}
  {{- end }}
  {{- if and $defaultPartition (has $defaultPartition $partitionNames) }}
  Submitter__DefaultPartition: {{ $defaultPartition }}
  {{- else if gt (len $partitionNames) 0 }}
  Submitter__DefaultPartition: {{ index $partitionNames 0 }}
  {{- else }}
  Submitter__DefaultPartition: ""
  {{- end }}
  InitServices__StopAfterInit: "false"
{{- end }}

{{/*
Init conf: one-shot database, object storage and queue setup, one indexed InitServices entry per
partition of extraPartitions, and the authorization the init writes to the database: with grants,
the grants and permission sets it reconciles (the same env as the control plane's, which validates
it at startup); with legacy, the roles, users and user certificates of rbac.
*/}}
{{- define "armonik.control.init.confHelper" }}
{{- include "armonik.control.authorizationModelGuard" . }}
{{- $grants := eq (include "armonik.coreAuthorization" .) "grants" }}
env:
  {{- if $grants }}
  {{- include "armonik.control.authorizationEnv" . | nindent 2 }}
  {{- end }}
  Submitter__DefaultPartition: ""
  InitServices__InitDatabase: "true"
  InitServices__InitObjectStorage: "true"
  InitServices__InitQueue: "true"
  InitServices__StopAfterInit: "true"
  {{- $i := 0 }}
  {{- range $name, $config := .Values.extraPartitions }}
  InitServices__Partitioning__Partitions__{{ $i }}: {{ dict "ParentPartitionIds" ($config.parentPartitionIds | default list) "PartitionId" $name "PodConfiguration" nil "PodMax" ($config.podMax | default 100) "PodReserved" ($config.podReserved | default 50) "PreemptionPercentage" ($config.preemptionPercentage | default 20) "Priority" ($config.priority | default 1) | toJson | quote }}
    {{- $i = add $i 1 }}
  {{- end }}
  {{- if not $grants }}
  {{- include "armonik.control.rbac.initEnv" . | nindent 2 }}
  {{- end }}
{{- end }}

{{/* Metrics-exporter conf: no default partition, no storage or queue setup. */}}
{{- define "armonik.control.metrics.confHelper" }}
env:
  Submitter__DefaultPartition: ""
  InitServices__InitDatabase: "false"
  InitServices__InitObjectStorage: "false"
  InitServices__InitQueue: "false"
  InitServices__StopAfterInit: "false"
{{- end }}
