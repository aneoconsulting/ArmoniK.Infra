{{/*
Authorization model of the deployed ArmoniK Core, from global.armonik.coreAuthorization, validated:
grants or legacy. Rendered values must match the Core image, which nothing at render time reveals:
versions.core does not order a prerelease carrying grants against a later release without them.
Takes the root.
*/}}
{{- define "armonik.coreAuthorization" -}}
  {{- $model := list .Values "global" "armonik" "coreAuthorization" | include "armonik.utils.index" | default "grants" -}}
  {{- if not (has $model (list "grants" "legacy")) -}}
    {{- printf "global.armonik.coreAuthorization must be grants or legacy, got %q" $model | fail -}}
  {{- end -}}
  {{- $model -}}
{{- end -}}
