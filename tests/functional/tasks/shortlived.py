"""Short-lived tokens — task pods that authenticate with a token command, not the injected api key.

A deployment that issues no api key sets `FLYTE_AUTH_TYPE=ExternalCommand` and a token command on
every task pod. Both environments below set them per task. Each driver fans out children, so the
pod's controller must authenticate to enqueue and watch them.

The token command needs nothing but the flyte package, which every task image has: it exchanges an
api key for a short-lived access token with the SDK's own client-credentials flow and prints it.
It reads the key from the env var FUNCTIONAL_TOKEN_API_KEY_ENV names (default: the key the platform
injects). A leg can replace the whole command with FUNCTIONAL_TOKEN_COMMAND.

Two environments, because the two reach the control plane through different code:

- an ordinary task pod. An explicit auth type wins over an injected key there, so this runs on any
  leg.
- a reusable-container worker. Its executor relays the injected key to the worker. A flyte SDK
  with flyteorg/flyte-sdk#1915 weighs that key like an ordinary pod does, so the token command
  wins; an older one uses the key and never runs the command. The scenario therefore runs when
  the installed SDK has that change, or on a leg whose task pods get no key at all
  (FUNCTIONAL_PODS_WITHOUT_API_KEY=1), and is skipped otherwise. Each driver checks that its pod
  really ran the token command, so a worker that fell back to the key fails the scenario.
"""

from __future__ import annotations

import asyncio
import json
import os
from datetime import timedelta

import flyte  # type: ignore

_env_suffix = os.environ.get("ENV_SUFFIX") or os.environ.get("CLUSTER_NAME", "ci-dev")
_CACHE_BUST = os.environ.get("FUNCTIONAL_IMAGE_CACHE_BUST", "")

PODS_WITHOUT_API_KEY = os.environ.get("FUNCTIONAL_PODS_WITHOUT_API_KEY", "").lower() in (
    "1",
    "true",
    "yes",
)


def _sdk_weighs_the_relayed_key() -> bool:
    """Whether this flyte SDK (the one the task image is built with) lets a reusable worker's token
    command win over the injected key (flyteorg/flyte-sdk#1915)."""
    import flyte._initialize as initialize

    return hasattr(initialize, "_winning_auth_source")


# A reusable worker only runs its token command under one of these.
REUSABLE_WORKER_RUNS_TOKEN_COMMAND = PODS_WITHOUT_API_KEY or _sdk_weighs_the_relayed_key()

# Written by the built-in token command, so a driver can tell its pod really ran it.
_MARKER = "/tmp/ci-token-minted"
_API_KEY_ENV = os.environ.get("FUNCTIONAL_TOKEN_API_KEY_ENV", "")

# Runs in the task pod. Stdout must be the token and nothing else.
_MINT_TOKEN = f"""
import asyncio, os, sys
from flyte.remote._client.auth._session import create_session_config

def flag(name):
    return os.environ.get(name, "").lower() in ("1", "true", "yes")

async def main():
    key = os.environ.get({_API_KEY_ENV!r}) or os.environ.get("_UNION_EAGER_API_KEY") or os.environ["EAGER_API_KEY"]
    # Reach the control plane as the pod's own SDK does: a selfhosted pod is told its in-cluster
    # endpoint has a certificate it cannot verify, and without that this exchange cannot connect.
    cfg = await create_session_config(
        None, key, insecure=flag("_U_INSECURE"), insecure_skip_verify=flag("_U_INSECURE_SKIP_VERIFY")
    )
    auth = next(i.authenticator for i in cfg.interceptors if hasattr(i, "authenticator"))
    await auth.refresh_credentials()
    open({_MARKER!r}, "w").close()
    print(auth.get_credentials().access_token)

try:
    asyncio.run(main())
except Exception as e:
    # One line the pod log can be searched for; the SDK's own error only names the command.
    sys.stderr.write("token command failed: " + type(e).__name__ + ": " + str(e) + "\\n")
    sys.exit(1)
"""

_custom_command = os.environ.get("FUNCTIONAL_TOKEN_COMMAND", "")
_auth_env_vars = {
    "FLYTE_AUTH_TYPE": "ExternalCommand",
    # A JSON array is taken as the argument list, with no shell quoting to get wrong.
    "FLYTE_AUTH_COMMAND": _custom_command or json.dumps(["python", "-c", _MINT_TOKEN]),
}
if not _custom_command:
    _auth_env_vars["CI_TOKEN_MARKER"] = _MARKER


def _assert_token_command_ran() -> None:
    """Fail when the pod reached the control plane some other way than its token command."""
    marker = os.environ.get("CI_TOKEN_MARKER")
    if marker and not os.path.exists(marker):
        raise RuntimeError("the pod reached the control plane without running its token command")


_token_env = flyte.TaskEnvironment(
    name=f"ci-token-{_env_suffix}",
    cache="disable",
    # ENV_SUFFIX: the pod re-imports this module and re-resolves the env name from its own
    # environment. Without it a pod that has no CLUSTER_NAME resolves "ci-token-ci-dev" and fails
    # "Environment not found in image cache" when it launches a child.
    env_vars={"ENV_SUFFIX": _env_suffix, **_auth_env_vars},
)


@_token_env.task(retries=2)
async def token_square(x: int) -> int:
    return x * x


@_token_env.task(retries=2)
async def token_driver(n: int) -> list[int]:
    """Fan out square() from an ordinary task pod that authenticates with a token command."""
    squares = list(await asyncio.gather(*(token_square(i) for i in range(n))))
    _assert_token_command_ran()
    return squares


def _reuse_image() -> flyte.Image:
    """The reusable worker's image, with the same flyte SDK this suite runs with.

    unionai-reuse pins a released flyte, so installing it replaces an unreleased SDK that
    from_debian_base() baked from a local checkout's dist/. The worker would then run an SDK other
    than the one REUSABLE_WORKER_RUNS_TOKEN_COMMAND was decided for. Baking the local wheel again,
    last, undoes that. With a released SDK there is nothing to undo.
    """
    image = flyte.Image.from_debian_base().with_pip_packages(
        "unionai-reuse>=0.1.10", "flyteplugins-union"
    )
    try:
        from flyte._image import DIST_FOLDER
    except ImportError:
        return image
    if "dev" in flyte.__version__ and DIST_FOLDER.exists():
        image = image.with_local_v2()
    return image


_token_reuse_env = flyte.TaskEnvironment(
    name=f"ci-token-reuse-{_env_suffix}",
    image=_reuse_image().with_env_vars({"CI_CACHE_BUST": _CACHE_BUST}),
    # Sized as tasks/reusable.py: one small replica, and concurrency=2 so the driver and the
    # children it awaits do not starve each other on the single pod.
    resources=flyte.Resources(memory="256Mi", cpu="250m"),
    cache="disable",
    # ENV_SUFFIX: the actor re-resolves its env name at pod runtime (see tasks/reusable.py).
    env_vars={"ENV_SUFFIX": _env_suffix, **_auth_env_vars},
    reusable=flyte.ReusePolicy(
        replicas=1,
        concurrency=2,
        scaledown_ttl=timedelta(minutes=2),
        idle_ttl=timedelta(minutes=5),
    ),
)


@_token_reuse_env.task(retries=2)
async def token_reuse_square(x: int) -> int:
    return x * x


@_token_reuse_env.task(retries=2)
async def token_reuse_driver(n: int) -> list[int]:
    """Fan out square() from a reusable-container worker that authenticates with a token command."""
    squares = list(await asyncio.gather(*(token_reuse_square(i) for i in range(n))))
    _assert_token_command_ran()
    return squares
