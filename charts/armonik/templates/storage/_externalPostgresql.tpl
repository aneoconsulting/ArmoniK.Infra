{{/*
Configuration for an external PostgreSQL server (RDS, Cloud SQL, on-prem) forwarded to ArmoniK Core,
through armonik.postgresqlConnection.conf. Its credentials and CA come from its own credentials and ca
blocks through External Secrets, else from global.armonik.database, which the pods read themselves.
*/}}
{{- define "armonik.externalPostgresql.conf" -}}
{{- $pg := list .Values "dependencies" "externalPostgresql" | include "armonik.utils.index" | fromYaml -}}
{{- if $pg.enabled }}
  {{- $_ := required "dependencies.externalPostgresql.host is required when dependencies.externalPostgresql.enabled" $pg.host -}}
  {{- $_ = required "dependencies.externalPostgresql.database is required when dependencies.externalPostgresql.enabled" $pg.database -}}
  {{- if not (kindIs "bool" $pg.ssl) -}}
    {{- $_ = set $pg "ssl" true -}}
  {{- end -}}
  {{- $ops := include "armonik.operators" $ | fromYaml -}}
  {{- if $ops.externalSecrets.available -}}
    {{- $_ = required "dependencies.externalPostgresql.credentials.secret is required when dependencies.externalPostgresql.enabled" ($pg.credentials | default dict).secret -}}
    {{- if $pg.ssl -}}
      {{- $_ = required "dependencies.externalPostgresql.ca.secret is required when dependencies.externalPostgresql.ssl is true" ($pg.ca | default dict).secret -}}
    {{- end -}}
  {{- else -}}
    {{- $db := list .Values "global" "armonik" "database" | include "armonik.utils.index" | fromYaml -}}
    {{- range $block := list "credentials" "ca" -}}
      {{- $ref := index $pg $block | default dict -}}
      {{- if or $ref.secret $ref.namespace $ref.storeName -}}
        {{- printf "dependencies.externalPostgresql.%s needs External Secrets, but global.armonik.operators.externalSecrets.available=false: name a Secret of the release namespace in global.armonik.database instead." $block | fail -}}
      {{- end -}}
    {{- end -}}
    {{- $_ = required "global.armonik.database.existingSecret is required by dependencies.externalPostgresql without External Secrets" $db.existingSecret -}}
    {{- if $pg.ssl -}}
      {{- $_ = required "global.armonik.database.caSecret is required when dependencies.externalPostgresql.ssl is true, without External Secrets" $db.caSecret -}}
    {{- end -}}
    {{- $pg = omit $pg "credentials" "ca" -}}
  {{- end }}
{{ list $pg . | include "armonik.postgresqlConnection.conf" }}
{{- end }}
{{- end -}}
