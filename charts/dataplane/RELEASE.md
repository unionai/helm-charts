# dataplane — Release Notes

## 2026.12.7

`version` moves `2026.12.6` → `2026.12.7` and `appVersion` moves `2026.12.5` →
`2026.12.6`, picking up the new images. Released together with the `controlplane`
chart 2026.12.6, whose images it matches. No template or values changes.

### Image lookups keep working after the first Google token expires ([cloud#21791](https://github.com/unionai/cloud/pull/21791))

Affects data planes that read Google Artifact Registry with federated credentials
(workload identity federation), typically clusters running outside Google Cloud.
Image lookups worked until the first Google access token expired, usually after
about an hour, then failed with `context canceled` until the pod restarted. The data
plane now refreshes the token for as long as the pod runs. No configuration change
is needed.

### GPUs tab: driver, CUDA and share data without GPU Feature Discovery ([cloud#21287](https://github.com/unionai/cloud/pull/21287))

For a GPU node without GPU Feature Discovery labels, the operator proxy reads the
driver and CUDA versions from the DCGM exporter, and the number of GPU shares from
GKE labels, the Karpenter GPU count or the exporter. Utilization now comes from
`DCGM_FI_PROF_GR_ENGINE_ACTIVE` when the exporter collects it, so the values shown
can differ from earlier releases. The exporter stays off by default.

## 2026.12.6

`version` moves `2026.12.5` → `2026.12.6` and `appVersion` moves `2026.12.4` →
`2026.12.5`, picking up the new images. Released together with the `controlplane`
chart 2026.12.5, whose images it matches.

### Workload identity covers multi-pod plugins ([cloud#21580](https://github.com/unionai/cloud/pull/21580))

Applies only where `workloadIdentity.enabled` is `true` (off by default) and the
control plane verifies the cluster's tokens. Ray, Dask, PyTorch, MPI, TensorFlow,
clustered-task and shared-cluster Ray (fastray) pods built by flyte-sdk 2.15.0 or
later now authenticate with their projected service-account token alone and no longer
get `EAGER_API_KEY`. Spark pods do the same when the SparkApplication CRD takes pod
templates (spark-operator 2.x); otherwise they keep the key.

**Action required if you set `leaseworker.config.workloadIdentity.plugins` or
`multiPodPlugins`.** `plugins` is now a map instead of a list: `plugins.singlePod`
(was `plugins`), `plugins.multiPod` (was `multiPodPlugins`) and the new
`plugins.excluded`, which keeps the named plugins on the key. The chart sets none of
these, so default installs need no change.

## 2026.12.5

`version` moves `2026.12.4` → `2026.12.5`. `appVersion` stays `2026.12.4`, so the
images do not change. Chart-only release of the dataplane chart. The other charts
stay at `2026.12.4`.

### DCGM exporter: driver and CUDA version labels, GKE settings ([#732](https://github.com/unionai/helm-charts/pull/732))

- `dcgm-exporter.customMetrics` adds `DCGM_FI_DRIVER_VERSION` and
  `DCGM_FI_CUDA_DRIVER_VERSION` as labels. Every series from the exporter now
  carries the node's driver version and the highest CUDA version that driver
  supports. The operator proxy reads them for a GPU node that has no GPU
  Feature Discovery labels.
- The `gpu-metrics` scrape job keeps every field that the run Metrics tab reads,
  and `dcgm-exporter.customMetrics` turns on `DCGM_FI_DEV_POWER_VIOLATION`,
  `DCGM_FI_DEV_THERMAL_VIOLATION` and `DCGM_FI_DEV_ECC_DBE_VOL_TOTAL`. The Clocks,
  Throttling, Memory Errors and PCIe Throughput charts now have data, and so does
  the memory temperature line. Prometheus stores 11 more series for each GPU. If
  you override `customMetrics`, add the three counters to your list.
- `dcgm-exporter.priorityClassQuota.create` (default true) and `.pods` control the
  ResourceQuota `union-dcgm-exporter-critical`. Set `create: false` if the
  namespace already has such a quota or the deployer cannot create ResourceQuotas.
- The exporter pods get the annotation `union.ai/custom-metrics-revision`.
  The exporter reads its counters only at start, so the chart increases this
  value with each counters change, and an upgrade restarts the pods.
- `values.gcp.yaml` adds the settings the exporter needs on GKE: GPU node
  affinity, the `nvidia.com/gpu` toleration, the driver mount from
  `/home/kubernetes/bin/nvidia`, `DCGM_EXPORTER_KUBERNETES_GPU_ID_TYPE=device-name`
  and `securityContext.privileged`. The exporter stays off by default.
- With `dcgm-exporter.enabled`, the chart adds the ResourceQuota
  `union-dcgm-exporter-critical`, scoped to the exporter's priority class
  (`system-node-critical` by default). GKE rejects pods at a
  `system-*-critical` class outside `kube-system` without one. Elsewhere the
  quota never binds.
- `values.schema.json` declares `dcgm-exporter.securityContext.privileged`.

### Proxy node and pod reads for the GPUs tab ([#733](https://github.com/unionai/helm-charts/pull/733))

- An upgrade gives the proxy `list` and `watch` on nodes across the cluster, and with
  `singleNamespace` also on pods, in the ClusterRole `<namespace>-proxy-cluster-read`,
  for the console's GPUs tab. The grant is on by default (`proxy.gpuNodes.enabled:
  true`), also when the GPU fault watcher and quarantine are off, and when the key is
  missing after `helm upgrade --reuse-values`.
- What the proxy's account gains: with `commonServiceAccount.enabled: false`,
  `proxy-system` gains nodes, and with `singleNamespace` also pods. The shared
  `union-system` account gains nodes when the operator has no node read of its own:
  `config.operator.clusterHealth.nodeCapacity.enabled` is off, and either
  `disableClusterPermissions` is true or the billing model is `None` with
  `collectUsages` and serverless usage collection off. It gains pods in all namespaces
  with `singleNamespace` and `apps.enabled: false`, unless `nodeCapacity.enabled` and
  `clusterWidePods` are both true. A read that `union-system` gains reaches every
  workload on it, Fluent Bit included. Otherwise the shared account gains nothing, since
  other roles already grant these reads. The README section "RBAC" has the table.
- To leave it out, set `proxy.gpuNodes.enabled: false`. The GPUs tab then has no node
  data unless the proxy's account has these reads from another role.

### Union node agent (opt-in) ([#733](https://github.com/unionai/helm-charts/pull/733))

- `unionNodeAgent.enabled: true` deploys `union-node-agent`, one DaemonSet that runs
  `nodeagent run` from the union operator image (2026.10.0 or later). It runs the
  components turned on under `unionNodeAgent.components`: `readiness` (in place of
  the `union-nodeobserver` DaemonSet, settings from `nodeobserver.config`), `broker`
  (in place of the `union-uvol-broker` DaemonSet, settings from `uvolMountBroker`) and
  `gpuFaultWatcher` (union 2026.11.3 or later). Each is off by default, and the
  standalone DaemonSets do not change.
- The render fails when a component and its standalone DaemonSet are both on. Move
  the broker in two upgrades: first turn `uvolMountBroker.enabled` off and wait until
  no `union-uvol-broker` pod is left, then turn the broker component on (README,
  "Union node agent"). Drain the task pods that use Volumes first.
- The pod gets only the host access and grants of the components that are on. With
  the broker and the watcher together, the watcher reads the kubelet pod-resources
  socket through the broker's Bidirectional kubelet mount and gets no mount of its
  own. The render fails if any mount of the agent is at or below a Bidirectional
  mount, since such a mount propagates back to the host and stacks on every container
  start.
- With the watcher, the readiness probe reads the watcher's `/readyz`, so a watcher
  whose pod informer never syncs keeps the pod not ready, also next to the broker.
- On Kubernetes 1.30 and later, admission policies hold the writes of readiness and
  the watcher to their own node: node and node status updates by name and UID, and
  events by node name (`unionNodeAgent.restrictNodeWrites`, default true). On a
  cluster whose service account tokens name no node (ServiceAccountTokenPodNodeInfo
  off), set it false, or new nodes keep their startup taint.
- The upgrade that turns readiness or the watcher on and creates the policies leaves
  the agent's node writes unchecked for a few seconds. To avoid this, first upgrade
  with `unionNodeAgent.preinstallAdmissionPolicies: true` (default false) and the
  agent off, then turn the agent on. The installer then needs get, create, patch and
  delete on validatingadmissionpolicies and validatingadmissionpolicybindings, as it
  already does with the agent on. See "Installing the admission policies before the
  agent" in the README.
- Outside `singleNamespace`, readiness without the watcher records its node events
  through the Role `<namespace>-node-agent-node-events` in `default`, not a
  cluster-wide grant. With `singleNamespace` it has no event grant in `default`, and
  the event is only logged.

### GPU fault detection and quarantine (opt-in) ([#733](https://github.com/unionai/helm-charts/pull/733))

All of these are off by default. See "GPU fault handling" in the chart README.

- `unionNodeAgent.components.gpuFaultWatcher.enabled: true` (with
  `unionNodeAgent.enabled: true`) runs the GPU fault watcher in the Union node agent.
  With the watcher alone, the agent runs only on NVIDIA GPU nodes. It reads Xid and
  SXid faults from the kernel log, sets the `GPUXidCritical` condition of the node and
  records warning events on the pods that use the faulting GPU. On Kubernetes 1.30 and later, admission policies hold its
  writes to its own node (`unionNodeAgent.restrictNodeWrites`, default true).
- `config.gpuQuarantine.enabled: true` turns on the quarantine controller in the
  operator. After a critical fault it taints and cordons the node until the
  `union.ai/gpu-quarantine-release` annotation releases it. `dryRun` is true by
  default, also when it is missing after `helm upgrade --reuse-values`, so the
  controller only reports. Quarantine needs `singleNamespace: false`,
  `commonServiceAccount.enabled: false`, an operator service account that no other
  chart workload uses, and operator 2026.12.3 or later. Its events on nodes are
  granted by the Role `<namespace>-operator-node-events` in `default`. Before you turn quarantine
  off, release the quarantined nodes (README, "Turning quarantine off").
- With `monitoring.serviceMonitors.enabled`, the PodMonitor `union-gpufaultwatcher`
  scrapes each agent pod. The embedded Prometheus gets a `union-gpufaultwatcher` job
  and keeps the kube-state-metrics series the alerts read. Its ConfigMap template adds
  these to `prometheus.extraScrapeConfigs`, so `helm upgrade --reuse-values` keeps
  them. With `monitoring.alerting.enabled`, four alerts are added: a recent critical
  fault, a fault unresolved for 1h, a node held in quarantine for 1h and a node without
  a ready agent pod for 30m. The last one alerts once per node for most causes, so an
  agent outage on the whole fleet gives one alert per node. With
  `monitoring.dashboards.enabled`, a GPU faults dashboard is added.
- Turn on the watcher and quarantine in one release per cluster only, in the same
  release (README, "GPU fault handling").

### GPU fault watcher with singleNamespace ([#733](https://github.com/unionai/helm-charts/pull/733))

- The watcher renders with `singleNamespace` (the default). In that mode the agent
  gets `get` on nodes and `list` and `watch` on pods (ClusterRole
  `<namespace>-node-agent-cluster-read`), `patch` on `nodes/status`
  (`<namespace>-node-agent-cluster-write`), and events in the release namespace
  only. The single-namespace RBAC allowlist names these grants.
- With `singleNamespace`, the watcher records no events on nodes. It gets no grant in
  `default`, where node events go, and the own-node events admission policy refuses
  events about a node. The DaemonSet sets `GPU_FAULT_WATCHER_NODE_EVENTS=false`, so a
  Union release with unionai/cloud#21288 logs a fault that no pod held in place of a
  node event. An older image ignores the variable: the API server refuses each node
  event, the watcher logs the refusal, and `union_gpufaultwatcher_events_dropped_total`
  goes up. A critical fault still sets `GPUXidCritical`.
- With `singleNamespace`, the render fails with `unionNodeAgent.restrictNodeWrites:
  false` and on a cluster that does not serve ValidatingAdmissionPolicy, because the
  own-node admission policies hold the node status and event writes to the node of the
  watcher.
- GPU quarantine (`config.gpuQuarantine.enabled`) still fails to render with
  `singleNamespace`. With `singleNamespace: false`, the watcher keeps its one
  ClusterRole and nothing changes.

## 2026.12.4

`version` and `appVersion` move `2026.12.3` → `2026.12.4`, picking up the new
images. Lockstep release with the `controlplane` chart.

### Keep a cluster's apps off the tunnel ([#736](https://github.com/unionai/helm-charts/pull/736))

New value `tunnelService.apps.enable` (default `true`). With `false`, the control
plane publishes no apps hostname for this cluster through the tunnel, neither
`*.apps.<tenant>` nor `*.apps.<cluster>.dp.<tenant>`, so apps are reachable only
through a load balancer you expose yourself, for example an internal one on a
private network. The control plane must include
[cloud#21321](https://github.com/unionai/cloud/pull/21321) (`controlplane` chart
`2026.12.4` or later); an older one ignores the setting and keeps publishing the
apps hostnames.

The operator config key `tunnel.enableDirectToAppIngress` is renamed
`tunnel.enableGlobalAppIngress`, and `tunnel.enableAppIngress` is added. Operator
images before `2026.12.4` refuse to start with the new keys, so do not run this chart
with an older `image.union.tag`.

### LLM serving metrics ([#722](https://github.com/unionai/helm-charts/pull/722))

The dataplane Prometheus gets an `app-llm-metrics` scrape job, and the zero-trust
dataproxy (`dataproxy.taskMetrics`) gets the TTFT, TPOT and generation-tokens/s query
templates, so the LLM serving charts on vLLM/SGLang app pages show data. The job only
scrapes pods the operator annotates `union.ai/llm-metrics: "true"`, so it does nothing
on clusters without vLLM/SGLang apps.

### Virtual-hosted requests for S3-compatible stores ([#731](https://github.com/unionai/helm-charts/pull/731))

`storage.s3ForcePathStyle` now takes effect for the `compat` and `oci` providers.
Before, no template read it, so every Go service sent path-style requests
whenever `storage.endpoint` was set. With `storage.s3ForcePathStyle: false`, the
stow config carries `disable_force_path_style: "true"`, and task pods and the
inline leaseworker get `FLYTE_AWS_S3_ADDRESSING_STYLE=virtual`. This is for
stores that refuse path-style requests, such as CoreWeave AI Object Storage. The
default stays `true`, so existing installs render the same.

Notable image changes (unionai/cloud `release/2026.12.3..release/2026.12.4`, `abbf984592`):

- **GPUs:** the operator reports physical GPU capacity per model and GPU-equivalent usage for MIG and shared GPUs ([cloud#18930](https://github.com/unionai/cloud/pull/18930)). Reusable workers (fasttask) retire a worker whose GPU reported a critical Xid instead of retrying actions on it ([cloud#20474](https://github.com/unionai/cloud/pull/20474)), and their actions show on the GPUs tab ([cloud#20680](https://github.com/unionai/cloud/pull/20680)).
- **Service accounts:** the leaseworker keeps a service account set explicitly on a task instead of replacing it with the run's ([cloud#21591](https://github.com/unionai/cloud/pull/21591)).
- **Scheduling, identity, dataproxy:** see the `controlplane` notes.

## 2026.12.3

`version` and `appVersion` move `2026.12.2` → `2026.12.3`, picking up the new
images. Lockstep release with the `controlplane` chart. No dataplane template or
default changes.

Notable image changes (unionai/cloud `release/2026.12.2..release/2026.12.3`, `b3f8d11f23`):

- **GPU history:** the operator proxy labels GPU workload history with its org and hides entries that have none ([cloud#20910](https://github.com/unionai/cloud/pull/20910)).
- **GPU quarantine:** the operator image carries a controller that taints and cordons a GPU node after a critical Xid ([cloud#18752](https://github.com/unionai/cloud/pull/18752)). This chart has no setting for it, so it stays off.
- **Flyte, scheduling, secrets:** see the `controlplane` notes.

## 2026.12.2

`version` and `appVersion` move `2026.12.1` → `2026.12.2`; lockstep release with
the `controlplane` chart.

### Node bootstrap on containerd 2.x nodes ([cloud#20783](https://github.com/unionai/cloud/pull/20783))

With `nodeBootstrap.enabled`, the installer now writes the containerd 2.x
settings on every node whose containerd is 2.x. Before, it chose the layout from
the `version` line of the node's main containerd config. On a node that runs
containerd 2.x with a config that still says `version = 2` (seen on AKS with
Ubuntu 24.04), containerd ignored the Nydus settings and every Nydus image
failed to pull. The installer also checks what containerd resolved, and fails
the bootstrap when the snapshotter is not Nydus. Nodes that are already
bootstrapped do not change until they are replaced or rebooted.

### Chart: inline leaseworker ([#712](https://github.com/unionai/helm-charts/pull/712))

The chart now runs the `inline-leaseworker` Deployment beside the leaseworker
(`inlineLeaseworker.enabled`, on by default). It runs orchestrator tasks
(`flyte.orchestrator.task`), which have no pod; without it those tasks waited in
the queue. It reuses the leaseworker's control plane connection, service
account, priority class and scheduling, and reads object storage settings from
`storage`. It is not rendered with
`config.union.connection.insecureSkipVerify`.

**Upgrade impact:** every dataplane with the leaseworker enabled gains one pod
that requests 500m CPU and 1Gi of memory.

### Chart: image lookup with basic auth ([#696](https://github.com/unionai/helm-charts/pull/696))

With `imageBuilder.authenticationType: basic`, the operator proxy's image
lookup now gets its credentials from `imageBuilder.basicAuth` (`username`,
`passwordSecretName`, `passwordPlainText`). Before, nothing passed them on and
the proxy failed to start with `basicAuth.username is required`. An explicit
`config.proxy.imageBuilderConfig.basicAuth` still wins. In Depot mode the
lookup now gets the Depot defaults (`x-token`, `DEPOT_TOKEN`).

### Support agent session limit ([cloud#20874](https://github.com/unionai/cloud/pull/20874))

The support agent's limit of forwarded connections is now a setting,
`operator.support.maxSessions`, and its default moves from 256 to 2048.

### Startup taint on worker nodes from the webhook (`nodeStartupTaints`)

Off by default. With `nodeBootstrap.enabled`, a worker node must not take a pod
before the Nydus snapshotter runs on it. On EKS and GKE the node pool carries
the startup taint (`nodeBootstrap.startupTaintKey`) and node bootstrap removes
it. AKS refuses to let anything remove a taint set on a node pool, so there the
webhook adds the taint as the node registers:

```yaml
config:
  core:
    webhook:
      nodeStartupTaints:
        enabled: true
