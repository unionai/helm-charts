"""Scheduled-trigger lifecycle: deploy, fire, deactivate, delete, create again.

test_trigger checks that a trigger registers and toggles, without running anything. This one lets a
trigger fire and takes it through every operation a user can do to it, because each has broken in
the field while that cheaper check stayed green: triggers that stopped firing after an upgrade,
deactivate and delete that did not take effect, and a deleted trigger whose name could not be used
again.
"""

from __future__ import annotations

import asyncio
import time

import flyte_ops

# A schedule that fires every minute, plus the time for the control plane to list the run.
_FIRE_TIMEOUT = 180.0
# Long enough to cross a minute boundary, so a trigger that is still firing shows itself.
_QUIET_PERIOD = 80.0


def test_trigger_lifecycle(flyte_ctx):
    asyncio.run(_verify_lifecycle(flyte_ctx["env_suffix"]))


async def _run_names(task_name: str) -> set[str]:
    import flyte.remote

    return {run.name async for run in flyte.remote.Run.listall.aio(task_name=task_name, limit=50)}  # type: ignore


async def _trigger_names(task_name: str) -> set[str]:
    import flyte.remote

    return {t.name async for t in flyte.remote.Trigger.listall.aio(task_name=task_name)}  # type: ignore


async def _delete_quietly(name: str, task_name: str) -> None:
    import flyte.remote

    try:
        await flyte.remote.Trigger.delete.aio(name=name, task_name=task_name)  # type: ignore
    except Exception as e:  # cleanup must not hide the test's own failure
        print(f"[ci] verify_trigger_lifecycle: cleanup delete failed: {e}", flush=True)


async def _verify_lifecycle(env_suffix: str) -> None:
    import flyte
    import flyte.remote
    from flyteidl2.task.common_pb2 import TriggerAutomationSpecType
    from trigger import LIFECYCLE_TRIGGER_NAME, _trigger_life_env, lifecycle_trigger

    name = LIFECYCLE_TRIGGER_NAME
    task_name = f"ci-trigger-life-{env_suffix}.fired_task"

    def log(msg: str) -> None:
        print(f"[ci] verify_trigger_lifecycle: {msg}", flush=True)

    runs_before = await _run_names(task_name)
    try:
        # 1. Deploy: the trigger exists, is a schedule, and is active.
        log("deploying trigger env")
        await flyte.deploy.aio(_trigger_life_env)  # type: ignore
        td = await flyte.remote.Trigger.get.aio(name=name, task_name=task_name)  # type: ignore
        assert td.automation_spec.type == TriggerAutomationSpecType.TYPE_SCHEDULE
        assert td.is_active, "trigger is not active after deploy"
        assert name in await _trigger_names(task_name), "deployed trigger is not listed"

        # 2. It fires: a run of the task appears without anyone launching one, and succeeds.
        log(f"waiting up to {_FIRE_TIMEOUT:.0f}s for the trigger to fire")
        deadline = time.monotonic() + _FIRE_TIMEOUT
        fired: set[str] = set()
        while not fired and time.monotonic() < deadline:
            await asyncio.sleep(10)
            fired = await _run_names(task_name) - runs_before
        assert fired, f"trigger {name!r} did not fire within {_FIRE_TIMEOUT:.0f}s"
        run = await flyte.remote.Run.get.aio(name=sorted(fired)[0])  # type: ignore
        await flyte_ops.assert_succeeded(run, f"trigger-fired run {run.name}")
        log(f"fired run {run.name} succeeded")

        # 3. Deactivate takes effect: it reads back inactive, and it stops firing.
        await flyte.remote.Trigger.update.aio(name=name, task_name=task_name, active=False)  # type: ignore
        td = await flyte.remote.Trigger.get.aio(name=name, task_name=task_name)  # type: ignore
        assert not td.is_active, "trigger still active after deactivate"
        await asyncio.sleep(15)  # let a run created just before the deactivation be listed
        runs_at_deactivation = await _run_names(task_name)
        log(f"deactivated; watching {_QUIET_PERIOD:.0f}s for runs that should not come")
        await asyncio.sleep(_QUIET_PERIOD)
        late = await _run_names(task_name) - runs_at_deactivation
        assert not late, f"deactivated trigger still fired: {sorted(late)}"

        # 4. Reactivate round-trips, then deactivate again so nothing fires during the rest.
        await flyte.remote.Trigger.update.aio(name=name, task_name=task_name, active=True)  # type: ignore
        td = await flyte.remote.Trigger.get.aio(name=name, task_name=task_name)  # type: ignore
        assert td.is_active, "trigger not active after reactivate"
        await flyte.remote.Trigger.update.aio(name=name, task_name=task_name, active=False)  # type: ignore

        # 5. Delete takes effect: the trigger is no longer listed.
        await flyte.remote.Trigger.delete.aio(name=name, task_name=task_name)  # type: ignore
        assert name not in await _trigger_names(task_name), "deleted trigger is still listed"

        # 6. The name can be used again. A deleted trigger's row once blocked this with
        #    "optimistic lock failure". Created inactive, so it does not fire.
        await flyte.remote.Trigger.create.aio(
            lifecycle_trigger(auto_activate=False), task_name=task_name
        )  # type: ignore
        td = await flyte.remote.Trigger.get.aio(name=name, task_name=task_name)  # type: ignore
        assert not td.is_active, "re-created trigger should be inactive"
        assert name in await _trigger_names(task_name), "re-created trigger is not listed"
        log("PASSED (deployed, fired, deactivated, reactivated, deleted, created again)")
    finally:
        # An every-minute trigger must not outlive this test on a shared control plane.
        await _delete_quietly(name, task_name)
