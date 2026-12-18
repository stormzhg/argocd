{{/* Single sign-on ("New UI"): validation and shared helpers. All of it is inert unless oidc.enabled=true. */}}

{{/* "true" when the pods use single sign-on; with oidc.connect=false the gateway and database stay deployed but nothing talks to them. */}}
{{- define "oidc.connected" -}}
{{- $o := .Values.oidc | default dict -}}
{{- if and $o.enabled (ne (toString (get $o "connect")) "false") -}}true{{- end -}}
{{- end -}}

{{- define "oidc.validate" -}}
{{- $o := .Values.oidc -}}
{{- if include "oidc.connected" . -}}
{{- $webRepo := ((.Values.weblayer).image).repository | default "" -}}
{{- if not (contains "cloud-console" $webRepo) -}}
{{- fail "oidc.connect=true sends the web layer's API calls through the login gateway, which only the New UI web layer image supports (weblayer.image.repository mstr-orchestrator/cloud-console). Select the New UI with mstrcli, or set oidc.connect=false to run another web layer." -}}
{{- end -}}
{{- end -}}
{{- if not (regexMatch "^https://[^/]+" ($o.publicUrl | default "")) -}}
{{- fail "oidc.publicUrl is required and must be an https URL like https://<console host>" -}}
{{- end -}}
{{- range $k := list "clientId" "issuerUri" -}}
{{- if not (index $o $k) -}}
{{- fail (printf "oidc.%s is required when oidc.enabled=true" $k) -}}
{{- end -}}
{{- end -}}
{{- /* A stray or invisible character in a URL (for example from a copy and paste) makes the identity provider answer 404 and the pods crash. */ -}}
{{- range $k := list "publicUrl" "issuerUri" "authorizationUri" "tokenUri" "jwksUri" "logoutUri" -}}
{{- $v := index $o $k -}}
{{- if and $v (not (regexMatch "^https?://[\\x21-\\x7e]+$" (toString $v))) -}}
{{- fail (printf "oidc.%s must be an http(s) URL made only of printable ASCII characters, without spaces; found %q" $k (toString $v)) -}}
{{- end -}}
{{- end -}}
{{- if not .Values.authz.bootstrapAdmins -}}
{{- fail "authz.bootstrapAdmins is required when oidc.enabled=true" -}}
{{- end -}}
{{- $proxy := $o.proxy | default dict -}}
{{- if and $proxy.url (not (regexMatch "^http://[^@/\\s]+/?$" $proxy.url)) -}}
{{- fail "oidc.proxy.url must look like http://host:port (no credentials, no path)" -}}
{{- end -}}
{{- $db := .Values.authz.db -}}
{{- if not (has $db.mode (list "external" "managed")) -}}
{{- fail "authz.db.mode must be external or managed" -}}
{{- end -}}
{{- if lookup "v1" "Namespace" "" .Release.Namespace -}}
{{- /* Only a real install or upgrade can see the cluster; helm template cannot. */ -}}
{{- $secrets := list (dict "name" $o.secretName "what" "oidc.secretName (key clientSecret)") -}}
{{- if (.Values.authz.token).secretName -}}
{{- $secrets = append $secrets (dict "name" .Values.authz.token.secretName "what" "authz.token.secretName (key signingKey)") -}}
{{- end -}}
{{- if eq $db.mode "external" -}}
{{- $secrets = append $secrets (dict "name" $db.external.secretName "what" "authz.db.external.secretName (keys username, password)") -}}
{{- end -}}
{{- range $s := $secrets -}}
{{- if not (lookup "v1" "Secret" $.Release.Namespace $s.name) -}}
{{- fail (printf "Secret %s from %s does not exist in namespace %s; create it before installing" $s.name $s.what $.Release.Namespace) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if eq $db.mode "external" -}}
{{- if not $db.external.host -}}
{{- fail "authz.db.external.host is required when authz.db.mode=external" -}}
{{- end -}}
{{- if not (has $db.external.sslMode (list "disable" "allow" "prefer" "require" "verify-ca" "verify-full")) -}}
{{- fail "authz.db.external.sslMode must be one of disable, allow, prefer, require, verify-ca, verify-full" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* The audience of the access token defaults to the client id. */}}
{{- define "oidc.audience" -}}
{{- .Values.oidc.audience | default .Values.oidc.clientId -}}
{{- end -}}

{{/* Claim names that were set (an empty string is a value: it disables that setting). */}}
{{- define "oidc.claimsEnv" -}}
{{- $claims := .Values.oidc.claims | default dict }}
{{- $envs := dict "userId" "USER_ID" "email" "EMAIL" "emailVerified" "EMAIL_VERIFIED" "name" "NAME" "groups" "GROUPS" "tenantId" "TENANT_ID" }}
{{- range $key, $suffix := $envs }}
{{- $v := get $claims $key }}
{{- if hasKey $claims $key }}
{{- if not (kindIs "invalid" $v) }}
- name: CMC_OIDC_CLAIM_{{ $suffix }}
  value: {{ $v | quote }}
{{- end }}
{{- end }}
{{- end }}
{{- end -}}

