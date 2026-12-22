{{/*
Component images, the armonik.utils.imageConf results: each is resolved once here so the workload, its
version label and the resources dedicated to it cannot drift apart.
*/}}
{{- define "armonik.ingress.nginx.imageConf" -}}
{{- list . "image" .Values.image | include "armonik.utils.imageConf" }}
{{- end }}

{{- define "armonik.ingress.gui.imageConf" -}}
{{- list . "gui.image" .Values.gui.image | include "armonik.utils.imageConf" }}
{{- end }}

{{- define "armonik.ingress.loadBalancer.imageConf" -}}
{{- list . "loadBalancer.image" .Values.loadBalancer.image | include "armonik.utils.imageConf" }}
{{- end }}

{{/*
nginx container port for .protocol (http or grpc): 8443/9443 when nginx terminates TLS (tls.enabled
without a gateway), else 8080/9080.
*/}}
{{- define "armonik.ingress.containerPort" -}}
{{- if eq .protocol "http" }}
  {{- if and .root.Values.tls.enabled (not .root.Values.gateway.enabled) -}}
8443
  {{- else -}}
8080
  {{- end -}}
{{- else if eq .protocol "grpc" }}
  {{- if and .root.Values.tls.enabled (not .root.Values.gateway.enabled) -}}
9443
  {{- else -}}
9080
  {{- end -}}
{{- end -}}
{{- end -}}

{{/* ingress Service port for .protocol; the container port when the Service is headless. */}}
{{- define "armonik.httpRoute.port" -}}
{{- $protocol := .protocol -}}
{{- $root := .root -}}

{{- range $root.Values.ports }}
  {{- if eq .protocol $protocol }}
    {{- if eq $root.Values.service.type "HeadLess" }}
      {{- include "armonik.ingress.containerPort" (dict
        "protocol" .protocol
        "root" $root
      ) -}}
    {{- else }}
      {{- .servicePort -}}
    {{- end }}
  {{- end }}
{{- end }}
{{- end }}

{{/* Secret nginx serves its certificate from: tls.existingSecret, else the one cert-manager writes. */}}
{{- define "armonik.ingress.tlsSecretName" -}}
  {{- .Values.tls.existingSecret | default (printf "%s-tls" (include "armonik.fullname" .)) -}}
{{- end -}}

{{/* Regex alternation of mtls.trustedCommonNames, each quoted as a literal; empty unless mTLS is on. Takes .Values. */}}
{{- define "armonik.ingress.mtlsCnPattern" -}}
  {{- $mtls := .mtls | default dict -}}
  {{- if $mtls.enabled -}}
    {{- if $mtls.trustedCommonNames -}}
      {{- $patterns := list -}}
      {{- range $mtls.trustedCommonNames -}}
        {{- $patterns = append $patterns (regexQuoteMeta .) -}}
      {{- end -}}
      {{- join "|" $patterns -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{/* ingress Service type: ClusterIP behind an HTTPRoute, else service.type. */}}
{{- define "armonik.ingress.serviceType" -}}
  {{- if .Values.httpRoute.enabled -}}
    ClusterIP
  {{- else -}}
    {{ .Values.service.type }}
  {{- end -}}
{{- end -}}
