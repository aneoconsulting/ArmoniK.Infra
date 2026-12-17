# ArmoniK Helm Charts — User Guide

A practical guide to deploying ArmoniK with the ArmoniK Helm charts. Examples below are for illustration only.

## Table of contents

1. [Overview](#1-overview)
2. [Getting the charts](#2-getting-the-charts)
3. [Deploy ArmoniK](#3-deploy-armonik)
4. [Modularity: enable / disable](#4-modularity-enable--disable)
5. [Compute planes as independent releases](#5-compute-planes-as-independent-releases)
6. [TLS: enable, disable, custom issuer](#6-tls-enable-disable-custom-issuer)
7. [Cheat sheet](#7-cheat-sheet)

---

## 1. Overview

ArmoniK is deployed with an **umbrella chart** (`armonik`) made of subcharts you enable or disable through values. Each subchart can also be installed **on its own**, in its own release.

```mermaid
flowchart TD
    U[armonik<br/>umbrella] --> O[operators]
    U --> CP[control-plane]
    U --> CMP[compute-plane]
    U --> I[ingress]
    U --> D[dependencies]
    D --> DB[mongodb / redis<br/>activemq / grafana...]
```

| Chart | Role | Toggle in the umbrella |
| --- | --- | --- |
| `armonik-operators` | KEDA, cert-manager, External Secrets, Percona operator, Prometheus stack | `global.armonik.operators.<op>.deploy` |
| `armonik-control-plane` | Submitter, metrics-exporter, init job | `control-plane.enabled` |
| `armonik-compute-plane` | Partitions (polling-agent + worker), one Deployment each | `compute-plane.enabled` |
| `armonik-ingress` | Nginx (gRPC/HTTP), admin GUI, TLS/mTLS | `ingress.enabled` |
| `armonik-dependencies` | MongoDB, Redis, ActiveMQ, RabbitMQ, Grafana, Fluent Bit, Seq | `dependencies.<name>.enabled` |
| `armonik-common` | Library chart: shared helpers and `global.armonik` defaults | none (not deployable) |

> **Rule of thumb:** `enabled: true/false` for a component, `deploy` / `available` for an operator.

---

## 2. Getting the charts

The charts are published as **OCI artifacts on Docker Hub**, one repository per chart:

| Chart | OCI reference |
| --- | --- |
| Umbrella | `oci://registry-1.docker.io/dockerhubaneo/armonik` |
| Operators | `oci://registry-1.docker.io/dockerhubaneo/armonik-operators` |
| Control plane | `oci://registry-1.docker.io/dockerhubaneo/armonik-control-plane` |
| Compute plane | `oci://registry-1.docker.io/dockerhubaneo/armonik-compute-plane` |
| Ingress | `oci://registry-1.docker.io/dockerhubaneo/armonik-ingress` |
| Dependencies | `oci://registry-1.docker.io/dockerhubaneo/armonik-dependencies` |
| ActiveMQ | `oci://registry-1.docker.io/dockerhubaneo/activemq` |

### From Docker Hub (recommended)

```bash
# Common variables used in every example of this guide
REPO=oci://registry-1.docker.io/dockerhubaneo
VERSION=X.Y.Z   # always pin a released version

# Inspect the default values of a chart
helm show values $REPO/armonik --version $VERSION > armonik-values.yaml
```

### From the git repository

```bash
# Clone the repository, then vendor the chart dependencies
git clone https://github.com/aneoconsulting/ArmoniK.Infra.git
cd ArmoniK.Infra
./charts/update-charts.sh
```

For installing from a packaged archive instead of a live registry - air-gapped clusters, or any offline/reproducible install - see [`airgap.md`](airgap.md).

---

## 3. Deploy ArmoniK

### Quick start: two ways to deploy

- **Two-step (recommended)**: install the operators once per cluster, then one or more ArmoniK releases that consume them. Makes upgrades and uninstalls simpler; see [Two-step, in detail](#two-step-in-detail) below.
- **All-in-one**: the umbrella installs its own operators too, in the same release. The fastest way to try ArmoniK, with a few additional steps required for uninstalling (see [Check and uninstall](#check-and-uninstall) below).


### Two-step, in detail

Install the operators **once per cluster**, then one or more ArmoniK releases that **consume** them.



#### Step 1 — Operators

```bash
# Install cluster-wide operators once (KEDA, cert-manager, ESO, Percona, Prometheus)
helm install armonik-operators $REPO/armonik-operators --version $VERSION \
  -n operators --create-namespace
```

#### Step 2 — ArmoniK, consuming the operators

`deploy`, `available` and `namespace` are documented in [`armonik-common/values.yaml`](armonik-common/values.yaml).

`values-layered.yaml`:

```yaml
# Operators come from the "armonik-operators" release: do not install them here
global:
  armonik:
    operators:
      externalSecrets:
        deploy: false
        available: true      # CRDs exist -> render ExternalSecret/SecretStore
        namespace: operators
      keda:
        deploy: false
        available: true      # render ScaledObjects
        namespace: operators
      certManager:
        deploy: false
        available: true      # render Certificates/Issuers
        namespace: operators
      mongodbOperator:
        deploy: false
        available: true
        namespace: operators
      prometheusOperator:
        deploy: false
        available: true
        namespace: operators # required: the Prometheus URL is derived from it
```

```bash
# Install ArmoniK without its own operators
helm install armonik $REPO/armonik --version $VERSION \
  -n armonik --create-namespace \
  -f values-layered.yaml
```

#### Uninstall (reverse order)

```bash
# 1. Application first: operators are external here, so a plain uninstall is enough
helm uninstall armonik -n armonik
# 2. Operators last: their CRDs are cluster-scoped
helm uninstall armonik-operators -n operators
```

### All-in-one, in detail

One release, operators included:

```bash
# All-in-one, from Docker Hub
helm install armonik $REPO/armonik --version $VERSION \
  -n armonik --create-namespace

# All-in-one, from a local checkout
helm install armonik ./charts/armonik -n armonik --create-namespace
```

This is the same procedure the release's own `NOTES.txt` prints for this mode (see [Check and uninstall](#check-and-uninstall) below).

### Check and uninstall

The release `NOTES.txt` reports the status of each operator:

```text
Operators:
  - keda: external (already present in the cluster)
  - certManager: external (already present in the cluster)
```

It also prints the exact uninstall procedure for **your** configuration, and `helm get notes <release> -n <namespace>` re-prints it later if needed. All-in-one installs (operators bundled in the same release) get a `kubectl delete` step that must run *before* `helm uninstall`, since those custom resources are Helm hooks that `helm uninstall` does not remove on its own. Layered installs (operators pre-deployed, see above) just get a plain `helm uninstall`. Full procedure and recovery from a stuck uninstall: [`uninstall.md`](uninstall.md).

---

Every example below uses `$REPO/<chart> --version $VERSION`; replace it with `./charts/<chart>` to use a local checkout.

## 4. Modularity: enable / disable

Every component is driven by a boolean.

### Example 1 — Disable dependencies

```yaml
# Keep MongoDB and Redis, drop observability and ActiveMQ
dependencies:
  activemq:
    enabled: false
  rabbitmq:
    enabled: true        # switch queue backend to RabbitMQ
  grafana:
    enabled: false
  fluent-bit:
    enabled: false
  seq:
    enabled: false
```

### Example 2 — Bring your own MongoDB

```yaml
# Use an external MongoDB instead of the in-cluster Percona one
dependencies:
  mongodb:
    enabled: false
  mongodb-exporter:
    enabled: false

# Then pass the connection via conf.core.env / conf.core.envFromSecret
conf:
  core:
    env:
      Components__TableStorage: ArmoniK.Adapters.MongoDB.TableStorage
      MongoDB__Host: mongodb.example.com
      MongoDB__Port: "27017"
      MongoDB__Tls: "true"
      MongoDB__DatabaseName: armonik
      MongoDB__AuthSource: admin
    envFromSecret:
      MongoDB__User:
        secret: my-external-mongodb-creds
        field: username
      MongoDB__Password:
        secret: my-external-mongodb-creds
        field: password
```

### Example 3 — No ingress

```yaml
# No nginx / admin GUI: the control plane is reachable in-cluster only
ingress:
  enabled: false
```

### Example 4 — Remove a default partition

Partitions accumulate across values files; remove one with `null`, in a values file:

```yaml
# Remove the htcmock demo partition shipped in the default values
compute-plane:
  partitions:
    htcmock: null
```

or on the command line:

```bash
helm upgrade armonik $REPO/armonik --version $VERSION -n armonik \
  --reuse-values --set compute-plane.partitions.htcmock=null
```

### Example 5 — Customize without forking the chart

| Need | Mechanism |
| --- | --- |
| Append to a list (env, volumes, sidecar) | `extraEnv`, `extraVolumes`, `extraContainers`, … |
| Override a scalar or a map | `containerPatch`, `podSpecPatch` |
| Anything else | `helm --post-renderer` |

```yaml
# Add a sidecar and override the grace period on every partition
compute-plane:
  partitionCommon:
    extraContainers:
      - name: debug
        image: busybox:1.37.0
        command: ["sh", "-c", "sleep infinity"]
    podSpecPatch:
      terminationGracePeriodSeconds: 120   # scalar: the patch wins
```

---

## 5. Compute planes as independent releases

Each team or application can own **its own release of partitions**, installed, upgraded and removed without touching anything else. The link to the base release is `conf.source` (name of the umbrella release that owns the configuration Secrets).

```mermaid
flowchart LR
    B[armonik base<br/>compute-plane off] --> S[(conf Secrets)]
    S --> P1[release team-a<br/>partitions a1, a2]
    S --> P2[release team-b<br/>partition gpu]
```

### Step 1 — Base release

```bash
# Control plane + storage + conf, no workers
helm install armonik $REPO/armonik --version $VERSION -n armonik \
  -f values-layered.yaml \
  --set compute-plane.enabled=false
```

### Step 2 — One release per group of partitions

`team-a.yaml`:

```yaml
# compute-plane.enabled=false in Step 1 means no ServiceAccount either, so create one here
serviceAccount:
  create: true

# One Deployment (+ one KEDA ScaledObject) per partition
partitions:
  team-a-cpu:
    worker:
      image:
        repository: my-registry/my-team-a-worker   # full path, no separate "name" field
        tag: "1.4.0"
    hpa:
      maxReplicaCount: 50     # per-partition autoscaling bound
  team-a-light:
    worker:
      image:
        repository: my-registry/my-team-a-worker
        tag: "1.4.0"
```

```bash
# Same namespace as the base release so the conf Secrets are reachable
helm install team-a $REPO/armonik-compute-plane --version $VERSION -n armonik \
  --set conf.source=armonik \
  -f team-a.yaml
```

### Step 3 — operations

```bash
# Upgrade team-a's worker only: the base release and team-b are untouched
helm upgrade team-a $REPO/armonik-compute-plane --version $VERSION -n armonik \
  --reuse-values --set partitions.team-a-cpu.worker.image.tag=1.5.0

# Remove team-a entirely
helm uninstall team-a -n armonik
```

### Values shared by all partitions of a release

```yaml
# partitionCommon is merged under every partition; per-partition values win
partitionCommon:
  nodeSelector:
    workload: armonik
  worker:
    resources:
      limits:
        cpu: "2000m"
        memory: "4Gi"
partitions:
  gpu:
    nodeSelector:
      workload: gpu          # overrides partitionCommon for this partition
    worker:
      image:
        repository: my-registry/my-gpu-worker
```

### Rules

| Rule | Why |
| --- | --- |
| Same namespace as the base release | The conf Secrets live there |
| `conf.source=<base release>` | Points to the right Secrets |
| Same `conf.mountPath` if changed in the base | Mount path of the configuration |
| No KEDA → `global.armonik.operators.keda.available=false` | Partitions deploy without autoscaling |
| NetworkPolicy in another namespace | Add `networkPolicy.extraEgressRules` (see [`network-policies.md`](network-policies.md)) |

The same pattern applies to the control plane:

```bash
# Standalone control plane pointing at the base release's conf Secrets
helm install my-cp $REPO/armonik-control-plane --version $VERSION -n armonik \
  --set conf.source=armonik
```

**Leave `control-plane.enabled: true` on the base release.** `my-cp` is a second, independent
control plane, reachable only by clients that call it directly - the base's ingress keeps using
its own. Setting the base's `control-plane.enabled=false` does not redirect the ingress to `my-cp`;
it only breaks the base's control-plane URL. 
To route the ingress to `my-cp` instead, set `ingress.control_plane_url` to `my-cp`'s Service URL.

---

## 6. TLS: enable, disable, custom issuer

TLS is **disabled by default**, except MongoDB (`tls.mode: preferTLS`). All four - ingress, Redis, ActiveMQ, MongoDB - can get their certificates from cert-manager.

### Which issuer is used? (priority order)

```mermaid
flowchart TD
    A{existingIssuer<br/>set?} -->|yes| E[Existing issuer]
    A -->|no| B{local provider<br/>set?}
    B -->|yes| L[Component's own local Issuer]
    B -->|no| C{global issuer<br/>enabled?}
    C -->|yes| G[Shared issuer]
    C -->|no| S[Local selfSigned Issuer]
```

The choice is made per component, so modes can be mixed within one release.

### Example 1 — Enable TLS on the ingress (zero config)

```yaml
# Self-signed certificate generated by cert-manager for nginx
ingress:
  tls:
    enabled: true
    certManager:
      extraDnsNames:
        - armonik.example.com   # hostname clients use from outside the cluster
```

### Example 2 — Add mTLS

```yaml
# Clients must present a cert signed by this CA; nginx forwards it to the control plane, which
# names the caller cn:<common name> with a role:<unit> per organizational unit (method Xfcc)
ingress:
  tls:
    enabled: true
  mtls:
    enabled: true
    certificationAuthority:
      existingSecret: client-ca   # or pem: | ... ; empty = issued by cert-manager
control-plane:
  authorization:
    authentication: Xfcc
    configRevision: 1             # increase it with every change of the grants
    grants:
      platform:
        principal: role:platform-team   # certificates issued with OU=platform-team
        permissionSet: cluster-admin
```

Without `control-plane.authorization.authentication`, the control plane allows every request: the
certificate only gates the connection. Browsers can authenticate on the web port with SSO instead
(method `Proxy`), see [sso.md](sso.md).

A Core released before the grants authorization reads the certificate CN and fingerprint instead,
with users, roles and certificates declared in `control-plane.rbac`. Select that model with
`global.armonik.coreAuthorization: legacy`, together with such a Core version, which no Core version
number reveals at render time:

```yaml
global:
  armonik:
    coreAuthorization: legacy
    versions:
      core: 0.41.4                # a Core before the grants authorization
ingress:
  tls:
    enabled: true
  mtls:
    enabled: true
    certificationAuthority:
      existingSecret: client-ca
    trustedCommonNames: []        # legacy only: CNs of proxies forwarding another client's CN
control-plane:
  rbac:
    authentication:
      required: true
    authorization:
      required: true
    users:
      alice: [Submitter]          # built-in role, umbrella default rbac.createBuiltInRoles
    userCertificates:
      alice:
        commonName: alice.armonik.local
        fingerprint: <SHA-1 fingerprint of the certificate, as nginx's $ssl_client_fingerprint>
```

Each model refuses the values of the other, which its Core would silently ignore. nginx writes only
the headers of the selected model and clears those of the other, so a Core of the other model
deployed by mistake finds no identity; with grants and a method selected, the control plane also
gets `Authenticator__RequireAuthentication=true`, so an older Core refuses every caller instead of
allowing every request. A Core with the grants authorization refuses to start on legacy values
requiring authentication.

### Example 3 — Disable TLS

```yaml
# Plain HTTP/gRPC (default) - development only
ingress:
  tls:
    enabled: false
  mtls:
    enabled: false
```

### Example 4 — Use an existing (custom) issuer

```yaml
# Point the ingress at an Issuer/ClusterIssuer already present in the cluster
ingress:
  tls:
    enabled: true
    certManager:
      existingIssuer:
        enabled: true
        kind: ClusterIssuer
        name: my-company-ca
        group: cert-manager.io
```

Nothing is created: if the issuer does not exist, the `Certificate` stays `READY: False` with no error.

### Example 5 — One shared issuer for the whole release

```yaml
# One shared Issuer, created by this release, used by every TLS consumer
global:
  armonik:
    certManager:
      issuer:
        enabled: true
certManagerIssuer:
  create: true
  provider: ca            # selfSigned | ca | vault | acme | venafi | googleCas
  ca:
    secretName: my-ca-key-pair

ingress:
  tls:
    enabled: true         # no provider set -> uses the shared issuer
dependencies:
  redis:
    tls:
      enabled: true
      existingSecret: redis-tls
      certManager:
        enabled: true     # no provider set -> uses the shared issuer
```

### Pitfalls

- **MongoDB rejects `selfSigned`**: replica set members must share a CA. Use `ca`, `vault`, `acme`, `venafi` or `googleCas`.
- **Google CAS**: set `global.armonik.operators.googleCasIssuer.deploy=true` and extend cert-manager's `approveSignerNames` (the list replaces the default one).
- To keep a local `selfSigned` issuer while the global issuer is enabled, write `provider: selfSigned` explicitly.

Full details: [`cert-manager-issuer.md`](cert-manager-issuer.md).

---

## 7. Cheat sheet

| I want to… | Values / command |
| --- | --- |
| Show a chart's values | `helm show values $REPO/<chart> --version $VERSION` |
| Mirror images to a private registry | `global.imageRegistry=my-registry.example.com/mirror` |
| Install the operators once | `helm install armonik-operators $REPO/armonik-operators --version $VERSION -n operators` |
| Consume external operators | `global.armonik.operators.<op>.deploy=false` + `namespace=operators` |
| Disable a component | `<component>.enabled=false` (e.g. `ingress.enabled=false`) |
| Disable a dependency | `dependencies.<name>.enabled=false` |
| Release without workers | `compute-plane.enabled=false` |
| Add partitions separately | `helm install <rel> $REPO/armonik-compute-plane --version $VERSION --set conf.source=armonik` |
| Remove a partition | `--set compute-plane.partitions.<name>=null` |
| Uninstall | check the release's `NOTES.txt` (`helm get notes <release> -n <namespace>`), or [`uninstall.md`](uninstall.md) |

## See also

- [`cert-manager-issuer.md`](cert-manager-issuer.md) — issuer resolution and providers in depth
- [`uninstall.md`](uninstall.md) — teardown procedure per deployment mode
- [`network-policies.md`](network-policies.md) — NetworkPolicy for standalone releases
- [`sso.md`](sso.md) - OIDC single sign-on on the web port (oauth2-proxy)
- [`airgap.md`](airgap.md) — packaging and offline installation
