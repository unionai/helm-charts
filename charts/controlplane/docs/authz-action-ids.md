# Authorization action IDs requested by the control plane

For deployments that set `authorizer.type: "External"` and run their own AuthorizerService.

With each `Authorize` call your service receives a numeric action. A service that does not recognize an action cannot allow it, so the call is denied. As the control plane moves calls from broad actions to more specific ones, new IDs start to arrive. This page lists the IDs above 17 that each release's images request, so roles can be extended before an upgrade. Each release's notes state the IDs for that release.

IDs 5 to 17 are requested by every release listed here and are not repeated.

## By release

A chart release requests what its images request, so the release that first carries an ID is the first chart release whose `appVersion` includes it.

| Chart release | IDs requested above 17 |
|---|---|
| 2026.6.0 to 2026.8.2 | 18, 19 |
| 2026.8.3 to 2026.11.5 | 18 to 23 |
| 2026.11.6 to 2026.11.10 | 18 to 23, 25 |
| 2026.11.11 and later, up to the newest release in the notes | 18 to 23, 25, 40 to 42 |

ID 19 was first requested in chart release 2026.5.8, and 18 in 2026.3.11 or earlier.

## What each ID is

| ID | Action | First chart release | Requested by |
|---|---|---|---|
| 18 | Manage tenant | 2026.3.11 or earlier | Tenant administration: organization limits, contracts, license keys |
| 19 | Manage queue | 2026.5.8 | `CreateQueue`, `UpdateQueue`, `UpdateQueueState`, `DeleteQueue`, `UndeleteQueue` |
| 20 | View cluster config | 2026.8.3 | `GetClusterConfig`; from 2026.12 also `GetClusterGpuTimeline` |
| 21 | View LLM gateway | 2026.8.3 | Gateway, provider, guardrail and virtual-key listings |
| 22 | Manage LLM gateway | 2026.8.3 | Gateway, provider and guardrail changes |
| 23 | Manage LLM gateway keys | 2026.8.3 | Virtual key create, read and delete; gateway usage |
| 25 | Manage secrets | 2026.11.6 | One organization-service call |
| 40 | View usage | 2026.11.11 | `GetOrgUsageReport` |
| 41 | View billing | 2026.11.11 | `GetBillingInfo`, `ListStripeInvoices` |
| 42 | Manage billing | 2026.11.11 | `CreateBillingPortalSession`, `CreateCardSetupIntent` |

## Defined but not requested yet

These IDs exist and are in the built-in roles, but no call asks for them in any release listed above. The operations they describe are still authorized with the older action shown.

| ID | Action | Meant to cover | Those operations use today |
|---|---|---|---|
| 24 | View secrets | Read secrets (get, list) | 8 |
| 26 | Manage apps | Deploy, update and delete apps | 8 |
| 27 | Manage triggers | Activate and deactivate existing triggers | 7 |
| 28 | Edit settings | Create and update settings | 7 |
| 29 | Manage API keys | Create and delete API keys | not recorded |
| 30 | View apps | Read apps (get, list, watch, logs, replicas) | 6 |
| 31 | View triggers | Read triggers (get, list, revision history) | 5 |
| 32 | View workspaces | Read workspace definitions and instances | 5, 6 |
| 33 | Manage workspaces | Create and update workspace definitions; start and stop instances | 7, 8 |
| 34 | View artifacts | Read artifacts (get, search, list, cards, usage) | 5 |
| 35 | Manage artifacts | Create, declare, tag and delete artifacts; register producers and consumers | 7, 8 |
| 36 | View settings | Read settings | 5 |
| 37 | (reserved) | Not an action. The number is held back and will not be requested | |
| 38 | View clusters | Read clusters, cluster pools and node groups | 5, 6 |
| 39 | View permissions | Read roles, policies and their assignments | 10 |

How to read this:

- "Meant to cover" is the action's definition. It says where each action is headed, not that anything uses it yet.
- When a release moves an operation to its new ID, that release's notes say so. Until then nothing changes.
- A role that holds the older action today should be given the new ID, so the move causes no denial. Adding an ID early has no effect while it is not requested. Where two older actions are shown, a role holding either should get it.

Triggers specifically: deploying, activating, deactivating and deleting a trigger use 7, and reading one uses 5, in every release listed above. No trigger operation requests 27 or 31 yet.

## What task pods request

A task pod that launches child actions, watches them, records traces and reads their outputs requests only 6 (view executions) and 8 (create executions), on the run's project. Listing secrets from a task also uses 8. This is the same in every release listed above.

## How this list is made

By searching each release's service code for where an action is requested. It shows which IDs can arrive, not every condition under which they do.
