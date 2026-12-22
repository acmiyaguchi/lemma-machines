"""Handwritten expectations in declaration slot order, independent of execution."""
from lemma.codec import MIN, MAX


def q(*items):
    return {"queue": list(items)}


def out(kind, *args):
    return dict(kind=kind, args=list(args))


def step(pre, tag, args, enabled, post=None, failure=None, outputs=None):
    event = dict(pre=pre, input=tag, args=args)
    if enabled is not None:
        event["enabled"] = enabled
    if failure:
        return dict(event, failure=failure)
    event.update(action=enabled[0], post=post)
    return event if outputs is None else dict(event, outputs=outputs)


def clear():
    return dict(machine="clear", events=[
        dict(init=[], post=[0, []]),
        step([7, [False]], "clear", [], ["preferred", "fallback"], [7, []]),
    ])


def counter():
    start = [0, 3, "counting", []]
    stopped = [3, 3, "stopped", ["limit"]]
    return dict(machine="capped-counter", events=[
        dict(init=[3], post=start),
        dict(init=[0], failure="requirement"),
        dict(init=[False], failure="malformed"),
        step(start, "add", [0], [], failure="disabled"),
        step(start, "add", [1], ["add-below"], [1, 3, "counting", []]),
        step([1, 3, "counting", []], "add", [2], ["add-to-limit"], stopped),
        step(start, "add", [5], ["add-to-limit"], stopped),
        step(stopped, "add", [1], [], failure="disabled"),
        step(stopped, "reset", [], ["reset"], start),
        step(start, "stop", [[""]], ["stop"], [0, 3, "stopped", [""]]),
        step(start, "stop", [[]], ["stop"], [0, 3, "stopped", []]),
        step(start, "missing", [], None, failure="malformed"),
        step(start, "add", [True], None, failure="malformed"),
        dict(init=[MAX], post=[0, MAX, "counting", []]),
        step([0, MAX, "counting", []], "add", [MAX-1], ["add-below"],
             [MAX-1, MAX, "counting", []]),
        # Well typed but unreachable. The room helper overflows before dispatch.
        step([MIN, 1, "counting", []], "add", [1], None, failure="evaluation"),
    ])


def turn():
    request = [[], True, [], "request", 1, 2]
    return dict(machine="turn-policy", events=[
        dict(init=[2, ["none"]], post=[[], True, [], "request", 0, 2]),
        step(request, "reply", [False, [], True, "stop"], ["reply-poll"],
             [[], True, [], "poll", 0, 1]),
        step(request, "reply", [False, [], False, "stop"], ["reply-poll"],
             [[], True, [], "poll", 1, 1]),
        step(request, "reply", [True, [], True, "tool-use"], ["reply-refuse"],
             [[], True, [], "refuse", 1, 1]),
        step([[], False, [], "request", 1, 3], "reply", [True, [], True, "tool-use"],
             ["reply-execute"], [[], False, [], "execute", 0, 2]),
        step(request, "reply", [False, [], False, "error"], ["reply-error"],
             [[], True, ["unknown"], "failed", 1, 2]),
        step(request, "reply", [True, [], True, "aborted"], ["reply-poll"],
             [[], True, [], "poll", 0, 1]),
        step(request, "reply", [True, ["probe"], True, "error"], ["reply-error"],
             [[], True, ["probe"], "failed", 1, 2]),
        dict(init=[2, []], post=[[], False, [], "request", 0, 2]),
        step([[], True, [], "poll", 0, 0], "polled", [True], ["poll-cap"],
             [[True], True, ["tool-call loop exceeded safety cap"], "failed", 0, 0]),
    ])


def probe():
    start = [0, 1, [], True, ""]
    high = [MAX, 1, [False], True, ""]
    return dict(machine="probe", events=[
        dict(init=[], post=start),
        step(start, "choose", [], ["first", "second"], [1, 0, [], True, ""]),
        step(start, "mark", [[False]], ["mark"], [0, 1, [False], False, ""]),
        step([0, 1, [False], False, ""], "mark", [[]], ["mark"], start),
        step([0, 1, [], False, ""], "choose", [], [], failure="disabled"),
        step([0, 1, [], 0, ""], "choose", [], None, failure="malformed"),
        step([0, 1, [], "", ""], "choose", [], None, failure="malformed"),
        step([False, 1, [], True, ""], "choose", [], None, failure="malformed"),
        step(high, "up", [], ["up"], failure="evaluation"),
        step([MIN, 1, [], True, ""], "down", [], ["down"], failure="evaluation"),
        step(high, "fallback", [[0]], ["eager"], failure="evaluation"),
        step(high, "lazy", [], ["lazy"], [0, 1, [False], True, ""]),
        step(start, "up", [], ["up"], start),
        step(start, "classify", [True], ["classify"], [0, 1, [False], False, "yes"]),
        step(high, "classify", [False], ["classify"], [MAX, 1, [], True, "no"]),
        # enabled fails on the later guard, while step stops at the first match.
        dict(pre=high, input="late", args=[], action="earlier", post=high),
        step(high, "strict", [], ["strict"], failure="evaluation"),
        step(high, "skip", [], [], failure="disabled"),
    ])