{{- define "oidc.publicUrl" -}}
{{- .Values.oidc.publicUrl | trimSuffix "/" -}}
{{- end -}}

{{- define "authz.managed" -}}
{{- eq .Values.authz.db.mode "managed" -}}
{{- end -}}

{{/* Whether a CA certificate is mounted into api-layer for the authz database connection. */}}
{{- define "authz.caMounted" -}}
{{- or (eq .Values.authz.db.mode "managed") .Values.authz.db.external.caCertificate -}}
{{- end -}}

{{- define "authz.caPath" -}}
/etc/secrets/cmc-authz-db/ca.crt
{{- end -}}

{{/* Secret holding the database username/password. */}}
{{- define "authz.credentialsSecret" -}}
{{- if eq (include "authz.managed" .) "true" -}}
{{- printf "%s-app" .Values.authz.db.managed.clusterName -}}
{{- else -}}
{{- .Values.authz.db.external.secretName -}}
{{- end -}}
{{- end -}}

{{/* Secret holding ca.crt (only ca.crt is mounted, never the CA private key). */}}
{{- define "authz.caSecret" -}}
{{- if eq (include "authz.managed" .) "true" -}}
{{- printf "%s-ca" .Values.authz.db.managed.clusterName -}}
{{- else -}}
{{- .Values.authz.db.external.secretName -}}
{{- end -}}
{{- end -}}

{{- define "authz.jdbcUrl" -}}
{{- $db := .Values.authz.db -}}
{{- if eq $db.mode "managed" -}}
{{- printf "jdbc:postgresql://%s-rw.%s.svc:5432/%s?sslmode=verify-full&sslrootcert=%s" $db.managed.clusterName .Release.Namespace $db.managed.database (include "authz.caPath" .) -}}
{{- else -}}
{{- $url := printf "jdbc:postgresql://%s:%v/%s?sslmode=%s" $db.external.host $db.external.port $db.external.database $db.external.sslMode -}}
{{- if $db.external.caCertificate -}}
{{- $url = printf "%s&sslrootcert=%s" $url (include "authz.caPath" .) -}}
{{- end -}}
{{- $url -}}
{{- end -}}
{{- end -}}

{{/* PostgreSQL image tag for the managed cluster: explicit value, else the release tag catalogue shipped in this chart. */}}
{{- define "authz.managed.imageTag" -}}
{{- $image := .Values.authz.db.managed.image -}}
{{- if $image.tag -}}
{{- $image.tag -}}
{{- else -}}
{{- $raw := .Files.Get (printf "config/tags-cmc-%s.json" .Values.global.version) -}}
{{- if not $raw -}}
{{- fail (printf "cannot resolve the cnpg-postgres tag: config/tags-cmc-%s.json not found; set authz.db.managed.image.tag" .Values.global.version) -}}
{{- end -}}
{{- $tag := "" -}}
{{- range (fromJson $raw).Services -}}
{{- if eq .name "cnpg-postgres" -}}{{- $tag = .tag -}}{{- end -}}
{{- end -}}
{{- if not $tag -}}
{{- fail "cnpg-postgres is not listed in the release tag catalogue; set authz.db.managed.image.tag" -}}
{{- end -}}
{{- $tag -}}
{{- end -}}
{{- end -}}

{{- define "oidc.apilayer.env" -}}
- name: CMC_AUTHZ_STORE
  value: postgres
- name: CMC_AUTHZ_MODE
  value: {{ .Values.authz.mode | quote }}
- name: CMC_AUTHZ_DB_URL
  value: {{ include "authz.jdbcUrl" . | quote }}
- name: CMC_AUTHZ_BOOTSTRAP_ADMINS
  value: {{ .Values.authz.bootstrapAdmins | quote }}
{{- if .Values.authz.defaultRole }}
- name: CMC_AUTHZ_DEFAULT_ROLE
  value: {{ .Values.authz.defaultRole | quote }}
{{- end }}
- name: CMC_OIDC_ENABLED
  value: "true"
- name: CMC_OIDC_ISSUER_URI
  value: {{ .Values.oidc.issuerUri | quote }}
{{- if .Values.oidc.jwksUri }}
- name: CMC_OIDC_JWKS_URI
  value: {{ .Values.oidc.jwksUri | quote }}
{{- end }}
- name: CMC_OIDC_AUDIENCE
  value: {{ include "oidc.audience" . | quote }}
{{- if .Values.oidc.tenantId }}
- name: CMC_OIDC_TENANT_ID
  value: {{ .Values.oidc.tenantId | quote }}
{{- end }}
{{- include "oidc.claimsEnv" . }}
{{- $proxy := .Values.oidc.proxy | default dict }}
{{- if $proxy.url }}
- name: CMC_OIDC_PROXY_URL
  value: {{ $proxy.url | quote }}
