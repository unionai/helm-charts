"""Short-lived tokens: task pods authenticate with a token command (ExternalCommand), not an api key."""

from __future__ import annotations

import asyncio

import flyte_ops
import pytest


def test_short_lived_tokens(flyte_ctx):
    """An ordinary task pod with a token command enqueues and awaits its children."""

    async def _run() -> None:
        from shortlived import token_driver

        n = 3  # fixed for reproducibility
        print(f"[ci] verify_short_lived_tokens: submitting token_driver(n={n})", flush=True)
        run = await flyte_ops.submit_with_retry(token_driver, "verify_short_lived_tokens", n=n)
        await flyte_ops.assert_succeeded(run, "verify_short_lived_tokens")
        print(f"[ci] verify_short_lived_tokens: PASSED (run={run.name})", flush=True)

    asyncio.run(_run())


@pytest.mark.reusable_token_command
def test_short_lived_tokens_reusable(flyte_ctx):
    """A reusable-container worker with a token command reaches the control plane and awaits its
    children. The driver fails if its pod got there without running the command."""

    async def _run() -> None:
        from shortlived import token_reuse_driver

        n = 3  # fixed for reproducibility
        print(
            f"[ci] verify_short_lived_tokens_reusable: submitting token_reuse_driver(n={n})",
            flush=True,
        )
        run = await flyte_ops.submit_with_retry(
            token_reuse_driver, "verify_short_lived_tokens_reusable", n=n
        )
        await flyte_ops.assert_succeeded(run, "verify_short_lived_tokens_reusable")
        print(f"[ci] verify_short_lived_tokens_reusable: PASSED (run={run.name})", flush=True)

    asyncio.run(_run())
