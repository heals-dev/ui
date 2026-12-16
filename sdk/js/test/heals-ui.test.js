import { test } from "node:test";
import assert from "node:assert/strict";
import { apply, PatchError } from "../heals-ui.js";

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