- name: CMC_OIDC_PROXY_NOPROXY
  value: {{ $proxy.noProxy | default "" | quote }}
{{- end }}
{{- end -}}

{{/* The credentials are read from files, not from environment variables (the api-layer imports /etc/secrets/*). */}}
{{- define "oidc.apilayer.volumeMounts" -}}
- mountPath: /etc/secrets/settings/cmc/authz/datasource
  name: cmc-authz-db-credentials
  readOnly: true
{{- if (.Values.authz.token).secretName }}
- mountPath: /etc/secrets/settings/cmc/authz/token
  name: cmc-authz-token
  readOnly: true
{{- end }}
{{- if eq (include "authz.caMounted" .) "true" }}
- mountPath: /etc/secrets/cmc-authz-db
  name: cmc-authz-db-ca
  readOnly: true
{{- end }}
{{- end -}}

{{- define "oidc.apilayer.volumes" -}}
- name: cmc-authz-db-credentials
  secret:
    secretName: {{ include "authz.credentialsSecret" . }}
    items:
      - key: username
        path: username
      - key: password
        path: password
{{- if (.Values.authz.token).secretName }}
- name: cmc-authz-token
  secret:
    secretName: {{ .Values.authz.token.secretName }}
    items:
      - key: signingKey
        path: signingKey
{{- end }}
{{- if eq (include "authz.caMounted" .) "true" }}
- name: cmc-authz-db-ca
  secret:
    secretName: {{ include "authz.caSecret" . }}
    items:
      - key: ca.crt
        path: ca.crt
{{- end }}
{{- end -}}

{{- define "gateway.env" -}}
{{- $url := include "oidc.publicUrl" . -}}
- name: SPRING_PROFILES_ACTIVE
  value: cmc
- name: SERVER_PORT
  value: {{ .Values.gateway.port | quote }}
- name: CMC_API_LAYER_URI
  value: http://mstr-api-layer-service:{{ .Values.apilayer.service.ports.http }}/
- name: CMC_OIDC_CLIENTID
  value: {{ .Values.oidc.clientId | quote }}
- name: SPRING_CONFIG_IMPORT
  value: "configtree:/etc/secrets/settings/"
- name: CMC_OIDC_ISSUERURI
  value: {{ .Values.oidc.issuerUri | quote }}
{{- range $env, $v := dict "CMC_OIDC_AUTHORIZATIONURI" .Values.oidc.authorizationUri "CMC_OIDC_TOKENURI" .Values.oidc.tokenUri "CMC_OIDC_JWKSURI" .Values.oidc.jwksUri "CMC_OIDC_LOGOUTURI" .Values.oidc.logoutUri }}
{{- if $v }}
- name: {{ $env }}
  value: {{ $v | quote }}
{{- end }}
{{- end }}
- name: CMC_OIDC_SCOPES
  value: {{ .Values.oidc.scopes | default "openid,profile,email,offline_access" | quote }}
- name: CMC_OIDC_REDIRECTURI
  value: {{ printf "%s/login/oauth2/code/oidc" $url | quote }}
- name: CMC_OIDC_POSTLOGINREDIRECTURI
  value: {{ printf "%s/#/login" $url | quote }}
- name: CMC_OIDC_POSTLOGOUTREDIRECTURI
  value: {{ printf "%s/" $url | quote }}
- name: CMC_SECURITY_ALLOWEDORIGINS
  value: {{ $url | quote }}
- name: CMC_SESSION_COOKIE_SECURE
  value: {{ hasPrefix "https://" $url | quote }}
{{- $proxy := .Values.oidc.proxy | default dict }}
{{- if $proxy.url }}
- name: CMC_PROXY_URL
  value: {{ $proxy.url | quote }}
- name: CMC_PROXY_NOPROXY
  value: {{ $proxy.noProxy | default "" | quote }}
{{- end }}
{{- end -}}

{{/* The client secret is read from a file by the gateway (Spring configtree), not from an environment variable. */}}
{{- define "gateway.volumeMounts" -}}
- mountPath: /etc/secrets/settings/cmc/oidc
  name: oidc-client-secret
  readOnly: true
{{- end -}}

{{- define "gateway.volumes" -}}
- name: oidc-client-secret
  secret:
    secretName: {{ .Values.oidc.secretName }}
    items:
      - key: clientSecret
        path: clientSecret
{{- end -}}
