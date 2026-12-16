# heals UI

Users change an app's interface and content by asking an agent; the app's
owner decides what may change, for whom and for how long, and every change
can be undone. Design: the "heals UI: agent-shaped interfaces on Legion"
doc. Status: 0.1, first release pending.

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
| `HealsUI.Log` | Every change with its history; undo, approve, reject; what each page shows; tells open pages and owner screens as changes apply or go |
| `HealsUI.Store` | Where saved changes, and every change that waited for the owner, outlive the process. `HealsUI.Store.Ecto` keeps them in the app's Postgres |
| `HealsUI.Socket` | The page's link: a `WebSock` handler (Phoenix or plain Plug). The app signs the user in and hands over who they are; one request at a time per page, a per-user limit a minute |
| `HealsUI.Owner` | The owner's screen, a Plug the app mounts behind its owner sign-in: what waits, what was asked and by whom; approve, reject, undo |
| `sdk/js` | `connect({url, root})`: applies what the page shows and what applies while it is open, `ask()`, `undo()`; `apply(root, patches)`: all or none, checked again, returns undo. No dependencies |

Lifetimes: `preview` reaches the pages open when it applied and is gone on
the next load; `session` lasts until the app calls
`HealsUI.Log.end_session/2` (sign-out); `saved` until someone undoes it.

Why ids and not selectors: a saved change names elements the app declared,
so when a release removes one, its changes stop applying instead of landing
somewhere else.

## In an app

```elixir
# mix.exs
{:heals_ui, "~> 0.1"}

# config: keep changes in the app's database (a migration calls
# HealsUI.Store.Ecto.Migration.change/0)
config :heals_ui, :log, store: {HealsUI.Store.Ecto, repo: MyApp.Repo}

# router: the page's socket, after the app's own sign-in (WebSockAdapter:
# the websock_adapter package, which Phoenix already brings)
get "/ui" do
  user = conn.assigns.current_user

  WebSockAdapter.upgrade(conn, HealsUI.Socket,
    %{user: user.id, teams: user.teams, session: get_session(conn, :id), config: MyApp.UI.config()},
    timeout: 60_000)
end

# the browser SDK, from the library
get "/heals-ui.js", to: HealsUI.JS

# the owner's screen, behind the app's owner sign-in
forward "/ui-owner", HealsUI.Owner, owner: &MyApp.Auth.ui_owner/1
```

```js
import { connect } from "/heals-ui.js";
const ui = connect({ url: "wss://app.example/ui", root: document.body });
await ui.ask("hide the failed orders", { lifetime: "saved" });
```

Examples: [heals-dev/ui-examples](https://github.com/heals-dev/ui-examples).

## Security

- The app authenticates users and owners; the library never does, and
  never trusts a user id from the page.
- A `team` change must name one of the user's teams (from the app); undo
  on the socket is for the user's own `me` changes; the rest is the owner's.
- Users' text reaches the owner's screen as text only, under a CSP of its
  own script and style; writes there need `x-heals-ui: 1` and this origin.
- Each request is a model call: one at a time per page, at most
  `asks_per_minute` (default 10) per user.

## Not yet

A Legion adapter next to the Jido-free planner, and the open questions in
the design doc (reset, sharing, expiry). One log per app: run it on one node.

## Releases

On Hex as `heals_ui`. A tag `vX.Y.Z` runs `.github/workflows/release.yml`:
checks, a reproducible build against `heals_agent_kit` from Hex, a keyless
signature verified in the same job, the publish, and a check that Hex serves
the signed bytes. The tarball and its Sigstore bundle are on the GitHub
release:

    cosign verify-blob heals_ui-0.1.0.tar --bundle heals_ui-0.1.0.tar.sigstore.json \
      --certificate-identity https://github.com/heals-dev/ui/.github/workflows/release.yml@refs/tags/v0.1.0 \
      --certificate-oidc-issuer https://token.actions.githubusercontent.com

## Development

`agent_kit` comes from Hex (`heals_agent_kit`), or from a checkout with
`AGENT_KIT_PATH` (`../agents/agent_kit`; CI checks heals-dev/agents out at
`./agents`).

    AGENT_KIT_PATH=../agents/agent_kit mix test    # Postgres on :5433 for the Ecto store, else skipped
    (cd sdk/js && npm test)
    tools/ci-container.sh                          # as CI

## Licence

Apache-2.0. Copyright 2026 milsiz LLC.