def diagonal():
    pre = [0, 0, 0, 0, 0]
    events = [dict(init=[], post=pre)]
    for i in range(1, 5):
        post = pre.copy()
        post[i-1] = post[4] = i
        events.append(step(pre, f"col-{i}", [], [f"place-{i}"], post))
        pre = post
    return dict(machine="queens", events=events)


def requests():
    asked = [[], True, [], "request", 0, 1]
    refused = [[], True, [], "refuse", 1, 0]
    cap = "tool-call loop exceeded safety cap"
    return dict(machine="turn-requests", events=[
        dict(init=[1, ["none"]], post=asked),
        dict(init=[0, []], failure="requirement"),
        step(asked, "reply", [True, [], False, "tool-use"], ["reply-refuse"], refused,
             outputs=[out("refuse-tools", 1)]),
        step(refused, "settled", [], ["refuse-cap"], [[True], True, [cap], "failed", 1, 0],
             outputs=[out("notify", cap), out("finish", [cap])]),
        step(asked, "reply", [True, ["boom"], False, "error"], ["reply-error"],
             [[], True, ["boom"], "failed", 0, 1], outputs=[out("notify", "boom"), out("finish", ["boom"])]),
        step([[], False, [], "poll", 0, 1], "polled", [False], ["poll-done"],
             [[], False, [], "done", 0, 1], outputs=[out("finish", [])]),
        step(refused, "polled", [False], [], failure="disabled"),
    ])


def approval():
    # allowed-read, allowed-shell, allowed-write, credit, next, waiting [id, tool]
    start = [True, False, False, 2, 1, q()]
    two = q([1, "shell"], [2, "shell"])
    many = q(*([i, "write"] for i in range(1, 6)))
    return dict(machine="approval", events=[
        dict(init=[], post=start),
        step(start, "request", ["read"], ["run"], [True, False, False, 1, 2, q()], outputs=[out("run", 1, "read")]),
        step(start, "request", ["shell"], ["hold"], [True, False, False, 2, 2, q([1, "shell"])],
             outputs=[out("ask", 1, "shell")]),
        step([True, False, False, 0, 3, q()], "request", ["read"], ["refuse"],
             [True, False, False, 0, 4, q()], outputs=[out("refuse", 3, "busy")]),
        step([True, False, False, 0, 3, two], "answer", ["always", 1], ["approve"],
             [True, True, False, 0, 3, q([2, "shell"])], outputs=[out("run", 1, "shell")]),
        step([True, False, False, 0, 3, two], "answer", ["once", 2], ["approve"],
             [True, False, False, 0, 3, q([1, "shell"])], outputs=[out("run", 2, "shell")]),
        step([True, False, False, 2, 6, many], "answer", ["deny", 3], ["deny"],
             [True, False, False, 2, 6, q(*([i, "write"] for i in (1, 2, 4, 5)))],
             outputs=[out("refuse", 3, "denied")]),
        step(start, "answer", ["always", 1], ["late"], start, outputs=[]),
        step([True, False, False, 1, 1, q()], "elapsed", [1], ["refill"], start, outputs=[]),
        step(start, "elapsed", [0], [], failure="disabled"),
        step(start, "elapsed", [MAX], ["refill"], failure="evaluation"),
        step([True, False, False, 2, 2, q([1, "walk"])], "elapsed", [1], None, failure="malformed"),
        step([True, False, False, 2, 2, q([1])], "elapsed", [1], None, failure="malformed"),
    ])


def mailbox():
    # cancel?, first-up, follow-up, hid, job, jobs [id, key?], kind, two modes,
    # n, next-job, next-seq, start?, steering
    one = "one-at-a-time"
    idle = [False, [], q(), 0, [], q(), "none", one, one, 0, 1, 1, False, q()]
    turn = [False, [], q(), 1, [], q(), "turn", one, one, 1, 1, 2, False, q()]
    steered = [False, [], q(), 1, [], q(), "turn", one, one, 1, 1, 3, False, q(2)]
    free = [False, [], q(), 1, [], q(), "none", one, one, 1, 1, 3, False, q()]
    keyed = [False, [], q(), 0, [], q([1, [4]], [2, []]), "none", one, one, 0, 3, 1, False, q()]
    return dict(machine="mailbox", events=[
        dict(init=[], post=idle),
        step(idle, "offer", [False, True, []], ["offer"], turn,
             outputs=[out("admitted", True, "follow-up", 1, True), out("started", 1, 1, 1)]),
        step(turn, "offer", [False, False, [1]], ["offer"], steered,
             outputs=[out("admitted", False, "steering", 2, False)]),
        step(steered, "release", [[1]], ["release"], free, outputs=[out("released", "exit", [1], 1, q(2))]),
        step(steered, "release", [[7]], ["stale-release"], steered, outputs=[]),
        step(keyed, "request-job", [[4], False], ["request-job"], keyed, outputs=[out("requested", 1, True)]),
        step(keyed, "next-job", [], ["start-job"],
             [False, [], q(), 1, [1], q([2, []]), "exclusive", one, one, 0, 3, 1, False, q()],
             outputs=[out("job-started", 1, 1)]),
    ])


