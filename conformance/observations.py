"""Handwritten expectations in declaration slot order, independent of execution."""
from lemma.codec import MIN, MAX


def step(pre, tag, args, enabled, post=None, failure=None):
    event = dict(pre=pre, input=tag, args=args)
    if enabled is not None:
        event["enabled"] = enabled
    if failure:
        return dict(event, failure=failure)
    return dict(event, action=enabled[0], post=post)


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
        events.append(step(pre, f"col{i}", [], [f"place{i}-{i}"], post))
        pre = post
    return dict(machine="queens4", events=events)