```

This one switch turns on the mutator and registers its path in the
MutatingWebhookConfiguration, for nodes labelled `flyte.org/node-role: worker`
only (`flytepropellerwebhook.webhook.webhooks.nodeStartupTaints`). It fails the
render without `nodeBootstrap.enabled` and a `startupTaintKey`, because nothing
else removes the taint. Like the other webhooks here it fails closed: while the
webhook is down, a new worker node cannot register. So the webhook needs a pool
other than the worker pool that it can always schedule on. Without one, once
the worker nodes are gone no new worker node can register.

With `flytepropellerwebhook.managedConfig: false`:

- With `singleNamespace: false` the webhook registers its own
  MutatingWebhookConfiguration, named `union-pod-webhook`. After you switch
  such an install to `managedConfig: true`, delete `union-pod-webhook`. The
  chart does not delete it, and a stale node rule in it can stop worker nodes
  from registering. Delete it only after this switch: an install that stays on
  `managedConfig: false` still uses it.
- In single-namespace mode (the default) nothing registers the node rule.
  Register it yourself.

### Workload identity (opt-in): task pods without EAGER_API_KEY

`workloadIdentity.enabled: true` lets task and app pods authenticate to the
control plane with their own projected service-account token in place of the
long-lived EAGER_API_KEY: a task pod acts as its run's creator, held to the
run's project and domain, and an app's pod as the app. Off by default; nothing
renders differently while it is off.

With it on:

- the operator publishes the cluster's service-account issuer and its public
  keys on every status report. It reads them from the API server's OIDC
  discovery, which every service account may read by default. With apps
  enabled it also gets read-only access to ReplicaSets and Deployments, to tell
  an app's pods by their Knative controller chain, and the apps controller's
  `workloadIdentity` is turned on with the same token path (set its `enabled:
  false` to keep apps on the key; a different `tokenMountPath` fails the
  render);
- the leaseworker tells each covered task pod which attempt it runs, and
  reports the UID of the pod it created on its lease heartbeats. Settings under
  `leaseworker.config.workloadIdentity` (plugins, reusable environments) are
  kept; the chart sets only `enabled` and the token file;
- the `task-template` PodTemplate gives task pods a projected service-account
  token (audience `union-control-plane`) at `workloadIdentity.tokenMountPath`;
- the chart creates the `union-workload-identity` ConfigMap; the operator may
  update it and the leaseworker read it (that object only). The operator
  records there whether the control plane verifies this cluster's pods' own
  tokens. Until it says so, task and app pods keep EAGER_API_KEY; the answer
  decides how new pods are built, and pods already running keep theirs.

Covered pods: single-pod tasks, reusable environment workers and apps whose
task or app was serialized by flyte-sdk 2.15.0 or later. Ray, Spark and Dask
pods use their token but keep EAGER_API_KEY as a fallback, as do older SDKs.

**Turn on the control plane side first** (the cluster service's
`workloadIdentity.enabled` and the edge's `workloadTokenVerifyURL`). A task pod
told to authenticate as itself stops using EAGER_API_KEY, so its control-plane
calls fail if the control plane does not accept them yet (the control plane's
handshake keeps pods on the key until it does). Needs Union images with workload
identity (unionai/cloud#19529) and tasks built with flyte-sdk 2.15.0 or later;
pods of older SDKs keep EAGER_API_KEY.

## 2026.12.1

`version` and `appVersion` move `2026.12.0` → `2026.12.1`; lockstep release with
the `controlplane` chart. No dataplane template changes.

### Cluster resource sync removes dropped template fields ([cloud#20760](https://github.com/unionai/cloud/pull/20760))

With `clusterresourcesync.enabled`, cluster resource sync now removes fields dropped
from templates after it records its first baseline. Fields removed before that
baseline still require manual cleanup. Resources whose snapshots exceed the
annotation budget keep syncing without automatic field-removal tracking; fields
removed during that gap also require manual cleanup. Concurrent syncs are now
serialized, and the template checksum cache is safe for concurrent use
([unionai/flyte#1055](https://github.com/unionai/flyte/pull/1055),
[#1059](https://github.com/unionai/flyte/pull/1059),
[#1060](https://github.com/unionai/flyte/pull/1060)).

### Operator proxy shares its object stores ([cloud#20742](https://github.com/unionai/cloud/pull/20742))

`union-operator-proxy` creates one set of object stores shared by its gRPC and
Connect handlers instead of one set per handler, and no longer leaks a goroutine
for each proxied request.

### Envoy 1.39.6 ([cloud#20769](https://github.com/unionai/cloud/pull/20769))

Union's Envoy image moves from Envoy 1.38.9 to 1.39.6.

The v2 executor also shares one Kubernetes event watcher across plugin managers
and fixes two data races ([flyteorg/flyte#8502](https://github.com/flyteorg/flyte/pull/8502),
[#8472](https://github.com/flyteorg/flyte/pull/8472),
[#8492](https://github.com/flyteorg/flyte/pull/8492)). The `controlplane` notes list
the other image changes.

## 2026.12.0

`version` and `appVersion` move `2026.11.15` → `2026.12.0`; lockstep release with
the `controlplane` chart. No dataplane template changes.

### Leaseworker omits unconfigured zero-valued resources ([cloud#20750](https://github.com/unionai/cloud/pull/20750))

The leaseworker no longer sends zero-valued resource requests and limits for
dimensions that are not configured. This prevents pods from being evicted for
ephemeral-storage usage against a zero limit; explicitly configured storage
defaults continue to apply. The `controlplane` notes list the other image changes.

## 2026.11.15

`version` and `appVersion` move `2026.11.14` → `2026.11.15`; lockstep release with
the `controlplane` chart. No template changes (task pod security defaults are now
documented, [#697](https://github.com/unionai/helm-charts/pull/697)). The
`controlplane` notes list the image changes.

## 2026.11.14

`version` and `appVersion` move `2026.11.12` → `2026.11.14`; lockstep release with
the `controlplane` chart. No dataplane template changes. The `controlplane` notes
list the image changes.

## 2026.11.12

`version` and `appVersion` move `2026.11.11` → `2026.11.12`; lockstep release with
the `controlplane` chart.

### Chart: executor overlay shims removed ([#700](https://github.com/unionai/helm-charts/pull/700))

The images no longer run the executor, so the chart no longer adjusts overlays that
still set executor keys. **Overlays must drop `config.operator.dependenciesHeartbeat.executor`
and move any `executor.task_logs` to `leaseworker.task_logs`.**

The `controlplane` notes list the image changes.

## 2026.11.11

`version` and `appVersion` move `2026.11.10` → `2026.11.11`; lockstep release with
the `controlplane` chart.

### Chart: proxy configuration types declared ([#693](https://github.com/unionai/helm-charts/pull/693))

The values schema declares the 58 supported `config.proxy.*` fields it was missing,
such as `config.proxy.imageBuilderConfig.orgDepot.enabled` (boolean) and
`namespaceTemplate` and `secret` (strings), so a mistyped value fails schema validation.

Notable data-plane image changes (unionai/cloud `release/2026.11.7..4a17cf980b`,
tagged `release/2026.11.11`):

- **Runs:** see the run-loss fix in the `controlplane` notes ([cloud#20266](https://github.com/unionai/cloud/pull/20266)).
- **leaseworker:** a fasttask worker is recycled after its task is aborted ([cloud#19663](https://github.com/unionai/cloud/pull/19663)).
- **operator:** a KService whose app no longer exists in the control plane is deleted
  ([cloud#20282](https://github.com/unionai/cloud/pull/20282)).
- **node agent:** no nested pod-resources mount under the broker's bidirectional kubelet
  mount ([cloud#20167](https://github.com/unionai/cloud/pull/20167)).
- **Image builder:** each build step's `sh -c` runs unsplit ([cloud#20227](https://github.com/unionai/cloud/pull/20227)).

## 2026.11.10

`version` and `appVersion` move `2026.11.7` → `2026.11.10`; lockstep release with
the `controlplane` chart. 2026.11.8 and 2026.11.9 were not released.

One chart change, below. No dataplane image changes: this release's fixes are in
the control plane.

### Chart: the legacy webhook cleanup Job uses the common service account ([#690](https://github.com/unionai/helm-charts/pull/690))

When `commonServiceAccount.enabled` is true, the `flyte-webhook-cleanup` pre-upgrade
Job now runs as `commonServiceAccount.name` and its RoleBindings target that account.
The hook no longer creates its dedicated `flyte-webhook-cleanup` ServiceAccount in
this mode, so its image can inherit `commonServiceAccount.imagePullSecrets` when no
hook-specific image pull secrets are set. With the common account disabled, the
existing dedicated account and behavior are kept.

## 2026.11.7

`version` and `appVersion` move `2026.11.6` → `2026.11.7`, picking up the new
images. No dataplane template or values changes; lockstep release with the
`controlplane` chart.

Notable image changes (unionai/cloud `release/2026.11.6..14d75bf0f4`, tagged
`release/2026.11.7`):

- **flyte:** the secrets webhook copies the primary task container's
  `securityContext` to the secrets init container ([cloud#20086](https://github.com/unionai/cloud/pull/20086)).
- **dataproxy:** a session route and WebSocket-capable port forward reach servers
  inside session microVMs ([cloud#20059](https://github.com/unionai/cloud/pull/20059)).
- **sandbox-agent:** microVM snapshots go to a bounded tmpfs with a disk fallback,
  and memory is pre-copied ([cloud#20082](https://github.com/unionai/cloud/pull/20082)).

## 2026.11.6

`version` moves `2026.11.5` → `2026.11.6` and `appVersion` moves `2026.11.4` →
`2026.11.6`, picking up the new images. This release stops rendering the
`depot-token` Secret ([#683](https://github.com/unionai/helm-charts/pull/683)), which is breaking for Depot mode: read below
before upgrading.

Notable image changes (unionai/cloud `release/2026.11.4..fc8a27db50`, tagged
`release/2026.11.6`):

- **Union On-Demand:** shared queues, Modal GPU, per-org storage and managed
  secrets. The operator proxy gains an `orgDepot` lookup: with
  `imageBuilderConfig.orgDepot.enabled`, each org's images are looked up in its
  own Depot project, read from the `depot-token` Secret in that org's task
  namespace ([cloud#19890](https://github.com/unionai/cloud/pull/19890)).
- **Image builder:** one registry lookup for ECR, Artifact Registry and ACR
  (go-containerregistry), a new `basic` authentication type for registries that
  speak docker basic auth (GHCR, Depot, private registries), and Depot tags
  longer than 128 characters are shortened with a hash suffix so different
  image specs no longer collide on one tag ([cloud#15338](https://github.com/unionai/cloud/pull/15338)). A failed build's error
  leads with BuildKit's last lines ([cloud#19918](https://github.com/unionai/cloud/pull/19918)).
- **leasor:** enforces org capability limits: max concurrent runs
  ([cloud#19671](https://github.com/unionai/cloud/pull/19671)), max actions per run ([cloud#19704](https://github.com/unionai/cloud/pull/19704)), `max_queue_depth`
  ([cloud#19961](https://github.com/unionai/cloud/pull/19961)) and `max_concurrent_actions` ([cloud#20021](https://github.com/unionai/cloud/pull/20021)). A lease is closed as
  final when the actions service reports the action not found ([cloud#19931](https://github.com/unionai/cloud/pull/19931)),
  and the actions service no longer enqueues an action the leasor already has
  ([cloud#19993](https://github.com/unionai/cloud/pull/19993)).
- **leaseworker:** inline leaseworker retries orchestrators the way flyte-sdk
  retries tasks ([cloud#19928](https://github.com/unionai/cloud/pull/19928)).
- **operator:** cluster health judges DaemonSet pods by their node's readiness
  ([cloud#19965](https://github.com/unionai/cloud/pull/19965)); the operator reports secret names and checks the org's max
  secrets before creating one ([cloud#19861](https://github.com/unionai/cloud/pull/19861)).
- **dataproxy:** reads action data from the pool of the action's queue
  ([cloud#19898](https://github.com/unionai/cloud/pull/19898)).
- Go 1.27.4 ([cloud#20007](https://github.com/unionai/cloud/pull/20007)).

### Chart: `depot-token` is no longer rendered ([#683](https://github.com/unionai/helm-charts/pull/683))

**Breaking (Depot mode only).** Depot mode is `imageBuilder.enabled: true`,
`imageBuilder.buildkit.enabled: false` and an empty `imageBuilder.buildkitUri`. Other
releases render nothing new.

- The chart no longer renders the `depot-token` Secret. It used to render one with a
  placeholder `.dockerconfigjson` (`{"auths":{}}`), so every `helm upgrade` (each Union Fleet
  apply) reset the `registry.depot.dev` credentials an admin had added by hand, and task pods
  failed with "no basic auth credentials". Upgrades now leave `depot-token` alone. The task
  PodTemplate still lists `depot-token` in `imagePullSecrets`, and the build task still reads
  `DEPOT_TOKEN` and `DEPOT_PROJECT_ID` from it, so the admin creates it under that name.
- If you filled the chart-rendered `depot-token`, run this **before** upgrading, or Helm
  deletes the Secret on the upgrade:

  ```bash
  kubectl -n <namespace> annotate secret depot-token helm.sh/resource-policy=keep
  ```

- Argo CD ignores `helm.sh/resource-policy`. With pruning on, also add
  `argocd.argoproj.io/sync-options: Prune=false` to the Secret, or re-create it after the sync:

  ```bash
  kubectl -n <namespace> annotate secret depot-token argocd.argoproj.io/sync-options=Prune=false
  ```

- Clusters that never filled `depot-token` lose only the empty placeholder. Create the Secret
  before running image builds.

### Creating `depot-token`

The Secret lives in the release namespace, has type `kubernetes.io/dockerconfigjson`, and holds
a `registry.depot.dev` auth entry (username `x-token`, password the Depot token) plus
`DEPOT_TOKEN` and `DEPOT_PROJECT_ID`:

```bash
NS=<release namespace>
DEPOT_TOKEN=<depot token>
DEPOT_PROJECT_ID=<depot project id>

kubectl -n "$NS" create secret docker-registry depot-token \
  --docker-server=registry.depot.dev \
  --docker-username=x-token \
  --docker-password="$DEPOT_TOKEN"