def dispatch():
    return dict(machine="dispatch", events=[
        dict(init=[], post=[False, False, 0]),
        step([False, False, 0], "assign", [1], ["assign"], [True, False, 3],
             outputs=[out("start", 1), out("load", True, False)]),
        step([True, False, 3], "assign", [1], ["assign"], [True, True, 7],
             outputs=[out("start", 2), out("load", True, True)]),
        step([True, True, 7], "assign", [1], ["full"], [True, True, 7], outputs=[]),
        step([False, False, 3], "assign", [2], ["refuse"], [False, False, 3], outputs=[]),
        step([True, True, 7], "free", [True, True], ["free"], [False, False, 7],
             outputs=[out("stopped", 1), out("stopped", 2)]),
        step([True, False, 3], "free", [False, True], ["free"], [True, False, 3], outputs=[]),
        step([True, False, 3], "free", [False, False], [], failure="disabled"),
        step([False, False, 0], "assign", [MAX], None, failure="evaluation"),
    ])


def tickets():
    # Slots are cap, open. The shipped machine neither knows nor checks ids.
    return dict(machine="tickets", events=[
        dict(init=[1], post=[1, 0]),
        dict(init=[3], post=[3, 0]),
        dict(init=[0], failure="requirement"),
        step([1, 0], "take", [9], ["take"], [1, 1]),
        step([1, 1], "take", [2], [], failure="disabled"),
        step([1, 1], "finish", [2], ["finish"], [1, 0]),
    ])


def tickets_checked():
    # Slots are cap, closed, held1, held2, open.
    return dict(machine="tickets", events=[
        dict(init=[2], post=[2, False, False, False, 0]),
        dict(init=[3], failure="requirement"),
        step([2, False, False, False, 0], "take", [9], [], failure="disabled"),
        step([2, False, False, False, 0], "take", [2], ["take"], [2, False, False, True, 1]),
        step([2, False, False, True, 1], "take", [2], [], failure="disabled"),
        step([2, False, False, True, 1], "finish", [1], [], failure="disabled"),
        step([2, False, False, True, 1], "finish", [2], ["finish"], [2, False, False, False, 0]),
        step([2, False, False, True, 1], "close", [], [], failure="disabled"),
        step([2, False, False, False, 0], "close", [], ["close"], [2, True, False, False, 0]),
        step([2, True, False, False, 0], "take", [1], [], failure="disabled"),
    ])


def queues():
    # last-note, last-seq, next, open-local, open-remote, recent, waiting [note?, seq]
    start = [[], 0, 1, True, False, q(), q()]
    three = [[], 0, 4, True, False, q(0), q([[], 1], [[5], 2], [[], 3])]
    return dict(machine="queues", events=[
        dict(init=[], post=start),
        step(start, "offer", ["local", [5]], ["offer"], [[], 0, 2, True, False, q(), q([[5], 1])], outputs=[]),
        step(start, "offer", ["remote", []], ["refuse"], start, outputs=[out("refused", "remote")]),
        step(three, "take", [2], ["take"], [[5], 2, 4, True, False, q(2), q([[], 1], [[], 3])],
             outputs=[out("taken", q([[], 1], [[], 3]), [5], 2)]),
        step(three, "take", [9], ["missing"], three, outputs=[]),
        step(three, "offer", ["local", []], [], failure="disabled"),
        step(start, "switch", ["remote"], ["switch"], [[], 0, 1, True, True, q(), q()], outputs=[]),
    ])


def board():
    return dict(machine="queens", events=[
        dict(init=[], post=[0, 0, 0, 0, 0]),
        step([0, 0, 0, 0, 0], "col-1", [], ["place-1"], [1, 0, 0, 0, 1]),
        step([1, 0, 0, 0, 1], "col-1", [], [], failure="disabled"),
        step([1, 0, 0, 0, 1], "col-2", [], [], failure="disabled"),
        step([1, 0, 0, 0, 1], "col-3", [], ["place-3"], [1, 3, 0, 0, 2]),
    ])
