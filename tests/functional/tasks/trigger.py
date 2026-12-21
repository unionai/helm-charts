"""Trigger (scheduled automation) check — deploy, verify the schedule spec, toggle.

Cluster-scoped like the other envs so each leg registers its own trigger on the
shared control plane. No execution needed — the registered schedule is the signal.
"""

from __future__ import annotations

import os
from datetime import datetime

import flyte  # type: ignore

_env_suffix = os.environ.get("ENV_SUFFIX") or os.environ.get("CLUSTER_NAME", "ci-dev")

_trigger_env = flyte.TaskEnvironment(name=f"ci-trigger-{_env_suffix}")


@_trigger_env.task(triggers=flyte.Trigger.daily(trigger_time_input_key="trigger_time"))
async def triggered_task(trigger_time: datetime, x: int = 1) -> str:
    return f"triggered at {trigger_time.isoformat()} x={x}"


# --- Lifecycle check: a trigger that fires -------------------------------------------------------
# A separate env and task, so its every-minute schedule never touches the cheap check above.
# test_trigger_lifecycle deletes the trigger when it finishes, pass or fail.
LIFECYCLE_TRIGGER_NAME = "ci-lifecycle"


def lifecycle_trigger(*, auto_activate: bool = True) -> flyte.Trigger:
    return flyte.Trigger.minutely(
        trigger_time_input_key="trigger_time",
        name=LIFECYCLE_TRIGGER_NAME,
        auto_activate=auto_activate,
    )


_trigger_life_env = flyte.TaskEnvironment(name=f"ci-trigger-life-{_env_suffix}", cache="disable")


@_trigger_life_env.task(triggers=lifecycle_trigger())
async def fired_task(trigger_time: datetime) -> str:
    return f"fired at {trigger_time.isoformat()}"
