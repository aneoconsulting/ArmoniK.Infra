#!/bin/sh
# Template-only render matrix (no cluster): each case must render with
# helm template, contain no unrendered '{{' leftovers, and schema-validate
# with kubeconform. fail_with cases assert the charts' render-time guards.
#
# KUBECONFORM=0 ./test/matrix.sh   skips schema validation (fast local pass).
# Valid fixtures live in charts/<chart>/ci/ (also linted by ct, once each);
# expected-failure and kube-version-variant fixtures live in test/fixtures/.
set -eu
cd "$(dirname "$0")/.."

KUBE_VERSION_DEFAULT="1.31.0"
KUBECONFORM="${KUBECONFORM:-1}"
SCHEMA_CACHE="$(mktemp -d)"
trap 'rm -rf "$SCHEMA_CACHE"' EXIT
failures=0
skips=0

if [ "$KUBECONFORM" = 1 ] && ! command -v kubeconform >/dev/null; then
  echo "kubeconform not found; install it or run with KUBECONFORM=0" >&2
  exit 2
fi

validate() { # <kube-version>; manifests on stdin
  kubeconform -strict -summary -kubernetes-version "$1" \
    -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
    -ignore-missing-schemas \
    -cache "$SCHEMA_CACHE"
}

# ok <name> <chart-dir> [--kube-version V] [helm args...]
ok() {
  name="$1"
  chart="$2"
  kube_version="$KUBE_VERSION_DEFAULT"
  shift 2
  while :; do
    case "${1:-}" in
      --kube-version) kube_version="$2"; shift 2 ;;
      *) break ;;
    esac
  done
  echo "=== ok: $name"
  # stderr stays out of the manifest stream: helm warnings would corrupt it.
  if ! out=$(helm template "test-$name" "charts/$chart" --kube-version "$kube_version" "$@" 2>"$SCHEMA_CACHE/stderr"); then
    echo "FAIL(render) $name"; tail -5 "$SCHEMA_CACHE/stderr"; failures=$((failures+1)); return 0
  fi
  # document-aware: skips third-party subchart docs, allows the ESO and
  # Grafana '{{ }}' shapes where they belong; see test/check-unrendered.awk
  if ! printf '%s\n' "$out" | awk -f test/check-unrendered.awk; then
    echo "FAIL(unrendered template left in output) $name"
    failures=$((failures+1)); return 0
  fi
  if [ "$KUBECONFORM" = 1 ] && ! printf '%s\n' "$out" | validate "$kube_version"; then
    echo "FAIL(schema) $name"; failures=$((failures+1))
  fi
}

# fail_with <name> <chart-dir> <grep-pattern> [helm args...]
fail_with() {
  name="$1"
  chart="$2"
  pattern="$3"
  shift 3
  echo "=== fail_with: $name"
  if out=$(helm template "test-$name" "charts/$chart" --kube-version "$KUBE_VERSION_DEFAULT" "$@" 2>&1 >/dev/null); then
    echo "FAIL(expected render error, got success) $name"; failures=$((failures+1)); return 0
  fi
  if ! printf '%s\n' "$out" | grep -qF "$pattern"; then
    echo "FAIL(wrong error) $name: expected $pattern"; printf '%s\n' "$out" | tail -3
    failures=$((failures+1))
  fi
}

skip() { # <name> <reason>
  echo "=== SKIP: $1 -- $2"
  skips=$((skips+1))
}

# --- defaults, one per chart ---------------------------------------------
ok activemq-defaults      activemq
ok control-plane-defaults armonik-control-plane
# partitions-guard makes a partition-less compute-plane a render error, so the
# chart has no valid default render; ci/partitions-values.yaml covers the rest.
fail_with compute-plane-defaults armonik-compute-plane \
  "requires at least one non-null partition"
# The chart carries no defaults of its own (all configuration is done in the parent chart); set here
# what the umbrella defaults to (see charts/armonik/values.yaml): seq >=2026.x fails the render unless
# one first-run auth option is set, and postgresql, left unstated, renders a Cluster with null
# spec.postgresql and spec.bootstrap.initdb.
ok dependencies-defaults  armonik-dependencies --set seq.firstRunNoAuthentication=true \
  --set postgresql.enabled=false
ok operators-defaults     armonik-operators
ok umbrella-defaults      armonik
# urlsSecretName has no chart default; ci/default-values.yaml covers the rest.
fail_with ingress-defaults armonik-ingress \
  "specify urlsSecretName or at least one of"

