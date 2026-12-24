"""Break the configuration on purpose and check that something goes red, for the right reason.

    python scripts/mutate.py 3-portal

A test that has never failed proves nothing. Every entry in testing/mutations/<layer>.toml changes
one thing in a throwaway copy and says who has to notice and with what words. It fails when:

- STALE: the text to break is no longer there exactly once;
- SURVIVED: nothing goes red;
- WRONG REASON: it goes red with other words. A typing mistake also goes red, and proves nothing.
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import tomllib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from plan import ENVIRONMENT, ROOT, TERRAFORM


def commands(layer: str) -> dict[str, list[str]]:
    return {
        "test": [TERRAFORM, f"-chdir={layer}", "test", "-json"],
        "rules": [sys.executable, "scripts/plan_rules.py", layer],
        "policies": [sys.executable, "scripts/check_policies.py"],
    }


def run(command: list[str], folder: Path, layer: str) -> tuple[bool, str]:
    """Run it in the folder with the providers already downloaded. Return whether it is green, and its complaints."""
    environment = {**ENVIRONMENT, "TF_DATA_DIR": str(ROOT / layer / ".terraform")}
    done = subprocess.run(command, cwd=folder, env=environment, capture_output=True, text=True, encoding="utf-8")
    complaints = []
    for line in (done.stdout + done.stderr).splitlines():
        if not line.startswith("{"):
            complaints.append(line)
        elif (found := json.loads(line).get("diagnostic")) and found["severity"] == "error":
            complaints.append(f"{found['summary']}: {found['detail']}")
    text = "\n".join(complaints)
    return done.returncode == 0 and " 0 passed" not in done.stdout, text


def problem(mutation: dict, layer: str) -> str | None:
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as temporary:
        copy = Path(temporary) / "copy"
        shutil.copytree(ROOT, copy, ignore=shutil.ignore_patterns(".terraform", ".git", "docs"))
        target = copy / layer / mutation["file"]
        if "find" in mutation:
            text = target.read_text(encoding="utf-8")
            if text.count(mutation["find"]) != 1:
                return f"STALE: found {text.count(mutation['find'])} times in {mutation['file']}"
            target.write_text(text.replace(mutation["find"], mutation["replace"]), encoding="utf-8", newline="\n")
        else:
            target.write_text(mutation["replace"], encoding="utf-8", newline="\n")
        green, complaints = run(commands(layer)[mutation["caught_by"]], copy, layer)
    if green:
        return "SURVIVED: nothing went red"
    if mutation["says"] not in complaints:
        return f"WRONG REASON: expected {mutation['says']!r} and got\n{complaints[:900]}"
    return None


def main() -> None:
    layer = sys.argv[1]
    mutations = tomllib.loads((ROOT / f"testing/mutations/{layer}.toml").read_text(encoding="utf-8"))["mutation"]
    for name in sorted({m["caught_by"] for m in mutations}):
        green, complaints = run(commands(layer)[name], ROOT, layer)
        if not green:
            sys.exit(f"{layer}: {name!r} has to be green before breaking anything\n{complaints[:2000]}")
    with ThreadPoolExecutor(min(os.cpu_count() or 4, 8)) as pool:
        results = list(pool.map(lambda m: problem(m, layer), mutations))
    for mutation, why in zip(mutations, results, strict=True):
        print(f"{'FAIL' if why else 'ok  '} {mutation['breaks']}{f' -> {why}' if why else ''}")
    missed = sum(why is not None for why in results)
    print(f"{layer}: {len(results) - missed} of {len(results)} mistakes caught")
    sys.exit(bool(missed))


if __name__ == "__main__":
    main()
