{{/*
Name shared by the nginx conf Secret, its ExternalSecret, and the SecretStore with its RBAC.
*/}}
{{- define "armonik.ingress.confName" -}}
  {{- include "armonik.fullname" . | printf "%s-nginx-conf" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
nginx locations proxying /seq/ to $seq_upstream.
*/}}
{{- define "armonik.seq.locations" }}
location = /seq {
    rewrite ^ $scheme://$http_host/seq/ permanent;
}

location /seq/ {
    proxy_set_header Host $http_host;
    proxy_set_header Accept-Encoding "";
    rewrite ^/seq/(.*) /$1 break;
    proxy_pass $seq_upstream$uri$is_args$args;

    sub_filter '<head>' '<head><base href="${real_scheme}://${http_host}/seq/">';
    sub_filter_once on;
    proxy_hide_header content-security-policy;
}
{{- end }}


{{/*
nginx locations proxying the Keycloak path to $keycloak_upstream, URI unchanged (Keycloak runs with
that http-relative-path). Keycloak builds its public URLs from the X-Forwarded-* headers. Outside of
the SSO: it serves the login itself. Takes {root, sso}.
*/}}
{{- define "armonik.keycloak.locations" }}
{{- $path := (include "armonik.keycloak" .root | fromYaml).path }}
location = {{ $path }} {
    return 301 $real_scheme://$http_host{{ $path }}/;
}

location ^~ {{ $path }}/ {
    {{- if .sso }}
    auth_request off;
    {{- end }}
    proxy_pass $keycloak_upstream;
    proxy_set_header Host $http_host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $real_scheme;
    # The host and port the client used: $server_port is nginx's own, behind the Service
    proxy_set_header X-Forwarded-Host $http_host;
    # Keycloak's cookies and redirects exceed the 4 KB default
    proxy_buffer_size 64k;
    proxy_buffers 8 64k;
    proxy_busy_buffers_size 128k;
}
{{- end }}

{{/*
nginx locations proxying /grafana/ to $grafana_upstream.
*/}}
{{- /* Grafana runs with a path-less root_url and never learns its public path, so it is injected
        below and one Grafana serves under any prefix. For a per-cluster Grafana, derive the path
        from the cluster key. */}}
{{- define "armonik.grafana.locations" }}
{{- $grafanaPath := "/grafana" }}
location = {{ $grafanaPath }}{
    rewrite ^ $real_scheme://$http_host{{ $grafanaPath }}/ permanent;
}

location {{ $grafanaPath }}/ {
    proxy_set_header Host $http_host;
    # sub_filter needs an uncompressed body
    proxy_set_header Accept-Encoding "";

    rewrite ^{{ $grafanaPath }}/(.*) /$1 break;

    proxy_pass $grafana_upstream$uri$is_args$args;

    # <base> covers Grafana's relative URLs (assets, API), appSubUrl the absolute ones it
    # builds itself. Literal matches, so both need a path-less root_url: guarded in the
    # umbrella (armonik/templates/validate.yaml). Checked against grafana 11.6.1.
    sub_filter '<base href="/" />' '<base href="{{ $grafanaPath }}/" />';
    sub_filter '"appSubUrl":""' '"appSubUrl":"{{ $grafanaPath }}"';

    sub_filter_once on;
    # Same for Location headers, relative or upstream-absolute.
    proxy_redirect / $real_scheme://$http_host{{ $grafanaPath }}/;
    proxy_redirect $grafana_upstream/ $real_scheme://$http_host{{ $grafanaPath }}/;
}

location {{ $grafanaPath }}/api/live {
    proxy_set_header Host $http_host;

    rewrite ^{{ $grafanaPath }}/(.*) /$1 break;

    proxy_http_version 1.1;

    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;

    proxy_pass $grafana_upstream$uri$is_args$args;
}
{{- end }}

{{/*
nginx configuration: the http-level resolver, maps and upstream once, then one server per port
role. With useEso, an upstream absent from values becomes an ESO template reference to the URLs
Secret key (control-plane, seq, grafana).

Usage:
{{- dict "root" . "useEso" true | include "armonik.conf.render" }}
*/}}
{{- define "armonik.conf.render" -}}
{{- $root := .root -}}
{{- $useEso := .useEso -}}
{{- $sso := include "armonik.ingress.sso" $root | fromYaml }}
{{- $legacy := eq (include "armonik.coreAuthorization" $root) "legacy" }}
{{- $lbHost := include "armonik.fullname" $root | printf "%s-load-balancer" | trunc 63 | trimSuffix "-" }}
{{- $svcSuffix := printf "%s.svc.%s" (include "armonik.namespace" $root) (include "armonik.clusterDomain" $root) }}
resolver kube-dns.kube-system ipv6=off;

