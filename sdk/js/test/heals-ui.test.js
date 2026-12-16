import { test } from "node:test";
import assert from "node:assert/strict";
import { apply, connect, PatchError } from "../heals-ui.js";

// A minimal DOM: elements with data-ui-id under one parent.
function page(ids) {
  const parent = {
    children: [],
    insertBefore(el, ref) {
      this.children = this.children.filter((c) => c !== el);
      const i = ref ? this.children.indexOf(ref) : -1;
      i < 0 ? this.children.push(el) : this.children.splice(i, 0, el);
    },
  };
  for (const id of ids) {
    const el = {
      id, textContent: `text of ${id}`, hidden: false, parentNode: parent,
      get nextSibling() { const i = parent.children.indexOf(this); return parent.children[i + 1] ?? null; },
    };
    parent.children.push(el);
  }
  const root = {
    querySelector(sel) {
      const m = /^\[data-ui-id="([^"]*)"\]$/.exec(sel);
      return m ? parent.children.find((c) => c.id === m[1]) ?? null : null;
    },
  };
  return { root, parent, el: (id) => parent.children.find((c) => c.id === id) };
}

test("applies set_text as text, hide, move; undo puts it all back", () => {
  const { root, parent, el } = page(["a", "b", "c"]);
  const undo = apply(root, [
    { op: "set_text", target: "a", text: "<img src=x onerror=alert(1)>" },
    { op: "hide", target: "b" },
    { op: "move", target: "c", before: "a" },
  ]);
  assert.equal(el("a").textContent, "<img src=x onerror=alert(1)>");
  assert.equal(el("b").hidden, true);
  assert.deepEqual(parent.children.map((c) => c.id), ["c", "a", "b"]);

  undo();
  assert.equal(el("a").textContent, "text of a");
  assert.equal(el("b").hidden, false);
  assert.deepEqual(parent.children.map((c) => c.id), ["a", "b", "c"]);
});

test("all or nothing: one bad patch and nothing changes", () => {
  const { root, el } = page(["a", "b"]);
  const bad = [
    [{ op: "set_html", target: "a" }],
    [{ op: "hide", target: 'a"], [onclick' }],
    [{ op: "hide", target: "missing" }],
    [{ op: "set_text", target: "a", text: "x\u0000" }],
    [{ op: "set_text", target: "a", text: "é".repeat(251) }],
    [{ op: "move", target: "a", before: "a" }],
    "hide",
  ];
  for (const patches of bad) {
    assert.throws(() => apply(root, [{ op: "hide", target: "b" }, ...(Array.isArray(patches) ? patches : [patches])]), PatchError);
    assert.equal(el("b").hidden, false);
  }
  assert.throws(() => apply(root, []), PatchError);
});

// A fake WebSocket: the test plays the server.
class FakeWS {
  constructor(url) { this.url = url; this.sent = []; FakeWS.last = this; }
  send(t) { this.sent.push(JSON.parse(t)); }
  close() { this.onclose?.(); }
  open() { this.onopen?.(); }
  server(m) { this.onmessage?.({ data: typeof m === "string" ? m : JSON.stringify(m) }); }
}

test("connect: hello, ask (queued until open), apply, remove, undo, errors", async () => {
  const { root, el } = page(["a", "b"]);
  const pending = [];
  const errors = [];
  const ui = connect({ url: "wss://x/ui", root, WebSocket: FakeWS, onPending: (c) => pending.push(c), onError: (e) => errors.push(e.message) });
  const ws = FakeWS.last;

  ws.server({ t: "hello", changes: [{ id: 1, patches: [{ op: "hide", target: "a" }] }, { id: 9, patches: [{ op: "hide", target: "gone" }] }] });
  assert.equal(el("a").hidden, true);
  assert.deepEqual(errors, ["no element gone"]);

  const asked = ui.ask("rename b", { lifetime: "saved" });
  assert.equal(ws.sent.length, 0);
  ws.open();
  assert.deepEqual(ws.sent[0], { t: "ask", ref: 1, request: "rename b", lifetime: "saved" });
  ws.server({ t: "result", ref: 1, change: { id: 2, state: "applied", patches: [{ op: "set_text", target: "b", text: "B!" }] } });
  assert.equal((await asked).id, 2);
  assert.equal(el("b").textContent, "B!");

  // The same change again (another page's broadcast) applies once.
  ws.server({ t: "apply", change: { id: 2, patches: [{ op: "set_text", target: "b", text: "B!" }] } });
  assert.deepEqual(ui.applied(), [1, 2]);

  ws.server({ t: "remove", id: 2 });
  assert.equal(el("b").textContent, "text of b");
  ws.server({ t: "remove", id: 42 });

  const forAll = ui.ask("for everyone", { audience: "everyone" });
  ws.server({ t: "result", ref: 2, change: { id: 3, state: "pending", patches: [] } });
  assert.equal((await forAll).state, "pending");
  assert.equal(pending[0].id, 3);

  const undone = ui.undo(1);
  ws.server({ t: "result", ref: 3, undone: 1 });
  assert.deepEqual(await undone, { id: 1, state: "undone" });

  const refused = ui.ask("x");
  ws.server({ t: "error", ref: 4, error: "rate_limited" });
  await assert.rejects(refused, /rate_limited/);
  ws.server({ t: "error", ref: null, error: "bad_frame" });
  ws.server("not json");
  ws.server({ t: "result", ref: 99 });
  assert.equal(errors.at(-1), "bad_frame");

  const cut = ui.ask("y");
  ui.close();
  await assert.rejects(cut, /closed/);
});