kubectl -n "$NS" patch secret depot-token --type merge -p "{\"stringData\":{\"DEPOT_TOKEN\":\"$DEPOT_TOKEN\",\"DEPOT_PROJECT_ID\":\"$DEPOT_PROJECT_ID\"}}"
```

## 2026.11.5

`version` moves `2026.11.4` → `2026.11.5`. `appVersion` stays `2026.11.4`: this is a
chart-only release; no image changes.

- `config.k8s.plugins.k8s.accelerator-device-classes` and `config.k8s.plugins.k8s.accelerator-devices`
  are declared in `values.schema.json`, as a mapping or a list of one-key mappings, so Union Fleet
  accepts them as values edits. They let a cluster point an accelerator device class at the node
  label its nodes carry, e.g. AMD MI355X nodes labelled `amp.dev/amd-gpu=true` on National Compute,
  so `flyte.Resources(gpu="MI355X:8")` schedules there. Nothing is set by default; rendered
  manifests are unchanged ([#679](https://github.com/unionai/helm-charts/pull/679)).

## 2026.11.4

`version` moves `2026.11.3` → `2026.11.4` and `appVersion` moves `2026.11.2` →
`2026.11.4`, picking up the new images. This release carries the RBAC rework
below, which is breaking: read *Migration / action required* before upgrading.
Union Fleet clusters need
[cloud#19932](https://github.com/unionai/cloud/pull/19932) (Fleet values for
2026.11.4: `low_privilege: true`, no `prometheus.rbac.create`) before they move
to this chart.

Notable image changes (unionai/cloud `release/2026.11.2..release/2026.11.4`):

- leaseworker stamps action identity labels on the finalize context, so pools
  started by a cross-project launch scale down
  ([cloud#19863](https://github.com/unionai/cloud/pull/19863)).
- leasor looks up a queue created since its last sync instead of aborting its
  actions ([cloud#19838](https://github.com/unionai/cloud/pull/19838)), and
  backpressure throttles new runs rather than admitted ones
  ([cloud#19876](https://github.com/unionai/cloud/pull/19876),
  [cloud#19875](https://github.com/unionai/cloud/pull/19875)).
- dataproxy reads `GetActionData` from the bucket in the action's URI
  ([cloud#19832](https://github.com/unionai/cloud/pull/19832)).
- List filters match `LIKE` wildcards literally
  ([cloud#19840](https://github.com/unionai/cloud/pull/19840)).
- node-bootstrap keeps the base CRI config in the containerd 1.x override
  ([cloud#19847](https://github.com/unionai/cloud/pull/19847)).
- GPU: MIG pools with partition labels and scale-from-zero, and unified fault
  watching in the node agent
  ([cloud#19105](https://github.com/unionai/cloud/pull/19105),
  [cloud#19106](https://github.com/unionai/cloud/pull/19106),
  [cloud#19099](https://github.com/unionai/cloud/pull/19099),
  [cloud#18751](https://github.com/unionai/cloud/pull/18751)).

Chart changes: RBAC rework (#661), common service accounts for flytepropeller,
clusterresourcesync and union-operator-prometheus (#667), leaseworker dashboard
panels (#676).


Union's RBAC is reorganized by where each grant applies, and `singleNamespace` replaces
`low_privilege` as the scope key. Several changes are breaking, so read *Migration / action
required* before upgrading (#554, #555). [docs/rbac/](docs/rbac/README.md) explains the
model, and [MIGRATION.md](../MIGRATION.md) has a values snippet for each upgrade path.

### Migration / action required

#### Scope key

- **`low_privilege` is renamed `singleNamespace`.** `low_privilege` still works as an alias.
  Both are unset in `values.yaml`, and unset means single-namespace, as `low_privilege: true`
  did before.
- **The render fails when the two keys disagree**, including when two layered values files
  use different names. `examples/values.full-privilege.yaml` and `examples/values-legacy.yaml`
  now set `singleNamespace: false`, so an overlay that sets `low_privilege: true` on top of
  them stops rendering. Use one name in every file.
- **The render fails on a non-boolean scope key.** Before this change a quoted `"false"` was a
  non-empty string, so it meant true.
- **Replace `.Values.low_privilege` in templated values** with `include "singleNamespace" .`.
  This applies in `extraObjects` and the `config.*` blocks. `values.yaml` no longer sets
  `low_privilege`, so `{{ if not .Values.low_privilege }}` is now true at the
  single-namespace default.
- **`namespaces.enabled: false` with `singleNamespace: false` is now multi-namespace.** Before
  this change the chart treated that combination as single-namespace and skipped
  `clusterresourcesync`. To keep the old behavior, set `singleNamespace: true`. Otherwise:
  - Task pods leave the release namespace, and propeller returns to `limit-namespace: all`.
  - The single-namespace task PodTemplate, the `union` task ServiceAccount and the
    image-builder ConfigMap stop rendering.

#### Work namespaces at `singleNamespace: false`

- **Each work namespace needs a `<release-ns>-work-ns` RoleBinding.** That binding is now the
  only grant that reaches a work namespace. If nothing creates it, the install renders clean
  and task pods fail with `Forbidden` on their first run.
- **Enable `clusterresourcesync`, list every work namespace in `namespaces.static`, or create
  the bindings with your own tooling.** `clusterresourcesync.enabled` defaults to `false`. See
  [Who creates the work-namespace binding](docs/rbac/work-namespaces.md#who-creates-the-work-namespace-binding).
- **New render refusals.** The chart refuses a `namespaces.static` that lists the release
  namespace. It also refuses `namespaces.enabled: true` with an empty `namespaces.static`.
- **Layer `examples/values.full-privilege.yaml`** so that kube-state-metrics collects from the
  work namespaces.

#### Pre-seeded namespaces

- **`helm uninstall` keeps the namespaces in `namespaces.static`.** They now carry
  `helm.sh/resource-policy: keep` by default. Delete leftovers with `kubectl`. Argo CD and
  other GitOps controllers ignore that annotation, so add your controller's own retention key:

  ```yaml
  namespaces:
    annotations:
      argocd.argoproj.io/sync-options: Prune=false,Delete=false
  ```

  Set `helm.sh/resource-policy: null` to drop the default.
- **Drop no namespace from the manifest in the upgrade that lands this version.** Helm reads
  the annotation from the live object, and namespaces created by an earlier version lack it,
  so that upgrade deletes them with their contents. Upgrade once with `namespaces` unchanged,
  and drop names in a later upgrade.

#### Renamed and removed RBAC objects

Anything outside the chart that names these objects stops matching. That includes audit
policies, RoleBindings, Kyverno rules and IAM trust policies.

- `union-comp-ns-read` and `union-comp-ns-write` are split into one Role per component,
  `union-<component>-comp-ns-read` and `-comp-ns-write`.
- These roles and bindings are removed, and their rules moved into slot roles:
  - `union-webhook-role` and `union-webhook-binding`
  - `union-nodeobserver`
  - `union-clustersync-resource`
  - `union-clustersync-auth-delegator`, removed outright
  - `operator-system` and `proxy-system`, as roles and as bindings
  - `<release-ns>-leaseworker`, as a role and as a binding
  - `flytepropeller-role` and `flytepropeller-binding`
  - `<release>-node-bootstrap`
- `leaseworker` and `flytepropeller` lose `apiextensions.k8s.io` CRD writes at
  `singleNamespace: false`. The chart installs its CRDs itself. If a dataplane component
  created or updated a CRD for you at runtime, replace that grant.
- A slot declaration of your own under `dataplane.rbac.slots.<name>` must give every rule a
  `verbs` key. Before this change the chart inferred verbs in three of the six slots.

#### `clusterresourcesync.clusterRoleRules`

**BREAKING:** the default is now `[]`. Before this change it granted twelve resources at
`verbs: ['*']` cluster-wide, including `secrets`, `roles` and `clusterrolebindings`. The chart
now derives the grant from the kinds your templates create, at `get`/`create`/`patch`. Set
`clusterRoleRules` only when your templates create one of these:

- Secrets
- RBAC objects beyond the chart's own work-ns binding
- a custom resource with an irregular plural

Verbs must come from `get`, `list`, `watch`, `create`, `update`, `patch`, `delete` and
`deletecollection`. Any other verb fails the render, and so does `apiGroups: ["*"]`. A missing
entry renders clean, and the controller's sync is refused per template at runtime.

#### Identities

- **`commonServiceAccount.enabled: false` now takes effect in single-namespace mode.** Before
  this change the chart ignored it there. Each component gets its own ServiceAccount, and each
  new name needs a cloud-side workload-identity binding. See
  [Caveats](docs/rbac/README.md#caveats).
- **On the vendored gateway, the app-serving workloads change ServiceAccount.** The vendored
  gateway is `apps.enabled: true` with `gateway.enabled: true`, the default. The
  `knative-operator` path keeps upstream's names.

  | Workload | Before | `commonServiceAccount.enabled: true` | `false` |
  |---|---|---|---|
  | `controller` | `controller` | `union-system` | `knative-controller` |
  | `webhook` | `controller` | `union-system` | `knative-webhook` |
  | `autoscaler`, `autoscaler-hpa` | `controller` | `union-system` | `knative-autoscaler` |
  | `activator` | `activator` | `union-system` | `knative-activator` |
  | `net-kourier-controller` | `net-kourier` | `union-system` | `net-kourier` |

  A rule keyed on `controller` becomes three rules under per-component identities, or it
  stops matching the webhook and the autoscalers.

#### App serving on the vendored gateway

- **The net-kourier image must be `2026.8.4` or later.** The chart removes Kourier's
  cluster-wide `secrets` read, which older images need. Against an older image the controller
  shows `1/1 Running` while every new app hangs at `IngressNotConfigured`.

  Lift any `image.union.tag` pin below `2026.8.4` in the same change. If you cannot, stay on
  the previous chart version.
- **The chart no longer ships Knative's aggregation roles.** Grant what you need explicitly:
  - A ClusterRole of yours that aggregates on `duck.knative.dev/addressable` or
    `duck.knative.dev/podspecable` loses those rules.
  - Holders of the built-in `admin`, `edit` and `view` roles lose access to Knative Serving
    objects.
  - A role labelled `serving.knative.dev/controller: "true"` no longer reaches the Knative
    binaries.
- **Knative TLS certificate provisioning is removed, and TLS terminates at the Envoy
  gateway.** The `config-certmanager` ConfigMap and the `routing-serving-certs` Certificate
  are gone. Six Knative TLS settings, all off by default, can no longer be turned on.
- **Remove `gateway.config.certmanager` and `gateway.config.network`** from your values. The
  chart ignores both.

#### Monitoring and ingress

- **Remove `prometheus.rbac.create` and `prometheus.kube-state-metrics.rbac.create`.** The
  chart writes that RBAC itself and refuses to render if either is `true`.
- **Drop any scope guard around the `kubernetes-cadvisor` job** in
  `prometheus.extraScrapeConfigs`. The job now runs in both modes.
- **A scrape job of your own that discovers outside the release namespace needs its own Role
  there.** At `singleNamespace: false` prometheus and kube-state-metrics lose their
  cluster-wide discovery reads.
- **These kube-state-metrics features fail the render**, because each was broken with
  `rbac.create: false`:
  - `kubeRBACProxy`
  - `customResourceState`
  - `autosharding`
  - `rbac.extraRules`

  To add metrics, add the collector to `prometheus.kube-state-metrics.collectors`.
- **A templated `prometheus.kube-state-metrics.namespaces` entry fails the render** under
  `singleNamespace: true`. Use `releaseNamespace: true` instead.
- **`prometheus.kube-state-metrics.metricRelabelings` and `dcgm-exporter.namespace` are
  removed.** Neither had an effect.
- **ingress-nginx watches only the release namespace.** To serve an Ingress from elsewhere,
  set both `ingress-nginx.rbac.scope: false` and `ingress-nginx.controller.scope.enabled:
  false`. The chart errors if only one is set. Under scoped RBAC,
  `ingress-nginx.controller.scope.namespace` must be empty or name the release namespace.

#### Pod webhook registration

At `singleNamespace: true` with `flytepropellerwebhook.managedConfig: false`, nothing creates
the `MutatingWebhookConfiguration`. The webhook never self-registers in that mode, and the
chart no longer grants the write it could not use. Set `managedConfig: true` or create the
object yourself.

#### Quoted booleans

Most boolean keys read a quoted `"false"` as true. For example,
`namespaces.enabled: "false"` creates every namespace in `namespaces.static`. If your values
are generated, check that the generator emits real booleans. `templatefile` and heredoc
pipelines stringify scalars, and `yamlencode` emits real booleans.

### Single-namespace mode

Single-namespace mode now scopes grants and leaves features on. It keeps a fixed allowlist
of cluster-scoped reads, `SCOPE_ALLOWLIST` in `tests/test-rbac-guards.sh`. See
[What `singleNamespace: true` promises](docs/rbac/README.md#what-singlenamespace-true-promises).

These changes reach every existing `low_privilege: true` install:

- `config.operator.collectUsages.enabled` follows its value, which defaults to `true`, so
  usage collection starts.
- `config.operator.disableClusterPermissions` defaults to `false`, so the operator's node
  informer runs. A new `<release-ns>-operator-cluster-read` ClusterRole grants it `nodes`
  `list`/`watch`.
- With `billing.model: None`, a new `<release-ns>-operator-comp-ns-read` Role grants
  `metrics.k8s.io` `pods` `list` for the usage aggregator.
- The operator and its proxy roll on upgrade, because the operator config changes.
- The `union-leaseworker` PriorityClass is created, and so is flytepropeller's when
  flytepropeller is enabled. Set `priorityClass.create: false` on either to bring your own.
- The operator's Prometheus heartbeat is dropped only when `prometheus.enabled` is false.
- App serving stays on by default and brings Knative's cluster-wide reads, the one exception
  to the allowlist. Set `apps.enabled: false` to hold the install to the list.

The chart now parses the operator's boolean flags the way the operator does. A string
`"True"` or `"1"` for `collectUsages.enabled` or `disableClusterPermissions` counts as on, and
a value the operator cannot parse fails the render.

With `commonServiceAccount.enabled: false`, the operator, proxy and webhook accounts gain the
pooled work-ns wildcard in the release namespace. That covers Union's own Deployments and
Secrets. Before this change each held only its own resources there. At the default shared
identity, the one account already held the wildcard. See
[The wildcard is not the boundary](docs/rbac/slots.md#the-wildcard-is-not-the-boundary).

### RBAC by destination

Union's grants are organized by where they apply. Each component declares rules into slots,
and the chart emits one role per slot. See [docs/rbac/slots.md](docs/rbac/slots.md).

| Role | Kind | Bound | Holds |
|---|---|---|---|
| `union-<component>-comp-ns-read`, `-comp-ns-write` | `Role` | release namespace | that component's access to Union's own objects |
| `union-work-ns` | `ClusterRole`, or `Role` under `singleNamespace` | one RoleBinding per work namespace | access to user tasks, apps and builds, pooled across components |
| `union-<component>-work-ns-cluster-read` | `ClusterRole` | cluster-wide | read-only watches across all namespaces, at `singleNamespace: false` only |

Every rule now names its own verbs, and the chart refuses wildcard verbs, `escalate`,
`impersonate` and `bind`. The all-groups wildcard `apiGroups: ["*"]` is refused outside
`union-work-ns`. The verbs narrow as follows:

| Grant | Before | Now |
|---|---|---|
| proxy, in a work namespace | full write set | `get`, `list`, `watch` |
| pod webhook, on `secrets` and `pods` in a work namespace | full write set | `get`, `list`, `watch`, `create`, `update`, `patch` |
| `knative-controller`, on `serviceaccounts` and `secrets` | full write set | `get` |
| `net-kourier`, on `ingresses` | full write set | `get`, `list`, `watch`, `patch`, plus `update` on `ingresses/status` |
| `deletecollection` | every rule in three slots | `flyteworkflows` and the Knative API groups |
| `endpoints/restricted` | the surrounding rule's verbs | `create` |

Cluster-wide grants that are narrowed or removed:

- **leaseworker and flytepropeller.** Before this change a ClusterRoleBinding gave each a
  wildcard on every resource in every namespace, `kube-system` included. The wildcard now
  reaches only the work namespaces, through `union-work-ns`. Each keeps a `list`/`watch`-only
  `-work-ns-cluster-read` role.
- **Pod webhook.** Its ClusterRole over `secrets`, `pods` and `replicasets/finalizers` moves
  into `union-work-ns`. It keeps cluster-wide `secrets` `list`/`watch` for its unscoped Secret
  cache, at `singleNamespace: false` only.
- **clusterresourcesync.** Twelve resources at `verbs: ['*']` become four at
  `get`/`create`/`patch`, plus `bind` pinned to `union-work-ns`. The binding to
  `system:auth-delegator` is removed, because the controller makes no TokenReview or
  SubjectAccessReview.
- **Operator.** `namespaces` and `nodes` lose their write verbs in every mode. Its `nodes`
  and `/metrics` reads move to `<release-ns>-operator-cluster-read`. At
  `singleNamespace: false` its release-namespace Secret and Deployment writes are granted only
  with `config.operator.secretsWatcher.enabled` or `config.operator.syncClusterConfig.enabled`.
- **Pre-upgrade cleanup hook.** Before this change it could delete any
  `MutatingWebhookConfiguration` in the cluster. Every rule is now pinned by `resourceNames` to
  the four objects the Job deletes.

Each remaining cluster-scoped write is a `cluster-write` declaration, commented with its
reason. [The `clusterresourcesync` risk](docs/rbac/work-namespaces.md#the-clusterresourcesync-risk)
covers the broadest one.

Grants added or moved:

- **`taskPluginClusterReadRules` (new)** gives leaseworker and flytepropeller cluster-wide
  `list`/`watch` on the CRDs you list, at `singleNamespace: false`. Spark, Ray, Dask, Kubeflow
  and JobSet plugins need it there. The key's comment in `values.yaml` lists the entries for
  the stock plugins.
- **Each component's release-namespace calls are granted in its own `comp-ns` Role.** At
  `singleNamespace: false` the work-ns role is not bound in the release namespace. A new
  `<release-ns>-secret-read` Role in `proxy.secretsNamespace` covers the webhook's and
  leaseworker's Secret reads. See [Choosing a slot](docs/rbac/slots.md#choosing-a-slot).
- **The leaseworker's event watcher is granted** through `-work-ns-cluster-read` at
  `singleNamespace: false`. Under `singleNamespace` it needs a leaseworker image that includes
  [cloud#18782](https://github.com/unionai/cloud/pull/18782), which `appVersion` `2026.10.0`
  predates. With an older image, task status omits Kubernetes events.
- **nodeobserver works under `singleNamespace: true`.** Its rules now sit in
  `union-nodeobserver-cluster-read` and `-cluster-write` in both modes.
- **Grants from earlier releases now live in slot roles:**
  - The operator's release-namespace workload reads from #613 are in
    `<release-ns>-operator-comp-ns-read`.
  - The node-capacity reads from #565 are in `<release-ns>-operator-cluster-read`.
  - node-bootstrap's taint removal from #646 is in `<release-ns>-node-bootstrap-cluster-read`
    and `-cluster-write`.

### App-serving RBAC on the vendored gateway

The 16 hand-vendored Knative Serving and Kourier RBAC objects are deleted. Each app-serving
binary now declares into the chart's slots:

- one `<release-ns>-knative-<component>-cluster-read` ClusterRole per component, for
  `list`/`watch` informer reads
- one `<release-ns>-knative-webhook-cluster-write`, whose rules are all pinned by
  `resourceNames`
- namespaced `comp-ns` Roles and the pooled work-ns role for everything else

At the chart default, cluster-scoped write grants in an app-serving render drop from 118 to
4. Cluster-wide `pods` `create` is gone, and so are cluster-wide writes on
`serviceaccounts`, `namespaces` and CRDs.

- **`knative-controller` reads `serviceaccounts` and `secrets` through the work-ns role.**
  Before this change it could `get` any Secret on the cluster. Digest resolution now depends
  on the work-ns RoleBinding in the app's namespace. If the binding is missing, the Revision
  reports `ContainerMissing`.
- **Several cluster-wide writes move to the work-ns role:**
  - `autoscaling/horizontalpodautoscalers`
  - `apps/deployments/scale` `patch`, which replaces `*/scale` on every group
  - `endpoints/restricted` `create`
- **The autoscaler uses `discovery.k8s.io` EndpointSlices instead of core Endpoints.**
- **`knative-webhook` keeps 41 of the 208 resource-verb permissions it held.** It now holds
  its own ConfigMaps and Secrets, its webhook configurations and a `get` on the release
  Namespace. If it needs a removed grant, it stays `1/1 Running` and rejects every
  `serving.knative.dev` write.
- **At `singleNamespace: false` with per-component identities, `knative-controller`,
  `knative-autoscaler` and `net-kourier` join the pooled work-ns role.** They gain its
  wildcard in the work namespaces.

### Third-party subchart RBAC

The chart writes the prometheus and kube-state-metrics RBAC itself, the same in either mode,
in `templates/prometheus/rbac.yaml`.

- `kubernetes-cadvisor` is scraped through the API server proxy in both modes, so Task-Level
  Monitoring works under `singleNamespace`.
- `kubernetes-apiservers` is scraped in both modes, with endpoint discovery in `default` only.
- kube-state-metrics collects 6 resources instead of 28, the set the managed dataplanes
  collect.
- Eight cluster-wide upstream scrape jobs are dropped. Pods and services annotated
  `prometheus.io/scrape` are no longer discovered. Add a job under
  `prometheus.extraScrapeConfigs` if you need one.
- FluentBit no longer creates a ClusterRole, because it calls no Kubernetes API here.
- The prometheus and kube-state-metrics cluster-scoped role names carry the release
  namespace, so two dataplanes in one cluster get separate objects.
- metrics-server is unchanged.

`remote_write` volume shifts as a result. Under `singleNamespace`, `kube_*`, `container_*`
and API server series start flowing. At `singleNamespace: false`, kube-state-metrics sends
fewer series and annotation-discovered targets stop.

### Namespace keys

- **`namespaces.static` (new)** lists the work namespaces to pre-create when
  `namespaces.enabled: true`. It defaults to the six names the chart hardcoded before, so the
  rendered output is unchanged. See [docs/rbac/work-namespaces.md](docs/rbac/work-namespaces.md).
- **`namespaces.labels` and `namespaces.annotations` (new)** set metadata on the namespaces in
  `namespaces.static`. Namespaces that `clusterresourcesync` creates take theirs from its
  `a_namespace` template.

### Other changes

- **FlytePropeller and `clusterresourcesync` run on the common account** when
  `commonServiceAccount.enabled` is true, the default, so `commonServiceAccount.annotations`
  and `imagePullSecrets` reach them. The chart no longer creates `flytepropeller-system` or
  `union-clustersync-system` then, and their RBAC binds `commonServiceAccount.name`, so the
  common account now also holds `clusterresourcesync`'s cluster-wide Namespace and
  RoleBinding writes ([docs/rbac/work-namespaces.md](docs/rbac/work-namespaces.md)). Move any
  `flytepropeller.serviceAccount.*` or `clusterresourcesync.serviceAccount.annotations`
  settings to `commonServiceAccount`. Make sure a cloud identity bound to either old account
  also trusts the common account: `flytepropeller-system`, or `clusterresourcesync`'s
  `union-clustersync-system` (`union-<name>` if you set `clusterresourcesync.serviceAccount.name`).
  That identity can be an IRSA trust subject, a Workload Identity member, or a federated
  credential. Set `commonServiceAccount.enabled: false` to keep the dedicated accounts.
- **Prometheus can run on the common account.** The parent chart's Prometheus bindings
  already follow `prometheus.serviceAccounts.server.name`; set `create: false` and
  `name: union-system` there to use it.
- **`uvolMountBroker.block.allow` defaults to where Union's tasks run** (#606). Before this
  change block mode was off under `singleNamespace`. It is now allowed in the release
  namespace, and at `singleNamespace: false` it is still allowed for every pod.
- **`uvolMountBroker.block.allow` is rendered through `tpl`.** `[]` still disables block
  mode.
- **The Union Dataplane Overview dashboard's `V2 — leaseworker` row gains three panels:**
  *Actions terminated (by phase)* (`leaseworker:dispatcher:actions_terminated`), *System errors:
  transient vs exhausted* (`leaseworker:dispatcher:system_errors`, `system_errors_exhausted`) and
  *Control-plane link: heartbeat errors / stream reconnects* (`leaseworker:heartbeater:request_errors`,
  `leaseworker:stream:reconnections`). *Active leases* also plots `leaseworker:finished_run_leases`,
  the finished actions whose report the leasor has not accepted yet.

### Fixes

- The operator-proxy starts when `imageBuilder.defaultRepository` is unset. Before this
  change it crash-looped, in every earlier release. The proxy's `defaultRepository` now uses
  the same helper as `image-builder.default-repository`.
- The cluster health snapshot and the proxy's ClusterConfig service can read the component
  ConfigMaps and the propeller shard PodTemplate
  ([cloud#19250](https://github.com/unionai/cloud/pull/19250)). Before this change the
  PodTemplate read was refused on every install. The ConfigMap reads were refused when app
  serving was off or components had their own ServiceAccounts.
- Under `singleNamespace`, `kube_*` metrics return. They had been missing since 2026-05-02,
  because the kube-state-metrics RoleBinding named a nonexistent ServiceAccount.
- Under `singleNamespace`, `container_*` metrics return. The `kubernetes-cadvisor` job had
  received `403` responses.
- Prometheus scrapes itself at `/prometheus/metrics`, under `server.prefixURL`. If you change
  `prefixURL`, change the job with it.
- The "deployments available" dashboard panel has data again.
- The *Dispatcher queue depth* panel of the Union Dataplane Overview dashboard has data again.
  It read `leaseworker:dispatcher:queue_depth`, which the leaseworker does not emit; it now plots
  `leaseworker:dispatcher:queue_main_depth` and `queue_priority_depth`, the two lanes of the
  dispatcher's work queue.
- `gpu-metrics` looks for dcgm-exporter in the release namespace instead of `kube-system`.

## 2026.11.3

`version` moves `2026.11.2` → `2026.11.3`. `appVersion` stays `2026.11.2`: this is a
chart-only lockstep release with the `onebox` chart (#669); no data-plane template,
values or image changes.

## 2026.11.2

`version` and `appVersion` move `2026.11.0` → `2026.11.2`.

### Image mirrors and pre-warm (#638)
### Packaged `values.schema.json` declares the values Union Fleet sets

The chart now ships a partial, open JSON Schema generated from `# @schema`
blocks in `values.yaml` (`make values-schema`). It declares the paths Fleet's
vendor templates set that `values.yaml` does not default: `provider`,
`global.AWS_ACCOUNT_ID`, `global.AWS_REGION`, the `awsConfig`/`azureConfig`/
`gcpConfig` blocks under `config.proxy.smConfig` and
`config.core.webhook.embeddedSecretManagerConfig`, the `azureLogAnalytics`/
`gcpLogging` sources under `config.proxy.persistedLogs`, the node label,
selector and toleration keys under `config.k8s.plugins.k8s`, and
`azure-log-templates`/`stackdriver-enabled` under
`leaseworker.task_logs.plugins.logs`. Fleet registration of this and later
releases accepts those paths without a cloud-side compatibility list.