map $http_accept_language $accept_language {
    default en;
    ~*^en en;
}
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}
map $http_x_forwarded_proto $real_scheme {
default   $scheme;
https     https;
}

{{- if and $legacy $root.Values.mtls.enabled }}
{{- $cnPattern := include "armonik.ingress.mtlsCnPattern" $root.Values }}
{{- $headers := include "armonik.ingress.identityHeaders" $root.Values | fromYaml }}
# Legacy Core: the CN and fingerprint of the client certificate, or those a trustedCommonNames
# proxy forwards
map $ssl_client_s_dn $ssl_client_s_dn_cn {
    default "";
    ~CN=(?<CN>[^,/]+) $CN;
}
map "{{ $headers.commonName.var }}|$ssl_client_s_dn_cn" $client_cn {
    default $ssl_client_s_dn_cn;
{{- if $cnPattern }}
    ~^(.+)\|({{ $cnPattern }})$ {{ $headers.commonName.var }};
{{- end }}
}
map "{{ $headers.fingerprint.var }}|$ssl_client_s_dn_cn" $client_fingerprint {
    default $ssl_client_fingerprint;
{{- if $cnPattern }}
    ~^(.+)\|({{ $cnPattern }})$ {{ $headers.fingerprint.var }};
{{- end }}
}
{{- end }}
{{- if $sso.enabled }}
{{ include "armonik.ingress.conf.ssoMaps" $root }}
{{- end }}

upstream armonik {
    zone armonik_zone 32k;
    {{- if $root.Values.loadBalancer.enabled }}
    # gRPC through the multi-cluster load balancer
    server {{ $lbHost }}.{{ $svcSuffix }}:{{ $root.Values.loadBalancer.conf.listenPort }} resolve;
    {{- else if $root.Values.control_plane_url }}
    # External control-plane URL
    server {{ $root.Values.control_plane_url | quote }} resolve;
    {{- else if $useEso }}
    server {{`{{ index . "control-plane" | quote }}`}} resolve;
    {{- end }}
    keepalive 128;
    keepalive_time 8h;
    keepalive_timeout 1h;
}
{{- range list "web" "grpc" }}

{{ dict "root" $root "useEso" $useEso "role" . | include "armonik.ingress.conf.server" }}
{{- end }}
{{- end -}}

{{/*
One nginx server: role web listens on 8080 (8443 with TLS), role grpc on 9080 (9443 with TLS). The
ports follow tls.enabled alone, as nginx terminates TLS whenever it is set; the Service targets
come from armonik.ingress.containerPort. With SSO the web server authenticates through
oauth2-proxy instead of client certificates.

Usage:
{{ dict "root" $root "useEso" $useEso "role" "web" | include "armonik.ingress.conf.server" }}
*/}}
{{- define "armonik.ingress.conf.server" -}}
{{- $root := .root -}}
{{- $tls := $root.Values.tls.enabled | default false }}
{{- $mtls := $root.Values.mtls.enabled | default false }}
{{- $ports := index (dict "web" (list 8080 8443) "grpc" (list 9080 9443)) .role }}
{{- if not $ports }}
  {{- printf "armonik.ingress.conf.server: unknown role %q, expected web or grpc" .role | fail }}
{{- end }}
{{- $sso := include "armonik.ingress.sso" $root | fromYaml }}
{{- $ssoWeb := and $sso.enabled (eq .role "web") }}
{{- $port := $tls | empty | ternary (index $ports 0) (index $ports 1) -}}
server {
    # {{ .role }} port
    {{- if $tls }}
    # TLS enabled
    listen {{ $port }} ssl;
    listen [::]:{{ $port }} ssl;
    http2 on;
    {{- if or $root.Values.tls.ssl.certificatePath $root.Values.tls.ssl.keyPath }}
    ssl_certificate     {{ default "/ingress/tls.crt" $root.Values.tls.ssl.certificatePath | quote}};
    ssl_certificate_key {{ default "/ingress/tls.key" $root.Values.tls.ssl.keyPath | quote}};
    {{- else }}
    # TLS enabled but no certificate paths: mount the certificate at /ingress, or set tls.ssl.certificatePath and tls.ssl.keyPath
    {{- end }}
    {{- if and $mtls (not $ssoWeb) }}
    ssl_verify_client on;
    ssl_client_certificate /ingressclient/ca.crt;
    {{- else }}
    ssl_verify_client off;
    {{- if eq (include "armonik.coreAuthorization" $root) "legacy" }}
    {{- $headers := include "armonik.ingress.identityHeaders" $root.Values | fromYaml }}
    proxy_hide_header {{ $headers.commonName.name }};
    proxy_hide_header {{ $headers.fingerprint.name }};
    {{- end }}
    {{- end }}
    ssl_protocols {{ default "TLSv1.2 TLSv1.3" $root.Values.tls.ssl.protocols }};
    ssl_ciphers {{ default "EECDH+AESGCM:EECDH+AES256" $root.Values.tls.ssl.ciphers }};
    ssl_conf_command Ciphersuites {{ default "TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256" $root.Values.tls.ssl.cipherSuites }};
    {{- else }}
    # TLS disabled
    listen {{ $port }};
    listen [::]:{{ $port }};
    http2 on;
    {{- end }}

    sendfile on;
    tcp_nopush on;
    {{- if $ssoWeb }}

    # SSO: on the publicUrl host only, see $sso_redirect
    if ($sso_redirect) {
        return 302 {{ $sso.publicUrl }}$request_uri;
    }
    # SSO: every location requires an oauth2-proxy session unless it turns auth_request off
    auth_request /oauth2/auth;
    error_page 401 = @sso_login;
    # Pass on the session cookie oauth2-proxy renews (cookieRefresh)
    auth_request_set $auth_cookie $upstream_http_set_cookie;
    add_header Set-Cookie $auth_cookie;
    {{- end }}
{{ include "armonik.ingress.conf.locations" . }}
}
{{- end -}}

