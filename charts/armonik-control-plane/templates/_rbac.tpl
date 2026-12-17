{{/*
Role as the JSON ArmoniK Core expects: {"Name", "Permissions"}.

Usage:
  {{- include "armonik.control.rbac.role.format" (list "TaskCounter" (list "Tasks:GetTask" "Submitter:CountTasks")) }}
*/}}
{{- define "armonik.control.rbac.role.format" }}
  {{- $roleName := index . 0 }}
  {{- $permissions := index . 1 }}
  {{- $formattedRole := dict 
    "Name" $roleName
    "Permissions" $permissions
  -}}
  {{- $formattedRole | toJson -}}
{{- end }}

{{/*
User as the JSON ArmoniK Core expects: {"Name", "Roles"}.

Usage:
  {{- include "armonik.control.rbac.user.format" (list "admin" (list "Submitter")) }}
*/}}
{{- define "armonik.control.rbac.user.format" }}
  {{- $username := index . 0}}
  {{- $roles := index . 1 }}
  {{- $formattedUser := dict 
    "Name" $username
    "Roles" $roles
  -}}
  {{- $formattedUser | toJson -}}
{{- end }}


{{/*
User certificate as the JSON ArmoniK Core expects: {"User", "Cn", "Fingerprint"}.

Usage:
  {{- include "armonik.control.rbac.userCertificate.format" (list "admin" "armonik.admin" "4rm0n1K4dm1n") }}
*/}}
{{- define "armonik.control.rbac.userCertificate.format" }}
  {{- $username := index . 0 }}
  {{- $commonName := index . 1 }}
  {{- $fingerprint := index . 2 }}
  {{- $formattedUserCertificate := dict 
    "User" $username 
    "Cn" $commonName
    "Fingerprint" $fingerprint
  -}}
  {{- $formattedUserCertificate | toJson -}}
{{- end }}


{{/* Built-in roles, as a YAML map of role to permissions, from builtin-roles/* (YAML or JSON files). */}}
{{- define "armonik.control.rbac.builtInRoles" }}
  {{- $builtInRoles := dict }}
  {{- range $path, $_ := .Files.Glob "builtin-roles/*"}}
    {{- range $role, $permissions := $.Files.Get $path | fromYaml }}
      {{- $_ := merge $builtInRoles (dict $role $permissions) }}
    {{- end }}
  {{- end }}
  {{- $builtInRoles | toYaml }}
{{- end }}

{{/*
Authenticator flags of the legacy model (global.armonik.coreAuthorization legacy). Authorization
without authentication fails, Core refusing it. Takes the root.
*/}}
{{- define "armonik.control.rbac.env" -}}
  {{- $authentication := list .Values "rbac" "authentication" "required" | include "armonik.utils.index" | empty | not -}}
  {{- $authorization := list .Values "rbac" "authorization" "required" | include "armonik.utils.index" | empty | not -}}
  {{- if and $authorization (not $authentication) -}}
    {{- fail "Authorization requires authentication to be enabled: rbac.authorization.required needs rbac.authentication.required" -}}
  {{- end }}
Authenticator__RequireAuthentication: {{ $authentication | toString | quote }}
Authenticator__RequireAuthorization: {{ $authorization | toString | quote }}
{{- end -}}

{{/*
Roles, users and user certificates of the legacy model, as the indexed InitServices__Authentication
env the init Job writes to the database. With createBuiltInRoles, the built-in roles join
rbac.roles, which wins on a name collision. Each list is indexed from 0. Takes the root.
*/}}
{{- define "armonik.control.rbac.initEnv" -}}
  {{- $rbac := .Values.rbac | default dict -}}
  {{- $roles := $rbac.roles | default dict | deepCopy -}}
  {{- if $rbac.createBuiltInRoles -}}
    {{- $_ := include "armonik.control.rbac.builtInRoles" . | fromYaml | merge $roles -}}
  {{- end -}}
  {{- $i := 0 -}}
  {{- range $role, $permissions := $roles }}
InitServices__Authentication__Roles__{{ $i }}: {{ include "armonik.control.rbac.role.format" (list $role $permissions) | quote }}
    {{- $i = add1 $i -}}
  {{- end -}}
  {{- $i = 0 -}}
  {{- range $user, $userRoles := $rbac.users }}
InitServices__Authentication__Users__{{ $i }}: {{ include "armonik.control.rbac.user.format" (list $user $userRoles) | quote }}
    {{- $i = add1 $i -}}
  {{- end -}}
  {{- $i = 0 -}}
  {{- range $user, $cert := $rbac.userCertificates }}
    {{- $cert = $cert | default dict }}
InitServices__Authentication__UserCertificates__{{ $i }}: {{ include "armonik.control.rbac.userCertificate.format" (list $user $cert.commonName $cert.fingerprint) | quote }}
    {{- $i = add1 $i -}}
  {{- end -}}
{{- end -}}
