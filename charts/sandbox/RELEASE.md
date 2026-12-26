# sandbox — Release Notes

## 2026.12.6

`version` and `appVersion` move `2026.12.5` → `2026.12.6`. No image or sandbox
template changes. Lockstep release with the `controlplane` chart and `dataplane` 2026.12.7.

## 2026.12.5

`version` and `appVersion` move `2026.12.4` → `2026.12.5`. No image or sandbox
template changes. Lockstep release with the `controlplane` chart and `dataplane` 2026.12.6.

## 2026.12.4

`version` and `appVersion` move `2026.12.3` → `2026.12.4`. No image or sandbox
template changes. Lockstep release with the `controlplane` / `dataplane` charts.

## 2026.12.3

`version` and `appVersion` move `2026.12.2` → `2026.12.3`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.12.2

`version` and `appVersion` move `2026.12.1` → `2026.12.2`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.12.1

`version` and `appVersion` move `2026.12.0` → `2026.12.1`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.12.0

`version` and `appVersion` move `2026.11.15` → `2026.12.0`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.11.15

`version` and `appVersion` move `2026.11.14` → `2026.11.15`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.11.14

`version` and `appVersion` move `2026.11.12` → `2026.11.14`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.11.12

`version` and `appVersion` move `2026.11.11` → `2026.11.12`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.11.11

`version` and `appVersion` move `2026.11.10` → `2026.11.11`, picking up the new
images. No sandbox template changes. Lockstep release with the `controlplane` /
`dataplane` charts.

## 2026.11.10

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.11.10`. No sandbox template changes.

`kubeVersion` is now `>= 1.28.0-0`, so the chart installs on EKS and GKE, whose
versions count as prereleases ([#691](https://github.com/unionai/helm-charts/pull/691)).

## 2026.11.7

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.11.7`. No sandbox template changes.

## 2026.11.6

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.11.6`. No sandbox template changes.

## 2026.11.5

Lockstep release with the `controlplane` / `dataplane` charts. `version` moves to
`2026.11.5`; the informational `appVersion` stays `2026.11.4`. No sandbox template
or image changes, no functional changes.

## 2026.11.4

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.11.4`. No sandbox template changes.

## 2026.11.3

Lockstep release with the `controlplane` / `dataplane` charts. `version` moves to
`2026.11.3`; the informational `appVersion` stays `2026.11.2`. No sandbox template
or image changes.

## 2026.11.2

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.11.2`. No sandbox template changes.

## 2026.11.0

Lockstep release with the `controlplane` / `dataplane` charts. `version` moves to
`2026.10.2`; the informational `appVersion` moves to `2026.10.5`. No sandbox template
changes.

## 2026.10.1

Lockstep release with the `controlplane` / `dataplane` charts. `version` moves to
`2026.10.1`; the informational `appVersion` stays `2026.10.0`. No sandbox template
or image changes.

## 2026.10.0

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.10.0`. No sandbox template or image changes.

## 2026.9.7

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.9.7`. No sandbox template or image changes.

## 2026.9.6

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.9.6`. No sandbox template or image changes.

## 2026.9.4

Lockstep release with the `controlplane` / `dataplane` charts. `version` and the
informational `appVersion` move to `2026.9.4`. No sandbox template or image changes.

## 2026.9.3

Lockstep release with the dataplane billing and image update (#590).
`version` and the informational `appVersion` move to `2026.9.3`.
No sandbox template or image changes.

## 2026.9.1

Lockstep `version` bump with the control-plane and data-plane charts
(`2026.9.0` → `2026.9.1`); `appVersion` stays `2026.9.1`. No sandbox chart
changes in this release.

## 2026.9.0

Lockstep `version` bump with the control-plane and data-plane charts
(`2026.8.5` → `2026.9.0`); `appVersion` is realigned to the release train
(`2026.8.4` → `2026.9.1`). No sandbox chart changes in this release — the MinIO
image stays pinned in `values.yaml` and is unaffected by `appVersion`.

## 2026.8.5

Lockstep `version` bump with the control-plane and data-plane charts
(`2026.8.4` → `2026.8.5`); `appVersion` stays `2026.8.4`. No sandbox chart
changes in this release.

## 2026.8.4

Lockstep `version` bump with the control-plane and data-plane charts
(`2026.8.3` → `2026.8.4`); `appVersion` is realigned to the release train
(`2026.7.2` → `2026.8.4`). No sandbox chart changes in this release — the MinIO
image stays pinned in `values.yaml` and is unaffected by `appVersion`.

## 2026.8.3

Lockstep `version` bump with the control-plane and data-plane charts
(`2026.8.2` → `2026.8.3`). No functional changes in this release.

## 2026.8.2

Lockstep `version` bump with the control-plane and data-plane charts
(`2026.8.1` → `2026.8.2`). No functional changes in this release.

## 2026.8.1

Lockstep `version` bump (`2026.8.0` -> `2026.8.1`). No sandbox chart changes in this release.

## 2026.8.0

Lockstep `version` bump (`2026.7.2` → `2026.8.0`); `appVersion` stays `2026.7.2`, so the
control-plane / data-plane images are unchanged. No sandbox chart changes in this release.

## 2026.7.2

Lockstep version bump. `appVersion` realigned to `2026.7.2` (control-plane / data-plane images). No sandbox chart changes in this release.

## 2026.7.1

Chart-only patch release (lockstep bump); `appVersion` stayed `2026.7.0`.

## 2026.7.0

First stable `2026.7.0`. `version` + `appVersion` bumped to `2026.7.0`.

## 2026.6.9

### Changes

- Zero trust metrics push (#447) (5e59a4d)

## 2026.6.7

### Changes

- Release/2026.6.7 (#451) (d472cd8)

## 2026.6.6

> Chart-only release: no `charts/sandbox/` files changed in this release window.

### Highlights

- **Version + `appVersion` bumped to `2026.6.6`** to stay aligned with the controlplane / dataplane release train.
- **Releases `2026.6.4` and `2026.6.5` were skipped** in the publish sequence — going straight from `2026.6.3` to `2026.6.6` is intentional.

### Helm chart changes (since `sandbox-2026.6.3`)

- Chart `version` + `appVersion` bumped to `2026.6.6`. No template, values, or helper changes.

### Image changes (appVersion `2026.6.3` → `2026.6.6`)

- No sandbox-specific image deltas. The bumped `appVersion` is purely for release-train alignment.

### Migration notes

No migrations required.

## 2026.6.3

> Chart-only release: no `charts/sandbox/` files changed in this release window.

### Highlights

- **Version + `appVersion` bumped to `2026.6.3`** to stay aligned with the controlplane / dataplane release train.

### Helm chart changes (since `sandbox-2026.6.2`)

- Chart `version` + `appVersion` bumped to `2026.6.3`. No template, values, or helper changes.

### Image changes (appVersion `2026.6.2` → `2026.6.3`)

- No sandbox-specific image deltas. The bumped `appVersion` is purely for release-train alignment.

### Migration notes

No migrations required.

## 2026.6.2

### Changes

- Release 2026.6.2 (#434) (a06117d)

## 2026.6.1

### Changes

- Release 2026.6.1 (#419) (23d2631)

## 2026.6.0

### Changes

- Changes to enable billing collection in low priv mode (#411) (65093fa)

_Pre-releases (2026.6.10-alpha.*) are omitted; 2026.6.10 shipped as 2026.7.0._