Helm now type-checks exactly those keys on install and upgrade (for example
`stackdriver-enabled` must be a boolean). No other key is constrained, no
mapping is closed, and rendered manifests are unchanged.
`tests/fleet-values-paths.txt` plus `make check-values-schema` fail CI when a
chart change stops accepting a path Fleet writes.

### Image mirrors and pre-warm

`global.imageMirrors` (upstream registry => mirror prefix) routes the chart's images
through a pull-through cache, such as an ECR pull-through cache for `public.ecr.aws` or
Artifact Registry remote repositories. It covers Union's images, the kubectl hook,
BuildKit (including the Nydus BuildKit image), flyteconnector, copilot, and node-bootstrap
with its fluent-bit sidecar. The pod webhook rewrites task-pod
images from `flytepropellerwebhook.imageMirrorPaths` and the secrets init container
through the mirror. With the map set, an `image-prewarm` pre-install/pre-upgrade hook
pulls every mirrored image through the cache before the rollout. Bind its service
account to an identity that can read the mirror with
`imagePrewarm.serviceAccount.annotations`, or set `imagePrewarm.enabled: false`.
Third-party subcharts are routed through their own image values. See the README's
*Image mirrors* section.

Union's images now default to the `public.ecr.aws/unionai` registry alias instead of
`public.ecr.aws/p0i0a9q8`. Both aliases serve the same images, but a pull-through cache
keys on the path, so this chart and Union's BYOC dataplanes now pull the same one.

`image.union.repository`, `image.envoy.repository`, `image.kubectl.repository`,
`image.flytecopilot.repository`, `flyteconnector.image.repository`,
`imageBuilder.buildkit.image.repository`,
`imageBuilder.buildkit.nydus.image.repository`, `nodeBootstrap.image.repository`,
`nodeBootstrap.fluentBit.image.repository` and
`flytepropellerwebhook.legacyWebhookCleanup.image.repository` are now run through
`tpl`. Literal overrides work as before.

## 2026.11.0

`version` moves `2026.10.1` → `2026.10.2`; `appVersion` moves `2026.10.0` → `2026.10.5`.

### flyteconnector image default bumped to py3.13-v2.12.1

