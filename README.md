# heals UI

Users change an app's interface and content by asking an agent; the app's
owner decides what may change, for whom and for how long, and every change
can be undone. Design: the "heals UI: agent-shaped interfaces on Legion"
doc. Status: first version, not released.

```
user: "hide the failed orders"
  └► HealsUI.change/2
       ├─ policy: may this audience and lifetime apply now, wait, or not at all?
       ├─ agent (agent_kit): the request and the page, fenced as data → JSON patches
       ├─ every patch checked against the owner's surface (one bad → none)
       └─ recorded in the log: applied, or pending for the owner; undo kept
  └► browser SDK (sdk/js): checks again, applies text as text, returns undo
```

## The parts

| Part | What it does |
|---|---|
| `HealsUI.Surface` | What the owner lets users change: elements by stable id (`data-ui-id`), and the operations allowed on each |
| `HealsUI.Patch` | The only kind of change: `set_text` (text, never markup), `hide`, `show`, `move`. The vocabulary is the security boundary: no op adds markup, scripts, styles, URLs or handlers, or touches data |
| `HealsUI.Policy` | The owner's rules per audience (`me`, `team`, `everyone`): apply, wait for the owner, or refuse; the longest lifetime (`preview`, `session`, `saved`). By default a user's own change applies at once; a change others will see waits for the owner |
| `HealsUI.Planner` | The agent, an `AgentKit.Agent` (heals-dev/agents): any OpenAI-compatible model, local or hosted |
| `HealsUI.Log` | Every change with its history; undo, approve, reject; in memory for now |
| `sdk/js` | `apply(root, patches)`: all or none, checked again, returns undo. No dependencies |

Why ids and not selectors: a saved change names elements the app declared,
so when a release removes one, its changes stop applying instead of landing
somewhere else.

## Not yet

The transport (a websocket channel to the SDK), saved changes in the app's
own store, a Legion adapter next to the Jido-free planner, the owner's
approval screen, and the open questions in the design doc (reset, sharing,
expiry).

## Development

`agent_kit` is a path dependency on a heals-dev/agents checkout next to
this one (`../agents`, or `AGENT_KIT_PATH`) until it is on Hex: Mix can't
fetch git dependencies from that repository (SHA-256). For the same reason,
apps will take this library from Hex, not git.

    mix test
    (cd sdk/js && npm test)
    tools/ci-container.sh     # as CI: needs a heals-dev/agents checkout at ./agents

## Licence

Apache-2.0. Copyright 2026 milsiz LLC.