{{/*
The locations of one server, with the server-level directives between them (upstream variables,
buffering). Takes the server's dict. Both roles serve every route, except with SSO: the web server
adds the oauth2-proxy routes, the grpc server keeps the gRPC API alone.
*/}}
{{- define "armonik.ingress.conf.locations" -}}
{{- $root := .root -}}
{{- $useEso := .useEso -}}
{{- $guiHost := include "armonik.fullname" $root | printf "%s-gui" | trunc 63 | trimSuffix "-" }}
{{- $svcSuffix := printf "%s.svc.%s" (include "armonik.namespace" $root) (include "armonik.clusterDomain" $root) }}
{{- $sso := include "armonik.ingress.sso" $root | fromYaml }}
{{- if and $sso.enabled (eq .role "grpc") }}
{{- include "armonik.ingress.conf.apiLocation" . }}
    location / {
        return 404;
    }
{{- else }}
{{- if $sso.enabled }}
{{- include "armonik.ingress.conf.ssoLocations" . }}
{{- end }}
    location = / {
        rewrite ^ $scheme://$http_host/admin/$accept_language/;
    }
    location = /admin {
        rewrite ^ $scheme://$http_host/admin/$accept_language/;
    }
    location = /admin/ {
        rewrite ^ $scheme://$http_host/admin/$accept_language/;
    }
    location = /admin/en {
        rewrite ^ $scheme://$http_host/admin/en/;
    }
    set $admin_app_upstream http://{{ $guiHost }}.{{ $svcSuffix }}:1080;
    location /admin/ {
        proxy_pass $admin_app_upstream$uri$is_args$args;
    }
{{- include "armonik.ingress.conf.apiLocation" . }}

    location /static/ {
        alias /static/;
    }

    proxy_buffering off;
    proxy_request_buffering off;
    {{- if $root.Values.seq_url }}
    set $seq_upstream {{ $root.Values.seq_url | quote }};
    {{ include "armonik.seq.locations" $root }}
    {{- else if $useEso }}
    {{`{{- if index . "seq" }}`}}
    set $seq_upstream {{`{{ index . "seq" | quote }}`}};
    {{ include "armonik.seq.locations" $root }}
    {{`{{- end }}`}}
    {{- end }}

    {{- if (include "armonik.keycloak" $root | fromYaml).enabled }}
    {{- $keycloakArgs := dict "root" $root "sso" (and $sso.enabled (eq .role "web")) }}
    {{- if $root.Values.keycloak_url }}
    set $keycloak_upstream {{ $root.Values.keycloak_url | quote }};
    {{ include "armonik.keycloak.locations" $keycloakArgs }}
    {{- else if $useEso }}
    {{`{{- if index . "keycloak" }}`}}
    set $keycloak_upstream {{`{{ index . "keycloak" | quote }}`}};
    {{ include "armonik.keycloak.locations" $keycloakArgs }}
    {{`{{- end }}`}}
    {{- end }}
    {{- end }}

    {{- if $root.Values.grafana_url }}
    set $grafana_upstream {{ $root.Values.grafana_url | quote }};
    {{ include "armonik.grafana.locations" $root }}
    {{- else if $useEso }}
    {{`{{- if index . "grafana" }}`}}
    set $grafana_upstream {{`{{ index . "grafana" | quote }}`}};
    {{ include "armonik.grafana.locations" $root }}
    {{`{{- end }}`}}
    {{- end }}
{{- end }}
{{- end -}}

