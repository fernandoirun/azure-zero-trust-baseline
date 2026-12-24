"""Compare every guardrail with the definition Microsoft publishes. Needs the Internet, not an Azure account.

Terraform accepts any ID and any parameter: a mistake here is only seen when Azure refuses it, or
worse, when it accepts another policy. So the ID, the parameters and their values, as they are sent
to Azure, are checked against Azure/azure-policy, at a fixed commit.
"""

import json
import sys
import urllib.parse
import urllib.request
from collections.abc import Iterator

from plan import plans

COMMIT = "f00a11fea9d0ed9db48f9eed7d1fa04ff7a9810e"
SOURCE = f"https://raw.githubusercontent.com/Azure/azure-policy/{COMMIT}/built-in-policies/policyDefinitions/"


def problems(guardrail: dict) -> Iterator[str]:
    with urllib.request.urlopen(SOURCE + urllib.parse.quote(guardrail["source"]), timeout=30) as answer:
        definition = json.loads(answer.read().decode("utf-8-sig"))
    official = definition["properties"].get("parameters", {})
    ours = {name: parameter["value"] for name, parameter in json.loads(guardrail["parameters"]).items()}
    if definition["name"] != guardrail["definition"]:
        yield f"the ID is {definition['name']}, not {guardrail['definition']}"
    if definition["properties"]["metadata"].get("deprecated"):
        yield "Microsoft has retired it"
    for name in ours.keys() - official.keys():
        yield f"has no parameter called {name}"
    for name in [n for n, p in official.items() if "defaultValue" not in p and n not in ours]:
        yield f"needs the parameter {name}"
    for name, value in ours.items():
        allowed = official.get(name, {}).get("allowedValues")
        for one in value if isinstance(value, list) else [value]:
            if allowed and one not in allowed:
                yield f"{name} cannot be {one!r}"


def main() -> None:
    guardrails = plans("1-foundation")["whole_plan"]["output_changes"]["guardrails"]["after"]
    found = [f"FAIL {name}: {why}" for name, guardrail in guardrails.items() for why in problems(guardrail)]
    print("\n".join([*found, f"{len(guardrails)} guardrails compared with Microsoft's, {len(found)} problems"]))
    sys.exit(bool(found))


if __name__ == "__main__":
    main()
