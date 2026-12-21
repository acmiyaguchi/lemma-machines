"""Launch JavaScript replay of trace events."""
import json
import subprocess

from lemma import codec
from ts_machine import TS
from comparison import query


def replay(module, machine, trace):
    data = {k: machine[k] for k in ("params", "state", "inputs")}
    if "outputs" in machine:
        data["outputs"] = machine["outputs"]
    data["queries"] = [query(e) for e in trace["events"]]
    result = subprocess.run(["node", TS / "replay.cjs", module.resolve()],
                            input=json.dumps(data), text=True, capture_output=True)
    codec.require(result.returncode == 0, result.stderr)
    return dict(machine=machine["name"], events=json.loads(result.stdout))