{{/*
The gRPC API location (also gRPC-web). nginx writes at most one identity in the format the deployed
ArmoniK Core reads (global.armonik.coreAuthorization), replacing whatever the client sent, and clears
the others, those of the other model included, so a Core of the other model finds no identity: the
SSO session on the web server under SSO, else the verified client certificate with mTLS, else none.
grants: the user and groups of the session (Core method Proxy), the certificate in XFCC (Xfcc);
Authorization is cleared where nginx writes an identity, Core refusing a request with two
credentials, and passed through elsewhere for the Token method. legacy: the CN of the session with
sso.fingerprint, the certificate CN and fingerprint (or those of a trustedCommonNames proxy, the
impersonation headers passing through). An empty value makes nginx drop the header.
*/}}
{{- define "armonik.ingress.conf.apiLocation" -}}
{{- $root := .root -}}
{{- $mtls := $root.Values.mtls.enabled | default false }}
{{- $headers := include "armonik.ingress.identityHeaders" $root.Values | fromYaml }}
{{- $sso := include "armonik.ingress.sso" $root | fromYaml }}
{{- $ssoWeb := and $sso.enabled (eq .role "web") }}
{{- $legacy := eq (include "armonik.coreAuthorization" $root) "legacy" }}
{{- $grantsKeys := list "certificate" "user" "groups" }}
{{- $legacyKeys := list "commonName" "fingerprint" "impersonationUsername" "impersonationId" }}
    location ~* ^/armonik\. {
        {{- if $ssoWeb }}
        auth_request /oauth2/auth;
        error_page 401 = @grpc_unauthenticated;
        # Authenticated but refused by oauth2-proxy (allowedGroups, emailDomains)
        error_page 403 = @grpc_permission_denied;
        auth_request_set $auth_cookie $upstream_http_set_cookie;
        auth_request_set $sso_identity {{ $sso.identityVar }};
        # One line, groups joined by commas, as ArmoniK Core reads it
        auth_request_set $sso_groups $upstream_http_x_auth_request_groups;
        # Identity from the SSO session only, never from the client
        {{- if $legacy }}
        grpc_set_header {{ $headers.commonName.name }} $sso_cn;
        grpc_set_header {{ $headers.fingerprint.name }} "{{ $sso.fingerprint }}";
        grpc_set_header {{ $headers.impersonationUsername.name }} "";
        grpc_set_header {{ $headers.impersonationId.name }} "";
        {{- range $grantsKeys }}
        grpc_set_header {{ (index $headers .).name }} "";
        {{- end }}
        {{- else }}
        grpc_set_header {{ $headers.user.name }} $sso_identity;
        grpc_set_header {{ $headers.groups.name }} $sso_groups;
        grpc_set_header {{ $headers.certificate.name }} "";
        grpc_set_header Authorization "";
        {{- range $legacyKeys }}
        grpc_set_header {{ (index $headers .).name }} "";
        {{- end }}
        {{- end }}
        {{- else if $mtls }}
        {{- if $legacy }}
        grpc_set_header {{ $headers.commonName.name }} $client_cn;
        grpc_set_header {{ $headers.fingerprint.name }} $client_fingerprint;
        {{- range $grantsKeys }}
        grpc_set_header {{ (index $headers .).name }} "";
        {{- end }}
        {{- else }}
        # The client certificate verified on this server, in the Envoy XFCC format. No Hash:
        # $ssl_client_fingerprint is SHA-1 where Envoy writes SHA-256
        grpc_set_header {{ $headers.certificate.name }} "Cert=\"$ssl_client_escaped_cert\"";
        grpc_set_header {{ $headers.user.name }} "";
        grpc_set_header {{ $headers.groups.name }} "";
        grpc_set_header Authorization "";
        {{- range $legacyKeys }}
        grpc_set_header {{ (index $headers .).name }} "";
        {{- end }}
        {{- end }}
        {{- else }}
        # No identity verified here: never forward one sent by the client
        {{- range concat $grantsKeys $legacyKeys }}
        grpc_set_header {{ (index $headers .).name }} "";
        {{- end }}
        {{- end }}
        grpc_pass grpc://armonik;
        # A whole gRPC stream seems to count as one body, so disable the size limit.
        client_max_body_size 0;
        # 30-day read timeout so long tasks do not raise a gRPC exception.
        # TODO: find a better configuration
        proxy_read_timeout 30d;
        proxy_send_timeout 1d;
        grpc_read_timeout 30d;
        grpc_send_timeout 1d;
    }
{{- end -}}
