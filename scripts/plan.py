"""Get the plan that `terraform test` builds with mocked providers. No Azure account needed."""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TERRAFORM = shutil.which("terraform") or sys.exit("terraform is not in the PATH")
ENVIRONMENT = {**os.environ, "CHECKPOINT_DISABLE": "1"}


def plans(layer: str) -> dict[str, dict]:
    """Every plan of the layer's plan.tftest.hcl, by the name of its run."""
    command = [TERRAFORM, "test", "-json", "-verbose", f"-filter={Path('tests/plan.tftest.hcl')}"]
    out = subprocess.run(command, cwd=ROOT / layer, env=ENVIRONMENT, capture_output=True, text=True, encoding="utf-8")
    messages = [json.loads(line) for line in out.stdout.splitlines() if line.startswith("{")]
    return {m["@testrun"]: m["test_plan"] for m in messages if m["type"] == "test_plan"}