The default was `py3.13-2.0.0b50.dev3-g695bb1db3.d20260122`, built 22 January 2026
and set once, as a side effect of an unrelated PR (#443). Nothing bumps it, so it
drifted about nine months behind the chart.

That matters because it predates every connector plugin's release. A fresh install
using BigQuery, Snowflake, Databricks, Spark or Slurm gets a connector image without
the plugin in it: the deployment starts, the connector never advertises the task type
in ListConnectors, and tasks sit unroutable rather than failing with anything that
names the cause. Every connector user has to override `flyteconnector.image` today.

`py3.13-v2.12.1` ships flyteplugins-{bigquery,databricks,slurm,snowflake,spark} —
verified by running the image rather than by reading the build file.

Operators who pin `flyteconnector.image` are unaffected.

### Nydus lazy image pulls (opt-in)

Self-managed dataplanes can now pull images lazily with Nydus, as the managed
BYOC dataplanes already do. Two switches, both off by default, turned on in
this order:

- `nodeBootstrap.enabled` deploys the `union-node-bootstrap` DaemonSet, which
  installs the Nydus snapshotter on each node and restarts containerd and
  kubelet there. It is privileged, uses `hostPID`/`hostNetwork` and writes to
  the host's `/etc` and `/home/kubernetes`. It needs an aws, gcp or azure node
  image with systemd and a writable `/etc` (not Bottlerocket). Put
  `nodeBootstrap.startupTaintKey` on worker nodepools as a startup taint. On
  GKE it also needs the `union-node-bootstrap-critical` ResourceQuota the chart
  now creates (`nodeBootstrap.priorityClassQuota`), and GKE image streaming off
  on those nodepools.
- `imageBuilder.enableImageOptimization` then builds **every** image the
  dataplane builds in Nydus format, and switches the in-chart BuildKit (and its
  ARM builder) to Union's image that bundles `nydus-image`. It refuses to render
  without `nodeBootstrap.enabled`. Those images run only on nodes with the
  snapshotter: keep every nodepool a task pod can land on inside
  `nodeBootstrap.nodeSelector`, and expect them not to run where they are
  pulled elsewhere (CI, a laptop, another cluster).

Both images default to the appVersion tag, which releases publish from
unionai/cloud#19504 onward; earlier releases have no such tag, so set
`nodeBootstrap.image.tag` / `imageBuilder.buildkit.nydus.image.tag` to a commit
SHA to try this on one.

## 2026.10.1

`version` moves `2026.10.0` → `2026.10.1`. `appVersion` stays `2026.10.0`: this is
a chart-only release, so the Union images are unchanged.

**Read "Zero trust is the default" before upgrading** — self-hosted installs must
set `zero_trust.enabled: false` first.

### Prometheus enables `auto-gomemlimit` by default

`prometheus.server.extraFlags` now includes `enable-feature=auto-gomemlimit`. In
Prometheus 2.55+ (dataplane chart bundles Prometheus v2.55.1), this automatically
configures Go runtime `GOMEMLIMIT` to 90% of the container cgroup memory limit,
preventing the Go memory allocator from retaining freed heap and causing
cgroup-level OOM kills at nightly load peaks.

If your installation overrides `prometheus.server.extraFlags`, ensure you include
`enable-feature=auto-gomemlimit` along with the baseline flags `web.enable-lifecycle`
and `enable-feature=expand-external-labels`. Alternatively, use `prometheus.server.extraArgs`
(a map, which merges cleanly in Helm) to append custom flags without replacing defaults.

### Zero trust is the default

`zero_trust.enabled` now defaults to `true`, so the Envoy gateway, the dataproxy
backend and the tunnel-service dataplane ingress render without any values change.

**Self-hosted installs must set `zero_trust.enabled: false` before upgrading.**
Zero trust is not supported for self-hosted control planes.

An install that still runs the knative-operator path must run the
[`knative-migration`](../knative-migration/README.md) chart before upgrading;
skipping it deadlocks the upgrade. Then set `gateway.enabled: true` and
`knative-operator.enabled: false` in the dataplane values; zero trust fails to
render with `gateway.enabled: false`.

An install with `secrets.admin.enable: false` now fails to render: the zero-trust
Prometheus `remote_write` reads its oauth2 client secret from `union-secret-auth`.
Enable `secrets.admin`.

On OpenShift, the Kourier gateway SCC and its RBAC now also render under zero trust.

`examples/values.zero-trust.yaml` is removed because the defaults now match it.

### `configChecksum` is the hash of the ConfigMap's data

No values change. Every Union workload the operator tracks (propeller, the pod
webhook, the leaseworker, the operator, its proxy, the dataproxy and syncresources)
now stamps `configChecksum` on its pod template with the config hash of the cluster
health contract: the hex sha256 of its ConfigMap's `data` serialized as JSON with the
keys sorted, which is what the operator computes over the live ConfigMap for
`ComponentConfig.config_hash` ([cloud#19176](https://github.com/unionai/cloud/pull/19176),
[cloud#19218](https://github.com/unionai/cloud/pull/19218)). Before, the stamp was the
sha256 of the rendered manifest text, truncated to 63 characters, which equalled
nothing the operator could compute, so the control plane could not tell whether a pod
ran its ConfigMap's current data. With this release it can, and the console's
per-component config state ([cloud#19250](https://github.com/unionai/cloud/pull/19250))
lights up for these workloads instead of reading "unknown". Until a dataplane runs
this release its pods read "unknown", never "restart required".

Each of those workloads rolls once on the upgrade, since the annotation value
changes. Only the `data` is hashed now, so a later change to a ConfigMap's labels or
to template whitespace no longer rolls its pods; a change to the data still does.
`union-nodeobserver` and `union-uvol-broker` keep the old stamp: the operator does not
track their ConfigMaps, and re-stamping them would roll both DaemonSets for nothing.

To check a stamp by hand:

```sh
kubectl -n union get cm leaseworker -o json \
  | jq -j '.data // {} | tojson | gsub("<";"\\u003c") | gsub(">";"\\u003e") | gsub("&";"\\u0026")' \
  | shasum -a 256
kubectl -n union get deploy leaseworker -o jsonpath='{.spec.template.metadata.annotations.configChecksum}'
```

The three `gsub`s matter: Go's `json.Marshal`, and so helm's `toJson`, HTML-escapes
`<`, `>` and `&`; jq does not.

### Every Union workload carries `platform.union.ai/component`

Nothing to do: the only values change is new defaults, `fluentbit.labels`,
`fluentbit.podLabels` and `prometheus.commonMetaLabels`, that carry the label into those
subcharts. Every Deployment and DaemonSet this chart provisions, and the `prometheus` and
`fluent-bit` subcharts through those values, now carry `platform.union.ai/component: <id>`
in `metadata.labels` and on their pod template (see `CONVENTIONS.md` for the ids). The
label is emitted after `additionalPodLabels`, a component's `podLabels` and a gateway
component's `labels`, so a values layer that sets the same key cannot override it. The
operator's cluster snapshot discovers Union workloads by this label instead of by their
names ([cloud#19163](https://github.com/unionai/cloud/pull/19163)), so such an operator
reports no `components` section until a dataplane runs this release. Selectors are
untouched, so the upgrade is a plain rollout.

The `knative-operator` subchart carries the label from its own 2026.10.0 release, which
ships with this change; the `knative-operator` dependency stays pinned to 2026.6.0 here and
is bumped in a follow-up once 2026.10.0 is published, so a legacy install's knative
operator is not reported until then.

### The operator reads plugin configuration from its own ConfigMap, and connector-config as a mount

No values change and nothing to do. The operator ConfigMap gains a `plugins.yaml` key
rendered from the same `config.enabled_plugins` and `config.core.manager` values the
leaseworker and propeller run from: the enabled plugin ids, the `agent-service`,
`connector-service` and task-log `logs` sections, and the manager's sharding. The cluster health snapshot
the operator pushes to the control plane
([cloud#19143](https://github.com/unionai/cloud/pull/19143)) reads its plugins and
connectors sections from there instead of fetching the leaseworker and propeller
ConfigMaps on every push. As in the leaseworker ConfigMap, the connector sections are
rendered only while `flyteconnector.enabled`.

The operator pod also mounts the `connector-config` ConfigMap, where the apps
controller keeps the connector apps' endpoints, at `operator.connectorConfigMountPath`
(default `/etc/union/connector-config`). The mount is optional: this chart does not ship
that ConfigMap, so the directory stays empty and the operator reads it as no apps.

The operator defaults to that same path, so its ConfigMap sets
`clusterHealth.connectorConfigPath` only when `operator.connectorConfigMountPath` is
changed. An operator older than cloud#19143 decodes its config strictly and fails at
startup on that key, so set a non-default mount path only with an operator at or after
it. An operator at or after cloud#19143 on a chart without `plugins.yaml` reports no
plugins or connectors in the snapshot until the chart is upgraded.

### Zero-trust metrics `remote_write` authenticates as `secrets.admin.clientId`

In zero-trust mode the Prometheus `remote_write` oauth2 `client_id` was derived as
`<global.ORG_NAME>-<global.CLUSTER_NAME>-operator`, while its `client_secret_file`
is the secret of the `secrets.admin` app. The two matched only when the admin app
happened to follow that naming; otherwise every batch failed with
`400 invalid_client` (and with the globals unset it rendered `--operator`). The
`client_id` is now `secrets.admin.clientId`, the same app id the operator reports
in its heartbeat, and the chart fails at render time when it is empty.

### `telemetry.enabled: false` opts task pods out of telemetry

New value `telemetry.enabled` (default `true`). Setting it to `false` injects
`DO_NOT_TRACK=1` ([donottrack.sh](https://donottrack.sh)) into every task pod
through the k8s plugin's `default-env-vars`, which turns off flyte-sdk's crash
reports and usage counts. Defaults render unchanged.

## 2026.10.0

`version` and `appVersion` move `2026.9.7` → `2026.10.0`.

### Dataplane images

- **The node components are now one binary.** The node-readiness observer, the
  uvol mount broker and the GPU fault watcher run as goroutines of a single
  `nodeagent` process behind one DaemonSet, ServiceAccount, ConfigMap and
  ClusterRole, replacing their separate ones.

  Configuration moved to named sections, which is why this chart now emits
  `nodeobserver.config` under a `nodeReadiness:` key **as well as** at the
  document root (see Unreleased in 2026.9.7, shipped here). The older and newer
  binaries each read their own half and ignore the other, so this chart and the
  dataplane image may be rolled in either order.

  The unified DaemonSet is **off by default** (`unionNodeAgent.enabled`).
  Enabling a component requires disabling its standalone gate in the same
  change — the chart refuses to render a component in both shapes, because two
  brokers on one node rebind the same kubelet CSI socket and write the same
  journal. For the broker specifically, drain volume-using task pods from a node
  before cutting it over.
- Node readiness: the CNI gate no longer fails open, and the wait is skipped on
  a node that carries no startup taint.
- Image builder: an optional persistent BuildKit cache on a Union block Volume.
  The broker serves it, so the broker has to run on the image builder's nodes
  too — see `uvolMountBroker.extraNodeSelectorTerms`.
- Operator: reports the cluster's own region, from config or its nodes'
  topology label; cluster-snapshot gaps on v2-only dataplanes fixed.
- Metrics gateway: multiple pipelines and native ClickHouse sinks; dataplane
  `remote_write` is filtered to the gateway keep-list at the source.
- Leaseworker: cached outputs are copied within the object store, and
  `POD_NAMESPACE` is set so default pod templates resolve.
- Go toolchain updated to 1.27.2; flyte2 picks up unified Redis configuration
  ([flyteorg/flyte#8121](https://github.com/flyteorg/flyte/pull/8121)).

## 2026.9.7

`version` and `appVersion` move `2026.9.6` → `2026.9.7`.

### Dataplane images

- uvol mount broker: **block-mode Volumes**. The broker formats, loop-attaches,
  freezes, trims, grows and detaches a Volume's ext4 image for the pod
  ([cloud#18743](https://github.com/unionai/cloud/pull/18743)). This is the image half of `uvolMountBroker.block.*` (below); a
  2026.9.6 broker refuses the block verbs, so block volumes need this image.
- uvol mount broker: probes a channel's daemon (`statfs`, bounded by
  `autoAbortProbeTimeout`, default 10 s) before auto-aborting it, and spares
  one that answers ([cloud#18749](https://github.com/unionai/cloud/pull/18749)). A sequential reader holds the waiting count
  constant while it makes progress, and a read-only mount holds no client
  session, so the old rule aborted healthy mounts mid-read after 5 minutes.
- Apps operator: patches KService annotations in place for metadata-only
  changes, no longer records phantom app revisions on operator rollout, and
  marks timed-out rollouts `FAILED` ([cloud#18700](https://github.com/unionai/cloud/pull/18700)). The `patch` verb it needs is in this
  chart (#605, below). It also retries app status conflicts and repairs
  namespaces ([cloud#18680](https://github.com/unionai/cloud/pull/18680)), and skips pods without a Deployment owner in the secrets
  watcher ([cloud#18768](https://github.com/unionai/cloud/pull/18768)).
- Leaseworker: debug pages ([cloud#18709](https://github.com/unionai/cloud/pull/18709)); lease stream errors are preserved and
  deleted workers quiesce ([cloud#18602](https://github.com/unionai/cloud/pull/18602)).

Image source: [cloud changes since release/2026.9.6](https://github.com/unionai/cloud/compare/release/2026.9.6...release/2026.9.7).

### The operator reads the namespace's DaemonSets and StatefulSets

The operator's Role gains read-only (`get`, `list`, `watch`) access to `daemonsets` and
`statefulsets` in the release namespace, next to the `deployments` it already had. The
cluster health snapshot it pushes to the control plane
([cloud#18817](https://github.com/unionai/cloud/pull/18817)) reports every Union workload in
the namespace with its pods; without the grant an operator on that release omits the whole
`components` section and counts a `components_failures` metric on every push. No behaviour
change for anything else.


The connector was the only component that always created and used its own service account,
bypassing `commonServiceAccount`. That account gets no annotations by default, so the pod
authenticates as the node's default cloud identity — fine while a connector only talks to
its remote system, but not once one writes to object storage. A connector-side upload fails
with `403 ... storage.objects.create denied` (GCP) or `AccessDenied` (S3), and on GKE
nothing in the chart could fix it without adding a workload-identity binding for a new
service account.

`flyteconnector` now follows the same pattern as leaseworker and webhook:

- With `commonServiceAccount.enabled` (the default), the deployment uses
  `commonServiceAccount.name` (`union-system`) and **no `flyteconnector` service account is
  created**. That account already carries `additionalServiceAccountAnnotations`, so the
  connector inherits the platform identity with no IAM change.
- With the common service account disabled, the standalone `flyteconnector` account now
  renders `global.serviceAccountAnnotations` first, then any
  `flyteconnector.serviceAccount.annotations` on top.

Upgrade note: anything attached to the `flyteconnector` service account *name* — an IRSA
trust-policy condition, a GKE workload-identity binding, RBAC — now applies to
`union-system` unless `commonServiceAccount.enabled` is false.
`flyteconnector.serviceAccount.annotations` and `.imagePullSecrets` likewise only take
effect in that standalone case, which is how every other component already behaves. Helm
prunes the now-unused account on upgrade.

### Azure GPU accelerator node label

Azure dataplanes (`values.azure.yaml`) now match GPU workloads on
`platform.union.ai/accelerator` (and `platform.union.ai/gpu-partition-size` for
partitions) instead of Flyte's AWS default `k8s.amazonaws.com/accelerator`, which
AKS nodes never carry. Before this, a task requesting any GPU type stayed Pending on
Azure. GPU node pools must carry `platform.union.ai/accelerator=<device>`, where the
device is Flyte's name for the GPU (for example `nvidia-a10`, `nvidia-tesla-h100`).

### uvol mount broker on by default

`uvolMountBroker.enabled` now defaults to `true`. Agent Sessions workspaces, and
any task that mounts a Union Volume, reach it through the broker's
`volumes.union.ai` CSI driver; on a dataplane installed from the chart defaults
those pods sat in `FailedMount` ("driver name volumes.union.ai not found in the
list of registered CSI drivers"). The managed clusters that use Volumes already
set it per cluster, so this changes nothing there.

The broker is a privileged DaemonSet (host root, `CAP_SYS_ADMIN`, `/dev/fuse`),
pinned by its default `nodeSelector` to `flyte.org/node-role: worker` — the
nodes task pods can land on. A cluster that will not use Volumes can keep it off
with `uvolMountBroker.enabled: false`.

`values.openshift.yaml` keeps it off: the chart ships no
SecurityContextConstraints for the broker, so OpenShift would refuse its pods.
OpenShift installs are unchanged.

### uvol mount broker: block-mode Volumes

`uvolMountBroker.block.allow` and `uvolMountBroker.block.freezeMax` configure
block-mode Volumes: the broker attaches a Volume's ext4 image as a loop device
for pods its rules allow
([cloud#18743](https://github.com/unionai/cloud/pull/18743)). Leaving
`block.allow` unset allows **every pod** (`[{namespace: "*"}]`) when
`low_privilege` is false, and disables block mode when it is true. Set an
explicit list to restrict it, or `[]` to disable it. A broker image without
block support ignores the setting.

### Operator RBAC: `patch` on Knative services

The operator's ClusterRole and low-privilege Role gain `patch` on
`services.serving.knative.dev` (#605), which the apps operator in this image
uses for metadata-only KService changes ([cloud#18700](https://github.com/unionai/cloud/pull/18700)). Without it an operator on
this image logs a forbidden error on every resync and stops reconciling app
annotations.

## 2026.9.6

`version` and `appVersion` move `2026.9.4` → `2026.9.6`.

### Dataplane images

- uvol mount broker: serves a node-shared chunk cache to task pods as
  `volumes.union.ai/kind=node-cache` ([cloud#18524](https://github.com/unionai/cloud/pull/18524)).
  This is the image half of the chart's `uvolMountBroker.nodeCache` (below): a
  2026.9.4 broker ignores the attribute, so the feature only works from this
  image on.
- Operator: App status conditions are capped so oversized messages no longer
  break the inline status notification ([cloud#18546](https://github.com/unionai/cloud/pull/18546)).
- Operator: fleet pool registries are rendered and the configured image
  endpoints reported in the cluster snapshot ([cloud#18529](https://github.com/unionai/cloud/pull/18529)).

- uvol mount broker: mounts its published channel on first use rather than at
  NodePublish, and gives that mount the pod's own SELinux label
  ([cloud#18583](https://github.com/unionai/cloud/pull/18583)). Without this a
  task pod on an SELinux-enforcing node cannot start: the container runtime
  relabels the CSI target, walks into a premount nothing is serving yet, and
  fails. Union Volumes have been unusable on those nodes since the broker
  shipped in 2026.9.2.
- Propeller webhook: can give a volume-mounting container an SELinux type it is
  allowed to receive the broker's channel descriptor with
  ([flyte#1017](https://github.com/unionai/flyte/pull/1017)). Off unless
  enabled; see the `selinuxTaskPods` section below for what the type grants and
  why it is not on by default.

Image source: [cloud changes since release/2026.9.4](https://github.com/unionai/cloud/compare/release/2026.9.4...release/2026.9.6).
Included submodule changes:
[Flyte v1](https://github.com/unionai/flyte/compare/8b7a3dd29511...273cb0d62544)
— this is where the webhook above comes from;
[Flyte v2](https://github.com/flyteorg/flyte/compare/96825115189e6b51e9be48988adab79bdaef5974...d5ca503f9c0ba375a640c28c31046bee246d506c).

### Knative autoscaler resources

The vendored Knative autoscaler now defaults to `limits: 4000m` CPU / `2000Mi`
memory and `requests: 250m` / `128Mi` (was `1000m` / `1000Mi` and `100m` / `100Mi`),
via `gateway.components.autoscaler.containers.autoscaler.resources`. It runs one
decider per revision, including scaled-to-zero ones; on a dataplane with many
revisions the 1-CPU cap throttled it until the liveness probe killed it in a
loop, and no new Knative revision could become ready. Mirrors cloud#18669.

### SELinux type for volume-mounting task pods (`selinuxTaskPods`)

Off by default. On a node that enforces SELinux — Bottlerocket, so EKS Auto
Mode, and RHCOS/OpenShift — the mount broker passes the task pod a `/dev/fuse`
descriptor from a privileged domain, the kernel refuses a confined container
that descriptor, and the volume client dies on the empty message. Nothing in
the pod can recover it, so Union Volumes cannot be mounted there at all.

Enabling this registers a propeller webhook that gives an SELinux type only to
the containers that mount a broker channel volume, and only in pods carrying
`volumes.union.ai/channel` (set by `flyteplugins-union`'s `allow_volumes()`).
It never overrides a type the pod asked for itself.

Turn it on only where the nodes need it:

```yaml
flytepropellerwebhook:
  webhook:
    webhooks:
      selinuxTaskPods:
        enabled: true
config:
  core:
    webhook:
      selinuxTaskPods:
        enabled: true
```

Read before enabling: the type moves the task container into a subject set
that Bottlerocket's policy allows to write the node's API socket, which the
unprivileged set is explicitly denied. A task pod gets no hostPath and so
cannot reach that socket, but the permission is real and this is a
security-team conversation, not a values change. Pod Security Admission's
*baseline* profile also rejects the resulting pod, and a mutating webhook
cannot exempt itself.

### uvol mount broker: node-shared chunk cache (`uvolMountBroker.nodeCache`) (#597)

On by default (`nodeCache.enabled: true`; set it to `false` to refuse). The
broker mounts `nodeCache.hostPath` from the node and serves a per-namespace subtree of it to task pods that ask for
it (`allow_volumes(shared_node_cache=True)` in flyteplugins-union) as an inline
CSI volume tagged `volumes.union.ai/kind=node-cache`. Pods of one namespace on a
node then share one chunk cache; other namespaces never see it; and — the point
— the task pod carries no hostPath and no privilege: the bind mount is done by
this DaemonSet. A pod that asks on a node without it fails `NodePublish` with
`FailedPrecondition` rather than mounting anything privileged. Put the path on
the node's fastest local disk and size it; each client evicts against its own
budget. Pods of one namespace need not share a uid: the plugin mounts the
shared directory with `--cache-mode 0666`. Verified end to end on dogfood-1
(cloud#18524).

## 2026.9.4

`version` and `appVersion` move `2026.9.3` → `2026.9.4`.

### Dataplane images

- Billing: GPU usage from user sidecars that request GPUs without an
  accelerator type is now reported as billable usage (previously dropped).
  Accelerator labels are aligned with the Flyte SDK ([cloud#18484](https://github.com/unionai/cloud/pull/18484)).
- Operator-side mirrors of the chart's Knative Serving 1.23.0 gateway and
  `KUBERNETES_MIN_VERSION` changes below ([cloud#18409](https://github.com/unionai/cloud/pull/18409),
  [cloud#18486](https://github.com/unionai/cloud/pull/18486)).

Image source: [cloud changes since release/2026.9.3](https://github.com/unionai/cloud/compare/release/2026.9.3...release/2026.9.4).
Included submodule changes: [Flyte v1](https://github.com/unionai/flyte/compare/4011364765dfea33d6431db11afdffef01ab1609...8b7a3dd295114f10cbce4b7d4e7c8b06ca171d29)
and [Flyte v2](https://github.com/flyteorg/flyte/compare/a2aec3f7210f450b35b34b9e924f3cef9f60ee2f...96825115189e6b51e9be48988adab79bdaef5974).

### Vendored Knative Serving gateway 1.16.0 → 1.23.0

The default vendored gateway (`gateway.enabled: true`) moves to Knative Serving
**1.23.0**: serving image digests, the vendored Serving CRDs (`crds/dataplane/`),
and version labels (#588). `gateway.config.features.kubernetes.podspec-volumes-csi`
is now `enabled`, so App serving pods can mount Union Volumes via inline CSI. The
legacy `knative-operator` subchart (`gateway.enabled: false`) is unchanged.

This skips Knative 1.17–1.22 as a direct manifest/CRD replacement; validate on a
canary dataplane before fleet rollout. The 1.23 CRDs are additive supersets of
1.16 (apply via ArgoCD or `kubectl apply --server-side -f crds/dataplane/`). See
`charts/MIGRATION.md`.

The `knative-serving-core` ClusterRole also regains upstream's `*/scale` patch
rule, without which the 1.23 autoscaler cannot scale App revisions to or from
zero (#593).

### Ship the uvol mount broker (Union Volumes on self-managed) (#585)

New `uvolMountBroker` DaemonSet, ConfigMap and cluster-scoped `CSIDriver`
(`volumes.union.ai`), disabled by default — set `uvolMountBroker.enabled: true`
on clusters that want Union Volumes. This is what makes Volumes mountable at
all on a self-managed data plane; without it a task pod requesting one fails
`NodePublish` with `driver volumes.union.ai not found`.

The broker is a CSI node driver that premounts a FUSE channel per pod and hands
the file descriptor to the in-pod client over a unix socket, so **task pods mount
Volumes with no privileges**: no `CAP_SYS_ADMIN`, no `/dev/fuse`, no `hostPath`.
Privilege stays confined to this DaemonSet.

It runs as its own DaemonSet rather than a container in `union-nodeobserver`,
and with `automountServiceAccountToken: false`: it never calls the Kubernetes
API, so it holds no credential a privileged container could be made to misuse.
That also lets it ship where the observer is not deployed, and lets the observer
gate node readiness on it via `nodeobserver.config.criticalDaemonSets` — the
`/readyz` probe reports whether kubelet has actually registered the driver, not
merely that the process is up.

### Remove the FUSE device-plugin DaemonSet (**breaking if you enabled it**)

`fuseDevicePlugin` and its `examples/values-fuse-device-plugin.yaml` overlay are
gone. It advertised the host `/dev/fuse` as the extended resource
`smarter-devices/fuse`, so an unprivileged pod requesting it could perform an
in-pod FUSE mount with `CAP_SYS_ADMIN`. The mount broker above supersedes it for
Union Volumes and needs no capability in the task pod at all.

**If you set `fuseDevicePlugin.enabled: true`,** this upgrade deletes that
DaemonSet and the node stops advertising `smarter-devices/fuse`. Any pod whose
template requests that resource becomes unschedulable — Helm will not warn you,
because the removed key is simply ignored. Check for it before upgrading:

```
kubectl get pods -A -o json | grep -l 'smarter-devices/fuse'
```

Union Volumes do not use that resource, so if the plugin was enabled only for
Volumes there is nothing to migrate — enable `uvolMountBroker` instead.

Operator notes:

- `uvolMountBroker.nodeSelector` defaults to empty (all nodes) deliberately.
  Task pods carry no matching selector of their own, so any node a volume-using
  task can land on and the broker cannot must not exist.
- `uvolMountBroker.kubeletDir` must match the distribution's kubelet root
  (k3s and some managed AMIs relocate it) or CSI registration fails.
- The cpu request is a scheduling-latency knob, not a utilization estimate: the
  broker sits on the task `open()` path. There is deliberately no cpu limit.

### Eager API key bootstrap now enabled by default (#482)

`config.operator.apiKey.enabled` now defaults to `true`. When enabled, the dataplane
operator mints the `EAGER_API_KEY` on the control plane and writes it to the task-pod
secret store so eager/actions (v2) tasks can call back to the control plane. It relies
on the proxy secret manager (`proxy.secretManager.enabled`), which is already on by
default.

> **Selfhosted operators:** under v2 every deployment runs eager/actions workloads, so
> leave this on. The real dependency is on the **control plane**, not the dataplane:
> minting `EAGER_API_KEY` requires a control plane that can produce the credential. If
> your control plane registers OAuth clients on its IdP, no action is needed. If it
> **can't** self-register (common with selfhosted Okta/Entra), you must first seed the
> pre-created OAuth client credentials via the controlplane chart's
> `identity.apiKeyOverrides` (system key `EAGER_API_KEY`) — otherwise the bootstrap
> fails. To opt a dataplane out entirely, set `config.operator.apiKey.enabled: false`.

### Knative Serving Kubernetes min-version gate relaxed (#594)

The vendored Knative Serving 1.23 gateway hard-requires Kubernetes ≥ 1.34 at startup and otherwise
crash-loops. This release sets `KUBERNETES_MIN_VERSION=v1.32.0` on the serving components
(`gateway.components.*.containers.*.env`) to relax that gate so App Serving runs on the current
fleet. Override it per-cluster if you must run lower.

> **Kubernetes support for App Serving:** **1.34 and above is recommended.** **1.32 is the
> minimum** supported for App Serving. Lower versions may work but are **not officially supported**
> for App Serving.

## 2026.9.3

`version` moves `2026.9.1` → `2026.9.3` and `appVersion` moves `2026.9.1` →
`2026.9.3`. Chart version `2026.9.2` was not published; image version `2026.9.2`
was published separately. This release includes the image changes since
`2026.9.1`, including the system-log fix below.

### Billing and tunnels

- Decouple `config.operator.billing.model` from `operator.enableTunnelService`
  (#590). Fresh installs default to `ResourceUsage` regardless of tunnel settings.
  Set the model explicitly to `None` when billing must be disabled, including for
  self-hosted deployments. Usage collection remains independently configurable.
- Connected Helm upgrades preserve the installed billing model unless explicitly
  overridden, including with `--reuse-values` and `--reset-values`. If the installed
  model cannot be read or validated, supply the intended model explicitly.
- Preview preservation with `helm upgrade --dry-run=server`. Offline
  `helm template --is-upgrade` requires an explicit billing model. To deliberately
  reset billing to the install default, set
  `config.operator.billing.model=ResourceUsage` explicitly.

### Dataplane images

- System-log requests using namespace `auto` resolve to the operator proxy's own
  namespace. Explicit namespaces pass through unchanged. This supplies the
  dataplane half of the Settings > Clusters > Logs fix for Fleet and selfmanaged
  installs ([cloud#18400](https://github.com/unionai/cloud/pull/18400)).
- A failed or evicted replica no longer cancels healthy replicas' live log
  streams; unavailable replicas are reported inline
  ([cloud#18335](https://github.com/unionai/cloud/pull/18335)).
- `unionoperator` and `envoy` release images support both `linux/amd64` and
  `linux/arm64`. Image-builder artifacts remain single-architecture
  ([cloud#18396](https://github.com/unionai/cloud/pull/18396)).
- Fast tasks are re-enqueued when their environment finishes initializing
  ([cloud#18362](https://github.com/unionai/cloud/pull/18362)). Leaseworker event
  caching distinguishes resource kinds, keeping same-named resources' events
  separate ([cloud#18378](https://github.com/unionai/cloud/pull/18378)).
- With the GPU fault watcher installed, pod-backed tasks attach structured GPU
  fault details and classify critical hardware faults as system-retryable
  failures. CRD-backed distributed GPU tasks are not covered by this change
  ([cloud#17793](https://github.com/unionai/cloud/pull/17793)).
- The volume mount broker adds channel-health metrics and abort support. A
  channel with unchanged queued requests for five minutes and no client session
  is aborted instead of remaining stuck; `autoAbortAfter: 0` disables that
  behavior. Broker logging now honors `LOG_LEVEL` after configuration is loaded
  ([cloud#18352](https://github.com/unionai/cloud/pull/18352),
  [cloud#18376](https://github.com/unionai/cloud/pull/18376),
  [cloud#18379](https://github.com/unionai/cloud/pull/18379),
  [cloud#18375](https://github.com/unionai/cloud/pull/18375)).
- Operator heartbeat reporting includes additional AWS accelerators and TPUs
  ([cloud#18383](https://github.com/unionai/cloud/pull/18383)).

### Upgrade order

Upgrade the operator proxy on every dataplane served by a control plane before
deploying the control-plane/console change that sends namespace `auto`. The old
proxy treats `auto` as a literal namespace; publishing this chart does not upgrade
existing clusters. Roll back the control plane and console before rolling back
the dataplane ([cloud#18400](https://github.com/unionai/cloud/pull/18400)).

Image source: [cloud changes since release/2026.9.1](https://github.com/unionai/cloud/compare/release/2026.9.1...a60aefc8a9d2d4051576f71c818b239cf221bf4b).
Included submodule changes: [Flyte v1](https://github.com/unionai/flyte/compare/771e792c89aa11b30cbd2dab74c77e170efcecb6...4011364765dfea33d6431db11afdffef01ab1609)
and [Flyte v2](https://github.com/flyteorg/flyte/compare/6390805ff6495b87b2d172c35ccd5e6fab5567a5...a2aec3f7210f450b35b34b9e924f3cef9f60ee2f).

## 2026.9.1

Chart-only release: `version` moves `2026.9.0` → `2026.9.1`; `appVersion` stays
`2026.9.1`, so images are unchanged.

### Fix missing task/app metrics on zero-trust data planes

With `zero_trust.enabled`, this chart runs its own dataproxy, but never gave it the
PromQL query templates it looks up per metric, so the metrics tab failed with
`failed to do get template due to key EXECUTION_METRIC_* not found`. The chart now
ships `dataproxy.taskMetrics` (the `promQuery` templates, including the new GPU health
metrics, plus the DGX `agentQuery` mappings), kept in sync with the controlplane
chart, and renders it into the zero-trust dataproxy config. Non-zero-trust renders are
unchanged. If you worked around this with `config.configOverrides.dataproxy.taskMetrics`,
you can drop that override
([#582](https://github.com/unionai/helm-charts/pull/582)).

## 2026.9.0

`version` moves `2026.8.5` → `2026.9.0` and `appVersion` moves `2026.8.5` →
`2026.9.1`, picking up the new data-plane images plus the chart changes below. **Minor bump**: app serving now
defaults to this chart's vendored Knative gateway. A data plane that already served
apps via the `knative-operator` must run the `knative-migration` Job before/at this
upgrade — see "App serving now defaults to the vendored Knative gateway" below.

### Fix union-operator crash: drop the removed `operator.enabled` config key

An internal Union change removed the `enabled` field from the operator config (the
cluster healthy/ready flag is now derived internally), but this chart still rendered
`operator.enabled` (from `config.operator.enabled`). The operator loads its config in
strict mode, so the now-unknown key is fatal — a recent operator build crash-loops
with `'config.Config' has invalid keys: enabled`. Stop rendering the key and drop the
now-dead `config.operator.enabled` value + README row.

### Apps wildcard TLS secret name is now configurable

The Envoy `apps_https:8443` listener's TLS secret (mounted when
`gateway.publicLoadBalancer.enabled`) is now `gateway.publicLoadBalancer.tlsSecretName`
instead of a hardcoded `dataplane-apps-letsencrypt-tls`. The default is unchanged, so
existing installs are unaffected; a bring-your-own-cert dataplane can now point the
gateway at its own secret without prescribing cert-manager or a specific issuer. The
value is **required (non-empty)** when `publicLoadBalancer.enabled` — the chart fails
fast rather than rendering an Envoy that crash-loops on a missing cert. (TLS termination
at the load balancer, i.e. an empty secret, is not yet supported.)

### Image-builder existence probe now honors the configured registry

Re-enabled the operator reverse-proxy `proxy.imageBuilderConfig` (`authenticationType`
+ `defaultRepository`), which had been commented out. Without it the image existence
probe (`GetImage`) defaulted to the `noop` handler and returned 404 for every image, so
every run rebuilt images that already existed in the registry. This wires only the probe
(the build/push path is configured separately) and is a no-op for envs that don't set
`imageBuilder.authenticationType`. `basicAuth` stays commented (cloud registries use
workload identity).

### App serving now defaults to the vendored Knative gateway

App serving is delivered by this chart's **vendored Knative Serving + Kourier + Envoy
gateway** by default (`gateway.enabled: true`, `knative-operator.enabled: false`),
replacing the legacy `knative-operator` path. With `apps.enabled: true` the vendored
control plane renders and the operator path is off — no extra flags needed
([#520](https://github.com/unionai/helm-charts/pull/520)).

**Migrating from the knative-operator path.** If your data plane already served apps via
the `knative-operator`, its operator-installed `KnativeServing` conflicts with the
vendored install — the `knative-migration` one-shot Job must run **before/at** the
upgrade or it deadlocks:

- **Automated (GitOps) — check your deployment tooling.** Deployments that render this
  chart via GitOps can wire the migration as an ArgoCD **PreSync** hook (a
  `knative-migration` Job supplied through `extraObjects`); where that's in place it runs
  automatically with no manual action.
- **Manual upgrades — run the equivalent steps yourself** (idempotent; the
  `knative-operator` must be healthy first: `kubectl get deploy -n union knative-operator`):
  1. Delete the operator's `KnativeServing` CR so its finalizer tears down what it
     installed: `kubectl delete knativeserving -n union union-operator-serving`.
  2. *(Helm-managed dataplane only)* stamp Helm ownership onto the 12 Knative Serving
     CRDs — else `helm upgrade dataplane` fails with `invalid ownership metadata`: run
     `knative-migration` with `adoption.enabled: true` and
     `adoption.targetRelease`/`targetNamespace` matching your dataplane release.
  3. Delete the operator's two CRDs:
     `kubectl delete crd knativeservings.operator.knative.dev knativeeventings.operator.knative.dev`.

  Verify: `kubectl get knativeserving -n union` → none; both operator CRDs → NotFound.
  Ready-made Job + full detail: `charts/knative-migration/README.md`.

**Reverting to the legacy operator path.** Set `gateway.enabled: false` and
`knative-operator.enabled: true` (keep `apps.enabled` as you like); the chart renders
the knative-operator delivery instead of the vendored gateway.

Other changes:

- Interruptible tasks route to Spot in a NAP-compatible way by default: the GPU
  accelerator node-labels default to the GKE keys, and Spot routing uses a
  toleration rather than a *required* `cloud.google.com/gke-spot` nodeAffinity
  (which blocks NAP / Autopilot scale-up); the required affinities stay opt-in via
  an environment overlay for non-NAP static Spot pools
  ([#564](https://github.com/unionai/helm-charts/pull/564)).
- Public serving gateway: Envoy front proxy + `service-public` and bootstrap
  config for the vendored gateway's external entrypoint
  ([#522](https://github.com/unionai/helm-charts/pull/522)).
- Gateway auth plugin now inherits the control plane's TLS trust. Against a
  self-hosted control plane serving a self-signed intracluster certificate, the
  plugin failed verification (`x509: certificate signed by unknown authority`) and
  crash-looped the gateway, so the data plane never went healthy. New
  `gateway.auth.insecureSkipVerify` (`null` = inherit
  `config.union.connection.insecureSkipVerify`) and `gateway.auth.caFile` for an
  explicit CA bundle. Defaults render byte-identically, so existing installs are
  unaffected ([#571](https://github.com/unionai/helm-charts/pull/571)).
- `flytecopilot` image moves to `cr.flyte.org/flyteorg/flyte-binary-v2:v2.0.45`
  (was `cr.flyte.org/flyteorg/flytecopilot:v1.14.1`), following flyteorg/flyte#7575
  ([#569](https://github.com/unionai/helm-charts/pull/569)).

## 2026.8.5

Chart-only release: `version` moves `2026.8.4` → `2026.8.5`; `appVersion` stays
`2026.8.5`, so images are unchanged.

- `storage.credentialsSecretRef` gains an optional `namespace` field so the
  render-time secret `lookup` can read a fixed, pre-created namespace instead
  of the release namespace — unblocks Omnistrate installs where the release
  namespace is instance-derived and unknowable before the first install.
  Empty/absent `namespace` keeps the exact current behavior
  ([#567](https://github.com/unionai/helm-charts/pull/567)).
- Interruptible node routing: `values.gcp.yaml` now routes `interruptible`
  tasks to Spot nodes by default via the uniform `cloud.google.com/gke-spot`
  label (node selector only — GKE labels Spot nodes but does not taint them),
  matching the Azure default; AWS keeps commented guidance because its Spot
  label is provisioner-specific
  ([#561](https://github.com/unionai/helm-charts/pull/561)).
- Leaseworker / union-operator control-plane connection liveness hardened by
  default: `config.union.connection` sets `unaryRPCTimeout: 30s` and HTTP/2
  keep-alive (`readIdleTimeout: 30s` / `pingTimeout: 10s`), so an idle
  connection half-opened by a load balancer is detected and re-dialed instead
  of silently stalling heartbeats and lease dispatch
  ([#540](https://github.com/unionai/helm-charts/pull/540)).
- `artifact-trigger` added to the `enabled-plugins` list rendered into the
  leaseworker and propeller configmaps. Inventory-accuracy change — core
  plugins currently load unconditionally, and propeller ignores unknown names
  ([#511](https://github.com/unionai/helm-charts/pull/511)).

## 2026.8.4

`version` moves `2026.8.3` → `2026.8.4` and `appVersion` moves `2026.8.3` →
`2026.8.5`, picking up the new data-plane images plus the two chart changes
below ([#552](https://github.com/unionai/helm-charts/pull/552),
[#556](https://github.com/unionai/helm-charts/pull/556)); everything else ships
in the images.

Chart changes:

- Right-size default CPU/memory **requests** for data-plane services
  (`leaseworker`, BuildKit image-builder, operator, connector,
  cluster-resource-sync, node-observer, Kourier). **Limits are unchanged** —
  BuildKit keeps unlimited memory and `leaseworker` keeps its `16Gi` limit (its
  request drops `8Gi`→`512Mi`) — so only the idle reservation shrinks, improving
  packing so the autoscaler consolidates onto fewer nodes. Override
  `<service>.resources.requests.{cpu,memory}` to restore
  ([#552](https://github.com/unionai/helm-charts/pull/552)).
- Every data-plane pod now honors the chart-level **global scheduling** default
  (`.Values.scheduling.*`) — `flyteconnector` and all seven gateway components
  gained `tolerations`/`nodeSelector` fields so they can schedule onto a tainted
  pool. **Task-execution pods** inherit it too via the `task-template` PodTemplate
  (`taskPodTemplate.{nodeSelector,affinity,tolerations}`). Per-service
  `tolerations`/`nodeSelector` **inherit** from the global block (concat / merge,
  service wins); `affinity` overrides. Inert by default
  ([#556](https://github.com/unionai/helm-charts/pull/556)).

Image changes (`2026.8.3` → `2026.8.5`):

- **Apps no longer freeze on "Deploying / Initializing" after an OOM kill or
  crash.** When a container terminates non-zero *after* its revision became
  ready, Knative's sticky `ContainerHealthy` condition leaves the revision
  `Ready=False, reason=ExitCode<N>` while the KService reports only a generic
  `RevisionMissing`, so the operator wrote a substate-less `PENDING` that the
  status updater's anti-churn guard then dropped — the app's status stuck on a
  stale condition with no path to recovery short of a redeploy. The reconciler
  now reads the Revision reason and classifies it: `ExitCode137` (and a literal
  `OOMKilled`) → `OOM_KILLED`, any other `ExitCode<N>` → `CRASH_LOOP`, each with
  a short summary such as `Container exited with code 137 (out of memory)`
  ([unionai/cloud#17871](https://github.com/unionai/cloud/pull/17871)).
- **Kourier stops watching every Secret in the cluster.** The bundled
  `net-kourier` build is bumped to pick up
  [unionai/net-kourier#13](https://github.com/unionai/net-kourier/pull/13),
  cutting the Serving ingress controller's apiserver watch load and cache
  footprint on clusters with many Secrets
  ([unionai/cloud#17870](https://github.com/unionai/cloud/pull/17870)).

## 2026.8.3

`version` moves `2026.8.2` → `2026.8.3` and `appVersion` moves `2026.8.0` →
`2026.8.3`, picking up the new data-plane images.

Image changes (`2026.8.3`):

- Reusable Ray clusters now correctly share one cluster across tasks in a
  `TaskEnvironment` that sets a `pod_template`; previously each task got its
  own cluster ([unionai/cloud#17825](https://github.com/unionai/cloud/pull/17825)).

Chart changes:

- Billing is set to `none` by default for selfhosted deployments
  ([#548](https://github.com/unionai/helm-charts/pull/548)).
- Monitoring: the data-plane overview dashboard is reworked for v2 metrics, a
  v1 overview dashboard is added alongside it, new Karpenter and SLO dashboards
  ship as opt-in ConfigMaps, and a new alerting rule flags unschedulable pods
  ([#529](https://github.com/unionai/helm-charts/pull/529)).

## 2026.8.2

Chart-only release: `version` moves `2026.8.1` → `2026.8.2` while `appVersion`
stays `2026.8.0`, so the data-plane images are unchanged.

- A new opt-in `values.openshift.yaml` overlay configures rootless BuildKit with
  a dedicated service account and SCC, disables host user namespaces, uses
  `/tmp` for task working directories, persists Fluent Bit tail state, disables
  the KnativeServing Helm hook, and provisions Kourier SCC access. BuildKit and
  Kourier can use chart-created or existing SCCs
  ([#516](https://github.com/unionai/helm-charts/pull/516)).
- Leaseworker pod security context, Fluent Bit tail database path, and task/system
  service-account image pull secrets are independently configurable
  ([#514](https://github.com/unionai/helm-charts/pull/514)).
- AWS service-account identity annotations now support a configurable prefix via
  `global.AWS_POD_IDENTITY_ANNOTATION_PREFIX`; the default remains
  `eks.amazonaws.com` ([#513](https://github.com/unionai/helm-charts/pull/513)).

## 2026.8.1

Lockstep `version` bump with the `controlplane` chart (`2026.8.0` -> `2026.8.1`).
No data-plane chart changes in this release.

## 2026.8.0

Chart-only release: `version` moves `2026.7.2` → `2026.8.0` while `appVersion` stays
`2026.7.2`, so the data-plane images are unchanged. This is a **minor** bump rather than
a patch because it removes the legacy executor and retires several globals — see
Migration below.

### App serving: vendored gateway is now the default

App serving is now delivered by this chart's vendored Knative Serving + Kourier +
Envoy gateway (`gateway.enabled: true`), and the `knative-operator` subchart
defaults to `enabled: false`. Fresh installs need no action. An existing data
plane that still runs the `knative-operator` `KnativeServing` CR must migrate off
it before (or as) it adopts this release, or the upgrade deadlocks: the
operator's `KnativeServing` CR and its two CRDs are left behind, and the vendored
gateway's Serving CRDs collide with the operator-installed ones on ownership.

The `knative-operator` subchart is still available for the legacy delivery path
during the transition — set `knative-operator.enabled: true` and
`gateway.enabled: false`.

#### Migrating off the knative-operator subchart

The migration is a one-shot cleanup that, with the operator **still healthy**,
runs three idempotent steps:

1. Delete the `KnativeServing` CR. The operator's finalizer tears down every
   Deployment, Service, ConfigMap, HPA, PDB, ClusterRole/Binding, and
   WebhookConfiguration it installed.
2. (Helm-install paths only) Stamp Helm ownership metadata (`meta.helm.sh/*`
   annotations + `app.kubernetes.io/managed-by=Helm`) onto the 12 Knative
   Serving CRDs the operator installed imperatively, so the data plane release
   can adopt them.
3. Delete the operator's two CRDs (`knativeservings.operator.knative.dev`,
   `knativeeventings.operator.knative.dev`).

Run the steps once, before the upgrade that flips `knative-operator` off.
Re-running on an already-migrated cluster is a no-op. Three ways to run them:

- **Use the `knative-migration` chart** (same repo) — a one-shot Job that runs
  the three steps. It ships **without** hook annotations, so you choose when it
  runs (Helm hook, below, or install it as plain resources and run it yourself).
  See `charts/knative-migration/README.md`.
- **Run the steps manually.** Execute the three `kubectl` steps yourself against
  the target cluster while the operator is healthy.
- **Configure your own Job with Helm hook annotations.** Wire the
  `knative-migration` Job (or your own equivalent) into your release lifecycle
  with Helm hooks so the cleanup runs at upgrade time, e.g.:

  ```yaml
  annotations:
    helm.sh/hook: post-install,post-upgrade
    helm.sh/hook-delete-policy: hook-succeeded,before-hook-creation
    helm.sh/hook-weight: "10"
  ```

### Removed: executor

The legacy executor Deployment has been removed ([#501](https://github.com/unionai/helm-charts/pull/501)),
completing the deprecation announced 2026-06-30.
Leaseworker is the only execution path; the control-plane chart drops the matching queue service in its
own `2026.8.0`.

- `templates/nodeexecutor/` deleted (Deployment/ConfigMap/Service/ServiceAccount)
  along with the `executor.*` helpers and the operator's executor heartbeat entry.
  Stale `config.operator.dependenciesHeartbeat.executor` overlay entries are
  dropped at render time so the operator doesn't heartbeat a nonexistent service.
- The `executor.*` values block is deleted; task log links move to
  `leaseworker.task_logs` (same defaults, same rendered `task_logs.yaml`).
  The deprecated `executor.task_logs` key still wins when an overlay sets it, so
  existing overlays keep their custom log links — migrate them to
  `leaseworker.task_logs`. All other `executor.*` overlay keys (resources,
  scheduling, `idl2Executor`, `raw_config`, …) are now ignored. The aws/gcp
  overlay `executor` blocks and the example files are updated accordingly.
- Monitoring: `union:dp:executor:active_actions` is replaced by
  `union:dp:leaseworker:active_actions`, backed by `leaseworker:active_run_leases`.
  The metrics glossary in `unionai-docs` needs a matching update.

### Configuration changes

- **Data plane overlay cleanup — remove conflicting and redundant defaults** ([#497](https://github.com/unionai/helm-charts/pull/497)). The per-cloud overlays (`values.{aws,gcp,azure}.yaml`) had accumulated settings that either restated a base default, conflicted between clouds (e.g. catalog-cache `use-admin-auth` defaulted `false` in the GCP overlay but `true` in the AWS/Azure overlays for the same kind of data plane), or belonged in the base chart because they are not cloud-specific. Those settings now live as **base `values.yaml` defaults**, and each overlay is reduced to cloud-specific config only (provider, object storage, IAM / Workload-Identity annotations, region + task-log wiring, and the cloud globals a user fills in) with a PURPOSE header documenting that contract.

  **Base `values.yaml` defaults changed:**
  - `secrets.admin.clientId` now derives from `global.AUTH_CLIENT_ID` (was a standalone `dataplane-operator` placeholder), so the single admin client id resolves from one global at every `config.*` site.
  - `storage.enableMultiContainer` now defaults `true` (metadata and fast-registration buckets differ).
  - Monitoring: `kube{ControllerManager,Scheduler,Etcd,Proxy}.enabled` and `defaultRules.rules.*` now default `false` — a data plane cannot scrape the cluster's control-plane components, so these ServiceMonitors / alerting rules would otherwise trip false-positive `TargetDown` alerts.
  - `config.union.auth.enable`, `clusterresourcesync.…auth.enable` (+ `scopes`), and catalog-cache `use-admin-auth` now default **enabled** in base (a data plane authenticates to its control plane out of the box).
  - `ingress` and `ingress-nginx` defaults now live in base (both `enabled: false`, with the class / Service / host defaults ready to switch on).
  - `secrets.admin.create` stays `true`; `controlplaneNamespace` stays `""`; `serving.auth.enabled` and `dcgm-exporter.enabled` keep their base values — the overlays no longer restate them.
  - The fluentbit `ServiceAccount` name defaults to `union-system`.
  - Billing is controlled by `config.operator.billing.model` (base default `ResourceUsage`); the inert `config.operator.billableUsageCollector.enabled` key is removed.
  - Removed dead base keys: `prometheus.prometheusOperator` (targets a key the community prometheus chart doesn't have) and empty `flytepropeller` stubs.

  **Overlay (`values.{aws,gcp,azure}.yaml`) defaults removed:** the admin `clientId` restatements; the monitoring + `enableMultiContainer` defaults; `config.union.auth.enable`, `clusterresourcesync.…auth`, and catalog-cache `use-admin-auth` (the cross-cloud conflict above); `secrets.admin`; `serving.auth.enabled`; `dcgm-exporter.enabled` (the overlays keep only their cloud-specific node affinity); `controlplaneNamespace`; `ingress` / `ingress-nginx` enablement; the task-pod `_U_EP_OVERRIDE` / `_U_INSECURE` `default-env-vars` (the leaseworker and executor already inject these from `config.union.connection`); and the dead `billableUsageCollector` / `singleTenantOrgID` keys.

- **Control-plane host: one global instead of four** ([#499](https://github.com/unionai/helm-charts/pull/499)). The DP→CP destination is now a single host global, `global.CONTROLPLANE_HOST` (moved to the top of the globals — it's the first thing to configure). Everything derives from it: the gRPC endpoint and the app-callback URL. Removed:
  - **`global.CONTROLPLANE_GRPC_ENDPOINT`** — `dataplane.cp.endpoint` derives `dns:///<host>` from `CONTROLPLANE_HOST`. The `:443` port is omitted; grpc-go's DNS resolver and Connect/HTTPS both default to 443.
  - **`global.QUEUE_GRPC_ENDPOINT`** and the **`dataplane.cp.queueEndpoint`** helper — the task-pod endpoint is injected by the leaseworker/executor from `config.union.connection`; there is no separate queue global. Authless / direct-service routing (skip nginx + OAuth, dial the in-cluster Service on `:80`) is configured explicitly via `config.union.auth` + `config.union.connection`, documented in the new **`examples/values.authless.yaml`**.
  - **`global.UNION_CONTROL_PLANE_HOST`** and the top-level **`.Values.host`** are now **DEPRECATED** — both are still honored as fallbacks (precedence `CONTROLPLANE_HOST` > `.Values.host` > `UNION_CONTROL_PLANE_HOST`) but should be migrated to `CONTROLPLANE_HOST`; they will be removed in a future release. `.Values.host` is the pre-globals top-level knob; no terraform-generated env sets it. The intracluster examples are simplified to just set `CONTROLPLANE_HOST`.

### Fully qualified image repository paths

([#509](https://github.com/unionai/helm-charts/pull/509), FAB-438.)
Every image the chart renders now spells out its registry host. An unqualified
repository (`bitnami/kubectl`) resolves against the implicit `docker.io/`
default — and one with no slash at all (`busybox`) against `docker.io/library/`.
Clusters that run an allowed-registry admission policy, or that cannot reach
Docker Hub, reject those pulls with `ErrImagePull`.

- **`image.kubectl`** — now `docker.io/alpine/k8s:1.32.3`, was `bitnami/kubectl:latest`.
  Two changes in one: the registry host is explicit, and the image moves off
  `bitnami/kubectl`, from which upstream has pruned every version tag — only
  `latest` remains, so it could not be pinned. `alpine/k8s` is what
  `flytepropellerwebhook.legacyWebhookCleanup` already used, so both Helm hooks
  now share one image. Override as usual if you mirror internally.
- **`flytepropellerwebhook.legacyWebhookCleanup.image.repository`** — now
  `docker.io/alpine/k8s`.
- **`fluentbit.testFramework.image.repository`** — new override, pinning the
  subchart's bare `busybox` default to `docker.io/library/busybox`. Rendered
  only by `helm test`. The `library/` namespace is spelled out because that is
  where official images actually live on Docker Hub; a bare `busybox` relies on
  the client to infer it.

A `make check-image-paths` gate (wired into `make test` and the `image-paths` CI
job) now fails the build on any unqualified reference, in chart values or in
rendered subchart output.

### New / improved

- **`apps.enabled` toggle for app serving components** ([#506](https://github.com/unionai/helm-charts/pull/506)).
  `apps.enabled` supersedes `serving.enabled`; a single helper resolves both with
  precedence `apps.enabled` > `serving.enabled` > `true`. Under zero trust,
  `apps.enabled: false` now also drops the vendored knative components (activator,
  autoscaler, …), which `serving.enabled: false` left rendered. `serving.enabled`
  keeps working and renders a deprecation notice at the top of the operator ConfigMap
  only when explicitly set. **No rendered-output change at default values** — migrate
  overlays at your convenience.
- **Configurable kubectl image for the Helm hook Jobs** ([#467](https://github.com/unionai/helm-charts/pull/467)).
  The pre-upgrade and pre-delete hook jobs now honor `image.kubectl` (repository, tag,
  pull policy, imagePullSecrets) instead of hardcoding the image — required for
  air-gapped clusters that mirror images internally.
- **`taskPodTemplate.workingDir`** ([#468](https://github.com/unionai/helm-charts/pull/468)).
  Sets the working directory for task pods (e.g. `/tmp`, for read-only-root-filesystem
  images) directly, instead of overriding the whole pod template to change one field.
- **Documented the embedded-secret init container image override** ([#507](https://github.com/unionai/helm-charts/pull/507)).
  A commented example under `config.core.webhook.embeddedSecretManagerConfig` shows how
  to override `fileMountInitContainer.image`, whose upstream default
  (`public.ecr.aws/docker/library/busybox:latest`) air-gapped clusters cannot reach.
  Comment-only; no rendered-output change.

### Migration / action required

- **Behavior-preserving where a deployment already sets the value.** The removed overlay keys now come from base `values.yaml` defaults. If you relied on an overlay-set value that differs from the new base default, set it in your environment values instead. The one cross-cloud behavior change is catalog-cache `use-admin-auth`, which is now consistently enabled (previously `false` in the GCP overlay).
- **fluentbit `ServiceAccount` renamed** to `union-system` (from `fluentbit-system`). No action unless you bound external policy (e.g. a cloud IAM trust) to the old ServiceAccount name.
- **Regenerate before adopting if your env still sets the retired CP-host globals.** An environment whose generated `values.yaml` still contains `global.CONTROLPLANE_GRPC_ENDPOINT` / `global.QUEUE_GRPC_ENDPOINT`, or a task-pod `default-env-vars` `_U_EP_OVERRIDE: "{{ include \`dataplane.cp.queueEndpoint\` . }}"`, must be regenerated (terraform apply) before moving to this chart — the `queueEndpoint` helper is removed, so the stale `include` fails to render. The retired globals are inert if set; drop them. Authless deployments move to `config.union.auth`/`config.union.connection` per `examples/values.authless.yaml`.

## 2026.7.2

Bumps `version` + `appVersion` to `2026.7.2`. `appVersion` moves from `2026.7.0` to
`2026.7.2`, so this release points at new data-plane (operator / executor / propeller /
dataproxy) images (notes below are the diff against the last stable release, `2026.7.1`,
whose `appVersion` was still `2026.7.0`).

### Configuration changes (helm-charts)

- **AWS storage overlay migrated to the stow backend** ([#493](https://github.com/unionai/helm-charts/pull/493)) — **fixes an executor crashloop**. The `provider: aws` branch of `_storage.tpl` emitted the legacy `type: s3` native connection block. flytestdlib's multi-scheme DataStore refactor ([flyteorg/flyte#7555](https://github.com/flyteorg/flyte/pull/7555)) routes every storage `Type` through stow and dropped the `type: s3` shorthand, so a `type: s3` config with no `stow.kind` panics `unsupported stow.kind []` at executor startup. AWS was the last provider not on stow (`gcs`/`azure`/`compat` already were). Now emits `type: stow` + `stow.kind: s3` driven by `authType` (IRSA and `accesskey` both render correctly). **AWS data planes should adopt this chart in lockstep with the `2026.7.2` executor image.**
- **Corrected Azure/GCP overlay defaults** ([#490](https://github.com/unionai/helm-charts/pull/490)):
  - *Namespace mapping (Azure + GCP).* GKE Workload Identity and Azure federated credentials have no wildcard subject support, so task namespaces must be a bounded set. The overlays pin `namespace_mapping.template` to `{{ domain }}`. On Azure this was previously nested under a `namespace_config` key the propeller ConfigMap never reads, so it was silently ignored and Azure fell through to the unbounded `{{project}}-{{domain}}` default. Moved to the correct top-level `namespace_mapping` key, gated on `not singleNamespace`.
  - *Azure operator secret backend.* The Azure overlay routed the operator's secret manager to Key Vault, but the flyte pod webhook reads the embedded K8s secret. Azure now defaults to the embedded K8s secret manager, matching AWS/GCP.
- **Single-namespace mapping pinned to the release namespace** ([#496](https://github.com/unionai/helm-charts/pull/496)) — **fixes task pods forbidden in single-namespace mode.** Under `low_privilege` / `namespaces.enabled: false` the `union-system` ServiceAccount has namespace-scoped RBAC, so task pods must land in the release namespace. The `nodeexecutor` ConfigMap emitted `namespace_mapping` twice when both `low_privilege` and a `namespace_mapping.template` were set — YAML last-key-wins made `{{ domain }}` win, so executor-routed task pods were created in the domain namespace and failed `pods is forbidden … in the namespace <domain>` (the operator had the same class of bug). A shared `dataplane.namespaceTemplate` helper is now the single source of truth for executor, leaseworker, and operator; under singleNamespace the executor overwrites `namespace_mapping` so the RBAC constraint always wins. Also removes the unused `config.namespace_config` / `config.namespace_mapping` keys, consolidating onto the canonical top-level `namespace_mapping`.
- **Eager API key minted per cluster** ([#486](https://github.com/unionai/helm-charts/pull/486)) — the dataplane now includes its cluster name when minting the eager API key, the chart half of per-data-plane operator + eager OAuth clients. Pairs with the control-plane `apiKeyOverrides` list ([controlplane #491](https://github.com/unionai/helm-charts/pull/491)) and requires the `2026.7.2` images.

### Platform (data-plane images — `appVersion 2026.7.2`)

The `appVersion` bump carries the data-plane images the chart changes above depend on:

- **Stow storage backend.** The executor routes all object storage through the stow backend ([flyteorg/flyte#7555](https://github.com/flyteorg/flyte/pull/7555)); a `type: s3` config with no `stow.kind` panics `unsupported stow.kind []` at startup, which is why the AWS overlay now emits `type: stow` + `stow.kind: s3` ([#493](https://github.com/unionai/helm-charts/pull/493)). Bump chart + image together.
- **Per-cluster eager API key.** The operator mints the eager API key using the data plane's cluster name ([#486](https://github.com/unionai/helm-charts/pull/486)), matching the control-plane per-cluster `apiKeyOverrides` entries.

Otherwise the `2026.7.2` tag is a routine data-plane image roll (bug fixes and improvements); nothing else in this chart release depends on it.

### Migration / action required

- **AWS data planes: adopt in lockstep with the executor image** ([#493](https://github.com/unionai/helm-charts/pull/493)). Once the executor rolls to a `2026.7.2` image (post-flyte#7555), an older chart still emitting `type: s3` crashloops the executor. Bump chart + image together. No action for GCP/Azure/OCI.
- **Per-cluster eager API key** ([#486](https://github.com/unionai/helm-charts/pull/486)) is coupled to the control-plane `apiKeyOverrides` list shape ([#491](https://github.com/unionai/helm-charts/pull/491)) and the `2026.7.2` images — bump control plane and data plane together.
- **Azure namespace mapping** ([#490](https://github.com/unionai/helm-charts/pull/490)): if you previously worked around the ignored `namespace_config` key with a manual override, drop it — the overlay now sets `namespace_mapping` correctly under multi-namespace (`low_privilege=false`) mode.
- **Namespace-mapping key consolidation** ([#496](https://github.com/unionai/helm-charts/pull/496)): the removed `config.namespace_config` / `config.namespace_mapping` keys were never generated by Terraform (only test fixtures used them); if you set them by hand, move to the top-level `namespace_mapping`. Behavior-preserving for multi-namespace deployments; single-namespace deployments now correctly place task pods in the release namespace.

## 2026.7.1

Chart-only patch release on top of `2026.7.0`; `appVersion` stayed `2026.7.0`. Highlights: zero-trust mode GA for BYOC data planes with a ready-to-use `examples/values.zero-trust.yaml` overlay; single canonical `operator.enableTunnelService` toggle; consolidated control-plane host resolution (fails fast if unset); chart-managed PriorityClasses for leaseworker/flytepropeller. See [PR #483](https://github.com/unionai/helm-charts/pull/483).

## 2026.7.0

First stable `2026.7.0`; `version` + `appVersion` bumped to `2026.7.0`. Highlights: dataplane self-registration — each data plane reports a bare `host` + TLS posture in `Status.connection_config` on every heartbeat so the control plane can route to it directly (opt-in via `updateStatus.connectionConfig.enabled`); billing defaults to v2 usage-based collection. See [PR #472](https://github.com/unionai/helm-charts/pull/472).

## 2026.6.9

### Changes

- Zero trust metrics push (#447) (5e59a4d)
- Selfmanaged controlplane: apiKeyOverrides, dataproxy connection host, operator eager-key toggle (#455) (8bd680d)

## 2026.6.7

### Changes

- Release/2026.6.7 (#451) (d472cd8)
- fix(dataplane): avoid emitting bare `{}` for empty custom storage config (#450) (bece749)
- Enable custom storage provider to include credentials from secret (#449) (eab4240)
- feat(dataplane): add opt-in FUSE device-plugin DaemonSet (#443) (1ca2c1a)
- feat(dataplane/serving): enable knative containerspec-addcapabilities (#448) (bcffc59)
- Fix/aks fluentbit (#442) (a1c3054)
- FAB-395: ci: add dataplane integration test on k3d with RustFS (#429) (82eca90)

## 2026.6.6

> **No chart-template or values changes.** This release advances the bundled `unionoperator` image tag and otherwise carries only the standard chart label / `helm.sh/chart` bumps.

### Highlights

- **Bundled `unionoperator` image tag advances `2026.6.3 → 2026.6.6`** (chart `appVersion` follows). Server-side, the operator gains support for offloaded trigger inputs; nothing to configure on the chart side.
- **Releases `2026.6.4` and `2026.6.5` were skipped** in the publish sequence — going straight from `2026.6.3` to `2026.6.6` is intentional.

### Helm chart changes (since `dataplane-2026.6.3`)

- Chart `version` + `appVersion` bumped to `2026.6.6`. No template, helper, or values changes.
- Snapshot fixtures regenerated. The only deltas are the `helm.sh/chart` / `app.kubernetes.io/version` labels and the `unionoperator` image tag.

### Image changes (appVersion `2026.6.3` → `2026.6.6`)

- `public.ecr.aws/p0i0a9q8/unionoperator:2026.6.3` → `:2026.6.6` across every appVersion-tied dataplane workload (leaseworker, executor, operator-proxy, build-image, etc.).

### Migration notes

No migrations required. Routine `helm upgrade` from `dataplane-2026.6.3` carries no values changes.

## 2026.6.3

### Highlights

- **Knative serving pre-delete hook removed (potentially breaking on un-migrated installs).** `templates/serving/pre-delete-hook.yaml` is deleted — its orderly-uninstall responsibility is now owned by the `knative-migration` chart. Customers who already adopted `knative-migration` see no change; customers still on the bundled hook should adopt `knative-migration` before `helm uninstall` to avoid leaving Knative serving objects behind. See **Migration notes**.
- **Two unused leaseworker config values removed.** Dead values dropped from `charts/dataplane/values.yaml`; matching plumbing on the controlplane side ships in the `controlplane-2026.6.3` Actions/Leasor work.
- **Bundled `unionoperator` image tag advances `2026.6.2 → 2026.6.3`** (chart `appVersion` follows). Standard monthly release-train bump.

### Helm chart changes (since `dataplane-2026.6.2`)

- Chart `version` + `appVersion` bumped to `2026.6.3`.
- Deleted `templates/serving/pre-delete-hook.yaml` (~60 lines); responsibility moves to the `knative-migration` chart.
- Snapshot fixtures regenerated (~63 lines removed per dataplane snapshot — the bytes of the deleted hook resource).
- `charts/dataplane/values.yaml`: two unused leaseworker config values removed; 4 small net additions for the new run-service options threaded through from controlplane (no default behaviour change on the dataplane side).

### Image changes (appVersion `2026.6.2` → `2026.6.3`)

- `public.ecr.aws/p0i0a9q8/unionoperator:2026.6.2` → `:2026.6.3` across every appVersion-tied dataplane workload (leaseworker, executor, operator-proxy, build-image, etc.).

### Migration notes

- **Adopt `knative-migration` before uninstall.** With the pre-delete hook gone, `helm uninstall <dataplane-release>` no longer cleans up Knative serving objects on its own. If you've been relying on the bundled hook, switch to the `knative-migration` chart (same repo) for orderly Knative lifecycle before the next uninstall.
- **No action required for ongoing upgrades.** Fresh installs and routine `helm upgrade`s are unaffected.

## 2026.6.2

### Highlights

- **DP→CP TLS defaults flipped to TLS-on across FIVE consumer paths (potentially breaking for self-signed envs).** Pre-6.2, the `values.aws.yaml` / `values.gcp.yaml` overlays each carried duplicate connection blocks that re-declared the consumer with TLS-skip enabled. As of 6.2 those overlay blocks are gone — every consumer falls through to the base `values.yaml`, which defaults to TLS-on. The five paths, with their **exact** bool-key spellings (three different schemas — they are NOT interchangeable):

  | Path | Bool key(s) — exact spelling | Pre-6.2 effective | Post-6.2 default |
  |---|---|---|---|
  | `clusterresourcesync.config.union.connection` | `insecureSkipVerify` *(camelCase)* | `true` *(overlay)* | `false` *(base)* |
  | `config.admin.admin` | `insecure`, `insecureSkipVerify` *(camelCase)* | `insecure: true` *(overlay)* | `insecure: false`, `insecureSkipVerify: false` |
  | `config.catalog.catalog-cache` | `insecure`, **`insecure-skip-verify`** *(hyphenated — different schema!)* | `insecure: true` *(overlay)* | `insecure: false`, `insecure-skip-verify: false` |
  | `config.union.connection` | `insecureSkipVerify` *(camelCase)* | `true` *(overlay)* | `false` *(base)* |
  | `config.k8s.plugins.k8s.default-env-vars` (task pods) | env-var pair `_U_INSECURE`, `_U_INSECURE_SKIP_VERIFY` | `_U_INSECURE: true` *(overlay)* | `_U_INSECURE: false` *(overlay rewritten)* |

  Default host expression for all five now resolves through the new `dataplane.cp.endpoint` / `dataplane.cp.queueEndpoint` helpers to `dns:///<CONTROLPLANE_HOST>:443` (TLS-terminating nginx port). See **Migration notes** for the exact opt-back snippet for self-signed CP certs.

- **Storage credentials from a Kubernetes Secret.** New `storage.credentialsSecretRef.name` value lets you mount AWS-S3-compatible access/secret keys from a pre-existing Secret instead of putting them in plaintext values. No-op if you keep credentials inline.

- **Opt-in Zero Trust overlay.** A new `values.zero-trust.yaml` overlay enables Zero Trust networking for the dataplane in one layer.

- **`knative-operator` subchart now sourced from the public Helm repo** (`https://unionai.github.io/helm-charts`, pinned to `2026.6.0`). The temporary `file://../knative-operator` pin is removed, and Knative CRDs are bundled directly under `charts/dataplane/crds/` so a default `helm install` (no `--skip-crds`) installs them automatically — fixes the prior `KnativeServing` "resource mapping not found" failure on fresh installs.

### Helm chart changes (since `dataplane-2026.6.1`)

- Chart `version` + `appVersion` bumped to `2026.6.2`.
- `dependencies.knative-operator.repository` switched from `file://../knative-operator` to `https://unionai.github.io/helm-charts`; pinned to `2026.6.0`.
- 13 Knative CRDs bundled under `charts/dataplane/crds/` (Helm 3 `crds/` auto-install path). Byte-identical to the vendored mirror at `crds/knative-operator/` used by the `--skip-crds` server-side-apply path.
- New `templates/_connection.tpl` helper (`dataplane.cp.host`, `dataplane.cp.endpoint`, `dataplane.cp.queueEndpoint`) — collapses the previously-duplicated `dns:///{{ tpl .Values.host . }}` host expression into a single helper and coalesces a new `global.CONTROLPLANE_HOST` with the legacy `Values.host` for backwards compatibility. The bool TLS fields are NOT folded into a helper — bool YAML coercion through helm template strings is fragile across the three different Go config schemas (see Highlights), so each consumer writes the bool literal inline.
- Base `values.yaml` — explicit TLS-on at each consumer:
    - `clusterresourcesync.config.union.connection.insecureSkipVerify: false` *(was commented out)*
    - `config.admin.admin.insecure: false`, `config.admin.admin.insecureSkipVerify: false`
    - `config.catalog.catalog-cache.insecure: false`, `config.catalog.catalog-cache.insecure-skip-verify: false` *(hyphenated)*
    - `config.union.connection.insecureSkipVerify: false` *(was commented out)*
- `values.aws.yaml`, `values.gcp.yaml`:
    - Dropped redundant `config.admin.admin.{endpoint,insecure}` block.
    - Dropped redundant `config.catalog.catalog-cache.{type,cache-endpoint,endpoint,insecure}` block.
    - Dropped redundant `config.union.connection.{host,insecureSkipVerify}` block.
    - Dropped redundant `clusterresourcesync.config.union.connection.{host,insecureSkipVerify}` block.
    - Cloud overlays now carry only the cloud-specific bits (auth client id, catalog `use-admin-auth: false`, task-pod env vars).
    - Task-pod env vars rewritten: `_U_EP_OVERRIDE` now uses the `dataplane.cp.queueEndpoint` helper; `_U_INSECURE: false` (was `true`); `_U_INSECURE_SKIP_VERIFY: false` (unchanged).
- New `values.zero-trust.yaml` overlay for opt-in Zero Trust networking.
- New `storage.credentialsSecretRef.name` value; storage helpers wire it through to the operator and execution paths (build-image, reusable containers covered).
- Configurable webhook headless template revived (now that the matching cloud-side support has landed).
- Reverted the in-flight `proxy.smConfig.webhookHostTemplate` default from 6.1 (`#420` → `#421`).

### Images to vendor (delta vs `dataplane-2026.6.1`)

Two image-surface changes for vendoring customers:

**1. `knative-operator` subchart moved from a local bundled copy to the public Helm repo.**

| Was | Now |
|---|---|
| `repository: file://../knative-operator`, `version: 2026.4.6` | `repository: https://unionai.github.io/helm-charts`, `version: 2026.6.0` |

The operator image + its `kube-rbac-proxy` sidecar are now pulled per the upstream subchart's `values.yaml`. After upgrade, re-resolve the subchart's image set:

```bash
helm dependency update charts/dataplane
helm template charts/dataplane | grep -E '^\s+image:' | sort -u
```

**2. Six Knative-serving images are now pinned by digest directly in dataplane templates.**

Previously these were rendered by the operator at reconcile time off a `KnativeServing` CR — they were running in your cluster but not part of the chart's declared image surface. As of 6.2 they're baked into `templates/gateway/*.yaml` with explicit digests. Vendoring customers who scan the chart for image refs (rather than scraping live clusters) should add all six to the mirror set:

| Component | Image (digest-pinned) |
|---|---|
| activator | `gcr.io/knative-releases/knative.dev/serving/cmd/activator@sha256:24c19cbee078925b91cd2e85082b581d53b218b410c083b1005dc06dc549b1d3` |
| autoscaler | `gcr.io/knative-releases/knative.dev/serving/cmd/autoscaler@sha256:5e9236452d89363957d4e7e249d57740a8fcd946aed23f8518d94962bf440250` |
| autoscaler-hpa | `gcr.io/knative-releases/knative.dev/serving/cmd/autoscaler-hpa@sha256:64166849fc5fd9b03ab2c1ebca72e70b826cf30e731b1fa3cdf725cdd30d6210` |
| controller | `gcr.io/knative-releases/knative.dev/serving/cmd/controller@sha256:5fb22b052e6bc98a1a6bbb68c0282ddb50744702acee6d83110302bc990666e9` |
| webhook | `gcr.io/knative-releases/knative.dev/serving/cmd/webhook@sha256:0fb5a4245aa4737d443658754464cd0a076de959fe14623fb9e9d31318ccce24` |
| queue (sidecar — referenced in `configmap-deployment.yaml` and `misc.yaml`) | `gcr.io/knative-releases/knative.dev/serving/cmd/queue@sha256:c61042001b1f21c5d06bdee9b42b5e4524e4370e09d4f46347226f06db29ba0f` |

Mirror by exact digest — the chart references them by digest, not tag, so a tag-only mirror is not sufficient.

The `unionoperator`, `envoy`, and other first-party templated images (`flytecopilot`, `kube-state-metrics`, sidecar helpers) are unchanged in this release apart from the `appVersion` retag to `:2026.6.2`.

### Migration notes

#### TLS-mode flip is the load-bearing change

If your dataplane connects to a control plane over a **publicly-trusted CA cert** (every Union-managed deployment, and any selfmanaged deployment behind ingress fronted by cert-manager / Let's Encrypt / a real CA), no action is needed — the new TLS-on defaults match what the connection actually needs.

If your control plane terminates with a **self-signed cert** (typical for self-hosted environments before the cert-manager / external-CA step), you need to opt back into TLS-skip at the env-overlay layer. Symptom of missing this:

```
rpc error: code = Unavailable desc = connection error: desc =
"error reading server preface: ... x509: certificate signed by unknown authority"
```

**Watch the three field-name dialects.** If you mass-find-and-replace one spelling across your values file, exactly one consumer will silently not honour it. Use the snippet below verbatim:

```yaml
# Opt back into TLS-skip on every DP→CP consumer.
# Use only with self-signed CP certs the dataplane pods cannot trust;
# leave at defaults (false) when CP is fronted by a publicly-trusted CA.

# 1. ClusterResourceSync → CP
clusterresourcesync:
  config:
    union:
      connection:
        insecureSkipVerify: true        # camelCase

# 2. Flyteadmin client
# 3. Catalog client (catalog-cache)
# 4. Union services client
config:
  admin:
    admin:
      # insecure: true                  # uncomment only if dropping TLS entirely (plaintext)
      insecureSkipVerify: true          # camelCase

  catalog:
    catalog-cache:
      # insecure: true                  # uncomment only if dropping TLS entirely
      insecure-skip-verify: true        # HYPHENATED — cacheservice schema, NOT camelCase

  union:
    connection:
      insecureSkipVerify: true          # camelCase

  # 5. Task-pod env vars (queue endpoint from inside user pods)
  k8s:
    plugins:
      k8s:
        default-env-vars:
          # _U_INSECURE drops TLS entirely; _U_INSECURE_SKIP_VERIFY keeps TLS but skips cert validation.
          # For a self-signed CP cert behind nginx:443 you want the second, not the first.
          - _U_INSECURE: false                # set true only if the queue endpoint is plaintext HTTP/h2c
          - _U_INSECURE_SKIP_VERIFY: true     # TLS on, cert validation off — matches the other 4 consumers
```

Two things worth being explicit about:

- **`insecure` vs `insecureSkipVerify` are different knobs.** `insecure: true` drops TLS entirely (plaintext gRPC/HTTP). `insecureSkipVerify: true` keeps TLS but accepts any presented cert. For a self-signed CP cert behind nginx-on-443 you want the latter — flipping `insecure: true` will produce `http2: server sent GOAWAY and closed the connection` against a TLS port.
- **Task pods speak a separate dialect** (`_U_INSECURE` / `_U_INSECURE_SKIP_VERIFY` env vars), because the SDK reads env, not the helm config schema. These two are still set in the cloud overlays — they did NOT move to base. Override at the env-overlay layer the same way the cloud overlays do.

Selfmanaged Terraform-driven envs pick this up automatically via the companion cloud-side change; hand-rolled overlays need to set the snippet above explicitly.

#### Knative install path

Fresh installs are now the default `helm install` (CRDs in `charts/dataplane/crds/`). The documented production path stays `helm install --skip-crds` + `kubectl apply --server-side -f crds/knative-operator/` (avoids the 256 KiB `last-applied-configuration` annotation overflow and is forward-compatible with Helm 4). No action required on upgrades — Helm's `crds/` directory is install-only.

#### Storage credentials

No migration required. Keep credentials inline as `storage.accessKey` / `storage.secretKey` if you prefer, or move them to a Secret and set `storage.credentialsSecretRef.name`.

#### Zero Trust

Opt-in. Include `values.zero-trust.yaml` in your overlay set if you want it.

## 2026.6.1

> Chart-only release: `appVersion` stays at `2026.6.0`. No image changes — see `dataplane-2026.6.0` for the image notes.

### Highlights

- **Per-cloud overlay consolidation (potentially breaking for external consumers).** The `values.{aws,gcp}.selfhosted-intracluster.yaml` overlays are **deleted**; their contents become the canonical `values.{aws,gcp}.yaml`. One canonical overlay per cloud now serves every topology — topology is decided by env-layer Service annotations and DNS, not by chart values. See **Migration notes** and `charts/MIGRATION.md`.
- **DP→CP endpoint variables collapsed into a single canonical `CONTROLPLANE_HOST`.** Existing env overlays that set the legacy names (`CONTROLPLANE_INTRA_CLUSTER_HOST`, `QUEUE_SERVICE_HOST`, `FLYTEADMIN_ENDPOINT`, `CACHESERVICE_ENDPOINT`) keep working unchanged via `default`-based fallback.
- **FlyteWorkflow CRD is now bundled in the chart's `crds/`** so `helm install` auto-applies it, while a byte-identical mirror at `crds/flyte-v1/` stays available for the server-side-apply / ArgoCD install path.

### Helm chart changes (since `dataplane-2026.6.0`)

- Chart `version` bumped to `2026.6.1`; `appVersion` unchanged (`2026.6.0`) — this is a chart-only release.
- Deleted `values.aws.selfhosted-intracluster.yaml` / `values.gcp.selfhosted-intracluster.yaml`; canonical `values.{aws,gcp}.yaml` now carry the (mode-agnostic) intracluster content. Pre-consolidation contents preserved at `examples/values.{aws,gcp}.legacy.yaml`; intracluster overrides at `examples/values.{aws,gcp}.intracluster.yaml`.
- Introduced `global.CONTROLPLANE_HOST`; the four legacy DP→CP endpoint vars fall through to it.
- FlyteWorkflow CRD bundled at `charts/dataplane/crds/crd-flyteworkflows.yaml` (Helm 3 `crds/` auto-install) and mirrored byte-for-byte to `crds/flyte-v1/` (CI-gated). The deprecated `charts/dataplane-crds/` path is unchanged.
- Fixed a permanent ArgoCD **OutOfSync** on the FlyteWorkflow CRD by dropping a trailing empty `properties:` key that Kubernetes strips server-side at admission.
- Added `metrics-manifest.yaml` + `make generate-metrics-manifest` to track metric/dashboard/rule changes in PR diffs (tooling only — no runtime change).

### Migration notes

**Read `charts/MIGRATION.md` for the full story.** Summary:

- **If you fetch `values.{cloud}.selfhosted-intracluster.yaml` over HTTP**: that filename now returns 404. Switch to canonical `values.{cloud}.yaml` and layer `examples/values.{cloud}.intracluster.yaml` on top for intra-cluster routing.
- **Legacy host variables still work** via `{{ default <canonical> <legacy> }}` fallback. Move to `CONTROLPLANE_HOST` when convenient.

**FlyteWorkflow CRD install path.** Two equally-supported options:

- **Recommended (selfhosted / intra-cluster):** `helm install … --skip-crds` and apply the CRD yourself — `kubectl apply --server-side -f crds/flyte-v1/` (or point ArgoCD at `crds/flyte-v1/`). Full lifecycle is owned by whoever runs the apply.
- **One-shot:** `helm install …` (no `--skip-crds`) installs the bundled CRD on first install. Note Helm's `crds/` directory is **install-only** — `helm upgrade` will never modify the CRD.

The OutOfSync fix is automatic; no action required beyond re-syncing once.

## 2026.6.0

### Highlights

- **Billing / usage collection now works in low-privilege mode.** A new `config.operator.cloudProvider` value lets you set the cluster's cloud provider explicitly (used for GPU accelerator labelling and usage attribution) instead of relying on node-label auto-detection, which is unavailable when the operator runs with reduced RBAC.

### Helm chart changes (since `dataplane-2026.5.9`)

- Chart version + `appVersion` bumped to `2026.6.0`.
- New `config.operator.cloudProvider` value (defaults to the top-level `provider`). Selects the GPU accelerator node label for usage attribution and tags billable usage. When empty and the operator is **not** in low-privilege mode, it still falls back to detecting the provider from node labels.

### Image changes (appVersion `2026.5.9` → `2026.6.0`)

- Operator `kube-rbac-proxy` sidecar now pulls the public `quay.io/brancz/kube-rbac-proxy` image. If you mirror images into a private registry, add this repository to your mirror set.

### Migration notes

No dataplane-specific migrations required for this release.

Low-privilege deployments pick up usage collection automatically. If your cluster's provider can't be inferred (e.g. you run with reduced RBAC), set `config.operator.cloudProvider` to `aws`, `gcp`, `azure`, `oci`, or `metal`.

_Pre-releases (2026.6.10-alpha.*) are omitted; 2026.6.10 shipped as 2026.7.0._