# --- conditional variants --------------------------------------------------
ok umbrella-minimal       armonik               -f charts/armonik/ci/minimal-values.yaml
ok umbrella-mountpath     armonik               -f charts/armonik/ci/minimal-values.yaml --set global.armonik.mountPath=/etc/armonik
ok umbrella-layered-operators armonik           -f charts/armonik/ci/layered-operators-values.yaml
ok umbrella-mongodb-exporter     armonik        -f charts/armonik/ci/mongodb-exporter-values.yaml
ok umbrella-mongodb-exporter-tls armonik        -f charts/armonik/ci/mongodb-exporter-tls-values.yaml
ok umbrella-postgresql-certmanager armonik       -f charts/armonik/ci/postgresql-certmanager-values.yaml
ok umbrella-authz         armonik               -f charts/armonik/ci/authz-values.yaml
ok umbrella-legacy        armonik               -f charts/armonik/ci/legacy-values.yaml
ok operators-keycloak     armonik-operators     --set global.armonik.operators.keycloakOperator.deploy=true
ok umbrella-keycloak      armonik               -f charts/armonik/ci/keycloak-values.yaml
ok compute-partitions     armonik-compute-plane -f charts/armonik-compute-plane/ci/partitions-values.yaml
ok compute-keda-off       armonik-compute-plane -f charts/armonik-compute-plane/ci/keda-off-values.yaml
ok compute-fluent-bit-sidecar armonik-compute-plane -f charts/armonik-compute-plane/ci/partitions-values.yaml \
  --set fluentBit.isDaemonSet=false --set fluentBit.configMapName=fluent-bit-config
# The worker and fluent-bit run as native sidecars (restartable init containers).
fail_with compute-kube-1.28 armonik-compute-plane "incompatible with Kubernetes v1.28.0" \
  -f charts/armonik-compute-plane/ci/partitions-values.yaml --kube-version 1.28.0
ok control-authz-full     armonik-control-plane -f charts/armonik-control-plane/ci/authorization-values.yaml
ok control-legacy-rbac-full armonik-control-plane -f charts/armonik-control-plane/ci/rbac-values.yaml
ok control-headless-init  armonik-control-plane -f charts/armonik-control-plane/ci/headless-init-values.yaml
ok ingress-near-default   armonik-ingress       -f charts/armonik-ingress/ci/default-values.yaml
ok ingress-tls-mtls       armonik-ingress       -f charts/armonik-ingress/ci/tls-mtls-values.yaml
ok ingress-gateway        armonik-ingress       -f charts/armonik-ingress/ci/gateway-values.yaml
ok ingress-lb             armonik-ingress       -f charts/armonik-ingress/ci/lb-values.yaml
ok ingress-patches        armonik-ingress       -f charts/armonik-ingress/ci/patch-values.yaml
ok ingress-sso            armonik-ingress       -f charts/armonik-ingress/ci/sso-values.yaml
ok ingress-sso-tls-mtls   armonik-ingress       -f charts/armonik-ingress/ci/sso-tls-mtls-values.yaml
ok ingress-sso-eso        armonik-ingress       -f charts/armonik-ingress/ci/sso-eso-values.yaml
ok ingress-sso-legacy-group armonik-ingress     -f charts/armonik-ingress/ci/sso-legacy-group-values.yaml
ok umbrella-sso-netpol    armonik               --set networkPolicy.enabled=true \
  --set ingress.sso.enabled=true --set ingress.sso.publicUrl=https://armonik.example.com \
  --set ingress.sso.oauth2Proxy.issuerUrl=https://idp.example.com \
  --set ingress.sso.oauth2Proxy.clientId=armonik --set ingress.sso.oauth2Proxy.existingSecret=oauth2 \
  --set 'ingress.sso.networkPolicy.idpEgressCidrs={198.51.100.0/24}'
ok activemq-pdb           activemq              -f charts/activemq/ci/pdb-values.yaml
ok activemq-tls           activemq              -f charts/activemq/ci/tls-values.yaml
ok activemq-patches       activemq              -f charts/activemq/ci/patch-values.yaml
ok umbrella-no-control-plane armonik -f charts/armonik/ci/minimal-values.yaml --set control-plane.enabled=false
ok compute-patches        armonik-compute-plane -f charts/armonik-compute-plane/ci/patch-values.yaml
ok control-patches        armonik-control-plane -f charts/armonik-control-plane/ci/patch-values.yaml
ok umbrella-external-store armonik -f charts/armonik/ci/external-store-values.yaml
ok ingress-external-store armonik-ingress -f charts/armonik-ingress/ci/default-values.yaml \
  --set urlsSecretName=armonik/urls --set urlsSecretStoreName=vault-backend \
  --set urlsSecretStoreKind=ClusterSecretStore --set urlsSecretVersion=7

# --- render-time guards ------------------------------------------------
fail_with ingress-mtls-without-tls armonik-ingress \
  "mTLS requires TLS to be enabled" \
  -f test/fixtures/armonik-ingress/mtls-no-tls-values.yaml
