"""Run every detection against the Kusto emulator, the same query language engine Sentinel uses.

    docker run -d -e ACCEPT_EULA=Y -m 4G -p 127.0.0.1:8080:8080 mcr.microsoft.com/azuredataexplorer/kustainer-linux
    python scripts/run_detections.py

The events of all the detections, attacks and ordinary days together, are loaded once. Each rule has
to raise exactly its own alerts, once each and with its severity: one missing means it is blind, one
extra means it cries wolf. Then each rule is broken on purpose, once with its own mistake and once
for every word in its lists, and has to stop passing.
"""

import json
import re
import sys
import time
import urllib.error
import urllib.request
from collections import Counter
from pathlib import Path

FOLDER = Path(__file__).resolve().parent.parent / "detections"
EMULATOR = "http://127.0.0.1:8080/v1/rest/"
PYTHON_TYPES = {"string": str, "datetime": str, "dynamic": (dict, list)}

Alerts = Counter  # (CorrelationId, severity) -> how many times


def read(path: str) -> dict:
    return json.loads((FOLDER / path).read_text(encoding="utf-8"))


def sample(detection: str) -> dict:
    """The events of a detection. One with "each_operation" stands for one event per operation in the list."""
    found = read(f"{detection}/events.json")
    events = []
    for e in found["events"]:
        for n, operation in enumerate(e.get("each_operation", [])):
            this = {"OperationNameValue": operation, "CorrelationId": f"{e['event']['CorrelationId']}-{n}"}
            events.append({"why": f"{e['why']}: {operation}", "alert": e["alert"], "event": e["event"] | this})
        if "each_operation" not in e:
            events.append(e)
    return {"table": found["table"], "events": events}


TABLES, VALUES = read("tables.json"), read("test-values.json")
LIST = re.compile(r"(?:dynamic\(\[|\bin~? \(|has_any \()([^\])]+)")


def kusto(endpoint: str, text: str, attempts: int = 30) -> list[dict]:
    body = json.dumps({"db": "NetDefaultDB", "csl": text}).encode()
    request = urllib.request.Request(EMULATOR + endpoint, body, {"Content-Type": "application/json; charset=utf-8"})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            table = json.load(answer)["Tables"][0]
    except urllib.error.HTTPError as error:
        if error.code == 429 and attempts > 1:  # it answers questions before it is ready to take events
            time.sleep(2)
            return kusto(endpoint, text, attempts - 1)
        raise RuntimeError(f"Kusto refused:\n{text[:400]}\n{error.read().decode()[:1500]}") from error
    if any(not isinstance(row, list) for row in table["Rows"]):  # it can say "200 OK" and fail half way
        raise RuntimeError(f"Kusto failed half way:\n{table['Rows']}")
    return [dict(zip([c["ColumnName"] for c in table["Columns"]], row, strict=True)) for row in table["Rows"]]


def wait_for_the_emulator() -> None:
    for _ in range(60):
        try:
            kusto("query", "print ready = true")
            return
        except (OSError, RuntimeError):
            time.sleep(2)
    sys.exit("The emulator did not start in two minutes")


def fill_in(query: str) -> str:
    """What Terraform's templatefile() does: put the IDs in the query."""
    filled = re.sub(r"\$\{(\w+)\}", lambda m: v if isinstance(v := VALUES[m[1]], str) else json.dumps(v), query)
    if len(filled) > 10_000:
        raise ValueError("Sentinel accepts queries of up to 10,000 characters")
    return filled


def load(events: dict[str, dict]) -> None:
    rows: dict[str, list] = {table: [] for table in TABLES}
    for detection, sample in events.items():
        for event in [e["event"] for e in sample["events"]]:
            for column, value in event.items():  # Kusto drops a misspelt column without a word
                expected = TABLES[sample["table"]].get(column)
                if not expected or not isinstance(value, PYTHON_TYPES[expected]):
                    raise ValueError(f"{detection}: {column} is not a {expected} column of {sample['table']}")
            rows[sample["table"]].append(event)
    for table, columns in TABLES.items():
        kusto("mgmt", f".create-merge table {table} ({', '.join(f'{c}:{t}' for c, t in columns.items())})")
        kusto("mgmt", f".alter table {table} policy ingestiontime true")
        kusto("mgmt", f".clear table {table} data")
        lines = "\n".join(json.dumps(row) for row in rows[table])
        kusto("mgmt", f".ingest inline into table {table} with (format='json') <|\n{lines}")
        if (loaded := kusto("query", f"{table} | count")[0]["Count"]) != len(rows[table]):
            raise RuntimeError(f"{table}: only {loaded} of {len(rows[table])} events were loaded")


def alerts(query: str) -> Alerts:
    return Alerts((row["CorrelationId"], row["AlertSeverity"]) for row in kusto("query", fill_in(query)))


def problems(detection: str, rule: dict, sample: dict) -> list[str]:
    query = (FOLDER / detection / "query.kql").read_text(encoding="utf-8")
    why = {e["event"]["CorrelationId"]: e["why"] for e in sample["events"]}
    expected = Alerts((e["event"]["CorrelationId"], e["alert"]) for e in sample["events"] if e["alert"])
    raised = alerts(query)
    found = [f"did not raise {severity}: {why[event]}" for event, severity in (expected - raised).elements()]
    found += [
        f"raised {severity} and should not: {why.get(event, 'an event of another detection')}"
        for event, severity in (raised - expected).elements()
    ]
    columns = {row["ColumnName"] for row in kusto("query", f"{fill_in(query)}\n| getschema")}
    found += [f"has no column {e['column']}" for e in rule["entities"] if e["column"] not in columns]

    sabotage = rule["sabotage"]
    if query.count(sabotage["find"]) != 1:
        found.append("the sabotage no longer matches the query")
    elif alerts(query.replace(sabotage["find"], sabotage["replace"])) == expected:
        found.append(f"nobody notices this mistake: {sabotage['idea']}")
    for words in LIST.finditer(query):
        for word in re.finditer(r'"[^"]+"', words[1]):
            start = words.start(1) + word.start()
            if alerts(f'{query[:start]}"no such thing"{query[start + len(word[0]) :]}') == expected:
                found.append(f"nobody notices if it stops looking for {word[0]}")
    return found


def main() -> None:
    detections = {path.parent.name: read(f"{path.parent.name}/rule.json") for path in sorted(FOLDER.glob("*/rule.json"))}
    events = {name: sample(name) for name in detections}
    wait_for_the_emulator()
    load(events)
    failed = 0
    for name, rule in detections.items():
        found = problems(name, rule, events[name])
        failed += bool(found)
        samples = events[name]["events"]
        attacks = sum(e["alert"] is not None for e in samples)
        print(f"{'FAIL' if found else 'ok  '} {name}: {attacks} alerts, {len(samples) - attacks} ordinary events left alone")
        for problem in found:
            print(f"       {problem}")
    print(f"{len(detections) - failed} of {len(detections)} detections pass")
    sys.exit(bool(failed or not detections))


if __name__ == "__main__":
    main()
