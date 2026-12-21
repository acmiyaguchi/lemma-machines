// A host that performs what the approval policy asks for.
import { initial, step, type State, type Input } from "./approval.cjs";

function check(value: boolean, message: string) {
  if (!value) throw new Error(message);
}

let state: State = initial();
const log: string[] = [];
function send(input: Input) {
  const [next, outputs] = step(state, input);
  state = next;
  for (const o of outputs) {
    log.push(o.type === "refuse" ? `refuse ${o.id} ${o.reason}` : `${o.type} ${o["call-id"]} ${o["call-tool"]}`);
  }
}

send({ type: "request", tool: "shell" });
send({ type: "request", tool: "read" });
send({ type: "request", tool: "write" });
const kept = state;
send({ type: "answer", id: 1n, choice: "always" });
send({ type: "request", tool: "shell" });
send({ type: "request", tool: "shell" });
send({ type: "answer", id: 3n, choice: "deny" });
check(log.join() === "ask 1 shell,run 2 read,ask 3 write,run 1 shell,run 4 shell,refuse 5 busy,refuse 3 denied",
  log.join());
check(kept.waiting.length === 2 && state.waiting.length === 0, "a step changed the caller's queue");
for (let i = 0; i < 1000; i++) send({ type: "request", tool: "write" });
check(state.waiting.length === 1000 && state.waiting[999]?.id === 1005n, "a queue has a limit");