fail_with ingress-httproute-no-gateway armonik-ingress \
  "httpRoute.enabled=true requires either gateway.enabled=true or httpRoute.parentRefs" \
  -f test/fixtures/armonik-ingress/httproute-no-gateway-values.yaml
fail_with ingress-sso-gateway armonik-ingress \
  "sso.enabled is not supported with gateway mode yet" \
  -f charts/armonik-ingress/ci/sso-values.yaml -f test/fixtures/armonik-ingress/sso-gateway-values.yaml
# The later --kube-version wins: oauth2-proxy is a native sidecar, refused before 1.29.
fail_with ingress-sso-before-1.29 armonik-ingress \
  "sso.enabled needs Kubernetes 1.29 or later" \
  -f charts/armonik-ingress/ci/sso-values.yaml --kube-version 1.28.0
# Each authorization model refuses the values of the other, which its Core would ignore
fail_with control-legacy-rbac armonik-control-plane \
  "these values configure the authentication of an ArmoniK Core before the grants authorization" \
  -f test/fixtures/armonik-control-plane/legacy-rbac-values.yaml
fail_with control-legacy-with-grants armonik-control-plane \
  "these values configure the grants authorization of ArmoniK Core" \
  -f charts/armonik-control-plane/ci/rbac-values.yaml --set authorization.authentication=Xfcc
fail_with ingress-grants-with-legacy-sso armonik-ingress \
  "sso.identityMode needs global.armonik.coreAuthorization legacy" \
  -f charts/armonik-ingress/ci/sso-legacy-group-values.yaml --set global.armonik.coreAuthorization=grants
fail_with umbrella-unknown-model armonik \
  "value must be one of 'grants', 'legacy'" \
  --set global.armonik.coreAuthorization=rbac
fail_with control-unknown-method armonik-control-plane \
  "holds \"Mtls\": use None, or Xfcc, Token and Proxy" \
  --set authorization.authentication=Mtls
# The methods must match the identity the ingress writes
fail_with umbrella-proxy-without-sso armonik \
  "selects Proxy, but ingress.sso.enabled is false" \
  --set control-plane.authorization.authentication=Proxy
fail_with umbrella-keycloak-without-sso armonik \
  "global.armonik.keycloak.enabled needs ingress.sso.enabled" \
  -f charts/armonik/ci/keycloak-values.yaml --set ingress.sso.enabled=false \
  --set control-plane.authorization.authentication=None
fail_with umbrella-sso-authz-without-proxy armonik \
  "does not select Proxy" \
  -f charts/armonik/ci/authz-values.yaml --set control-plane.authorization.authentication=Xfcc
fail_with umbrella-envsecret-without-eso armonik \
  "envSecret and envFromSecret require ExternalSecretsOperator" \
  --set global.armonik.operators.externalSecrets.available=false \
  --set global.armonik.operators.externalSecrets.deploy=false \
  --set dependencies.mongodb-exporter.enabled=false
fail_with umbrella-layered-without-prometheus-url armonik \
  "global.armonik.monitoring.prometheusUrl resolved empty" \
  -f charts/armonik/ci/layered-operators-values.yaml \
  --set global.armonik.monitoring.prometheusUrl=
fail_with mongodb-exporter-without-mongo armonik \
  "requires dependencies.mongodb (psmdb-db) to be enabled" \
  --set dependencies.mongodb-exporter.enabled=true \
  --set dependencies.mongodb.enabled=false
fail_with mongodb-exporter-without-eso armonik \
  "requires the ExternalSecrets operator" \
  --set dependencies.mongodb-exporter.enabled=true \
  --set global.armonik.operators.externalSecrets.available=false \
  --set global.armonik.operators.externalSecrets.deploy=false
fail_with umbrella-store-kind-without-name armonik \
  "storeKind \"ClusterSecretStore\" needs a storeName" \
  -f charts/armonik/ci/layered-operators-values.yaml \
  --set conf.control.envFromSecret.X.secret=s \
  --set conf.control.envFromSecret.X.field=f \
  --set conf.control.envFromSecret.X.storeKind=ClusterSecretStore
fail_with umbrella-bad-loglevel armonik \
  "conf.log.minimumLevel \"Bogus\" is invalid" \
  -f charts/armonik/ci/minimal-values.yaml --set conf.log.minimumLevel=Bogus
fail_with compute-patch-builds-list armonik-compute-plane \
  "podSpecPatch.containers: the chart builds containers" \
  -f test/fixtures/armonik-compute-plane/patch-list-values.yaml
fail_with control-patch-builds-list armonik-control-plane \
  "containerPatch.env: the chart builds env" \
  -f test/fixtures/armonik-control-plane/patch-list-values.yaml

echo
echo "matrix: $skips case(s) skipped"
if [ "$failures" -eq 0 ]; then
  echo "matrix: all cases passed"
else
  echo "matrix: $failures case(s) failed"
fi
exit "$((failures > 0))"
