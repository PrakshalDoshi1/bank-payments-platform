{{- define "payments.image" -}}
{{- if .Values.image.digest -}}
{{ .Values.image.repository }}@{{ .Values.image.digest }}
{{- else -}}
{{ .Values.image.repository }}:{{ .Values.image.tag }}
{{- end -}}
{{- end }}

{{- define "payments.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end }}

{{- define "payments.podSecurity" -}}
runAsNonRoot: true
runAsUser: {{ . }}
runAsGroup: {{ . }}
fsGroup: {{ . }}
seccompProfile:
  type: RuntimeDefault
{{- end }}

{{/*
Fetches secrets from OpenBao into a memory-only volume before the main container starts.
Arguments: root, role (OpenBao role), keys (space-separated names).
*/}}
{{- define "payments.fetchSecrets" -}}
- name: fetch-secrets
  image: {{ .root.Values.openbao.image }}
  command: [sh, -ec]
  args:
    - |
      # OpenBao is locked after a restart, so keep trying until it is opened.
      until BAO_TOKEN=$(bao write -field=token auth/kubernetes/login role="$ROLE" jwt=@/var/run/openbao/token); do
        echo "waiting for OpenBao"
        sleep 3
      done
      export BAO_TOKEN
      for key in $KEYS; do
        bao kv get -mount=secret -field="$key" "payments/$key" > "/secrets/$key"
        chmod 0400 "/secrets/$key"
      done
  env:
    - {name: BAO_ADDR, value: {{ .root.Values.openbao.address | quote }}}
    - {name: HOME, value: /tmp}
    - {name: ROLE, value: {{ .role | quote }}}
    - {name: KEYS, value: {{ .keys | quote }}}
  securityContext:
    {{- include "payments.containerSecurity" .root | nindent 4 }}
  resources:
    requests: {cpu: 10m, memory: 64Mi}
    limits: {cpu: 500m, memory: 192Mi}
  volumeMounts:
    - {name: secrets, mountPath: /secrets}
    - {name: openbao-token, mountPath: /var/run/openbao, readOnly: true}
    - {name: tmp, mountPath: /tmp}
{{- end }}

{{- define "payments.secretVolumes" -}}
- name: secrets
  emptyDir: {medium: Memory, sizeLimit: 1Mi}
- name: openbao-token
  projected:
    sources:
      - serviceAccountToken: {path: token, audience: openbao, expirationSeconds: 600}
- name: tmp
  emptyDir: {sizeLimit: 64Mi}
{{- end }}
