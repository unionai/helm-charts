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
| 2026.11.11 to 2026.12.3 | 18 to 23, 25, 40 to 42 |
| 2026.12.4 | 18 to 23, 25, 27, 28, 31, 36, 39, 40 to 42 |
| The next release after 2026.12.4 and later | 18 to 36, 38 to 42 |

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
| 24 | View secrets | Next release after 2026.12.4 | Secret get and list |
| 25 | Manage secrets | 2026.11.6 | One organization-service call; from the next release after 2026.12.4, secret create, update and delete |
| 26 | Manage apps | Next release after 2026.12.4 | App create, update and delete; replica delete |
| 27 | Manage triggers | 2026.12.4 | `CreateWebhook`, `DeleteWebhook`; streaming and acknowledging integration events; from the next release after 2026.12.4, trigger activate and deactivate and artifact trigger changes |
| 28 | Edit settings | 2026.12.4 | `DeleteIntegrationInstall`; from the next release after 2026.12.4, project settings create and update |
| 29 | Manage API keys | Next release after 2026.12.4 | API key create and delete |
| 30 | View apps | Next release after 2026.12.4 | App get, list, watch and logs; replicas; app metrics |
| 31 | View triggers | 2026.12.4 | `ListWebhooks`; from the next release after 2026.12.4, trigger get, list and revision history and artifact trigger reads |
| 32 | View workspaces | Next release after 2026.12.4 | Workspace definition and instance reads |
| 33 | Manage workspaces | Next release after 2026.12.4 | Workspace definition create and update; instance start and stop |
| 34 | View artifacts | Next release after 2026.12.4 | Artifact reads |
| 35 | Manage artifacts | Next release after 2026.12.4 | Artifact create, declare, tag and delete; producer and consumer registration |
| 36 | View settings | 2026.12.4 | `ListIntegrationInstalls`; from the next release after 2026.12.4, settings get and list |
| 38 | View clusters | Next release after 2026.12.4 | Cluster, managed cluster and cluster pool reads; fleet status |
| 39 | View permissions | 2026.12.4 | Role, policy, identity app, member and assignment reads. When 39 is denied, the control plane asks again for 10 (manage permissions) |
| 40 | View usage | 2026.11.11 | `GetOrgUsageReport`; from the next release after 2026.12.4, usage, metrics, quotas and credits |
| 41 | View billing | 2026.11.11 | `GetBillingInfo`, `ListStripeInvoices` |
| 42 | Manage billing | 2026.11.11 | `CreateBillingPortalSession`, `CreateCardSetupIntent` |

## Moving from coarse to granular actions

From the next release after 2026.12.4, the operations above ask for their granular action instead of the coarse one that allowed them before ([cloud#19409](https://github.com/unionai/cloud/pull/19409)). Grant every role that holds a coarse action the granular actions listed for it in that release's notes, or the role loses those operations. ID 37 is reserved and not requested.

## What task pods request

A task pod that launches child actions, watches them, records traces and reads their outputs requests only 6 (view executions) and 8 (create executions), on the run's project. Listing secrets from a task also uses 8. This is the same in every release listed above.

## How this list is made

By searching each release's service code for where an action is requested. It shows which IDs can arrive, not every condition under which they do.
