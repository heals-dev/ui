// Applies heals UI patches (heals_ui's HealsUI.Patch) to a page. The server
// checked them against the owner's surface; they are checked again here,
// because what reaches the page is what runs:
//
//   * an element is found only by its data-ui-id, and only inside `root`;
//   * set_text sets textContent: text, never markup;
//   * hide/show set the hidden attribute; move moves an element before
//     another with the same parent;
//   * any other op, or a field out of shape, is refused, and nothing of
//     that change is applied.
//
// apply() returns an undo function that puts back what it changed.

const ID = /^[a-z0-9][a-z0-9_.-]{0,63}$/;
const TEXT_BYTES = 500;
const CONTROL = /[\u0000-\u001f\u007f]/;

export class PatchError extends Error {}

function find(root, id) {
  if (typeof id !== "string" || !ID.test(id)) throw new PatchError(`bad element id`);
  // The id's shape (above) leaves nothing to escape in the selector.
  const el = root.querySelector(`[data-ui-id="${id}"]`);
  if (!el) throw new PatchError(`no element ${id}`);
  return el;
}

function checkText(t) {
  if (typeof t !== "string" || CONTROL.test(t) || new TextEncoder().encode(t).length > TEXT_BYTES)
    throw new PatchError("bad text");
}

// One patch -> a function that undoes it; nothing is changed before every
// check of the patch has passed.
function one(root, p) {
  if (!p || typeof p !== "object") throw new PatchError("not a patch");
  const el = find(root, p.target);
  switch (p.op) {
    case "set_text": {
      checkText(p.text);
      const before = el.textContent;
      return () => { el.textContent = before; };
    }
    case "hide":
    case "show": {
      const before = el.hidden;
      return () => { el.hidden = before; };
    }
    case "move": {
      const ref = find(root, p.before);
      if (ref === el || ref.parentNode !== el.parentNode) throw new PatchError("bad before");
      const parent = el.parentNode;
      const next = el.nextSibling;
      return () => { parent.insertBefore(el, next); };
    }
    default:
      throw new PatchError("unknown op");
  }
}

function run(root, p) {
  const el = find(root, p.target);
  if (p.op === "set_text") el.textContent = p.text;
  else if (p.op === "hide") el.hidden = true;
  else if (p.op === "show") el.hidden = false;
  else if (p.op === "move") el.parentNode.insertBefore(el, find(root, p.before));
}

// Applies a change's patches, all or none: every patch is checked first.
export function apply(root, patches) {
  if (!Array.isArray(patches) || patches.length === 0) throw new PatchError("no patches");
  patches.forEach((p) => one(root, p));
  const undos = patches.map((p) => {
    const undo = one(root, p);
    run(root, p);
    return undo;
  });
  return () => { for (const u of undos.reverse()) u(); };
}

// Connects a page to HealsUI.Socket: applies the changes it shows, those
// that apply while it is open (an owner approved one, another page asked),
// and takes away those undone, rejected or ended.
//
//   const ui = connect({ url: "wss://app.example/ui", root: document.body });
//   const change = await ui.ask("hide the failed orders", { lifetime: "saved" });
//   await ui.undo(change.id);
//
// ask() resolves with the change (state "applied", or "pending" while the
// owner decides) or rejects with the server's reason. A change that doesn't
// fit the page (an element gone) is not applied, and onError hears of it.
export function connect({ url, root, WebSocket: WS = globalThis.WebSocket, onPending, onError } = {}) {
  const ws = new WS(url);
  const applied = new Map(); // change id -> undo
  const waiting = new Map(); // ref -> { resolve, reject }
  const queue = [];
  let open = false;
  let nextRef = 1;

  function put(change) {
    if (!change || applied.has(change.id)) return;
    try {
      applied.set(change.id, apply(root, change.patches));
    } catch (e) {
      onError?.(e, change);
    }
  }

  function remove(id) {
    const undo = applied.get(id);
    if (undo) {
      applied.delete(id);
      undo();
    }
  }

  function settle(ref, ok, value) {
    const w = waiting.get(ref);
    if (!w) return;
    waiting.delete(ref);
    ok ? w.resolve(value) : w.reject(new Error(value));
  }

  ws.onopen = () => {
    open = true;
    for (const m of queue.splice(0)) ws.send(m);
  };

  ws.onclose = () => {
    open = false;
    for (const ref of [...waiting.keys()]) settle(ref, false, "closed");
  };

  ws.onmessage = (ev) => {
    let m;
    try { m = JSON.parse(ev.data); } catch { return; }
    switch (m.t) {
      case "hello": for (const c of m.changes ?? []) put(c); break;
      case "apply": put(m.change); break;
      case "remove": remove(m.id); break;
      case "result":
        if (m.change?.state === "applied") put(m.change);
        else if (m.change) onPending?.(m.change);
        settle(m.ref, true, m.change ?? { id: m.undone, state: "undone" });
        break;
      case "error":
        if (m.ref == null) onError?.(new Error(m.error));
        else settle(m.ref, false, m.error);
        break;
    }
  };

  function call(msg) {
    const ref = nextRef++;
    const text = JSON.stringify({ ...msg, ref });
    return new Promise((resolve, reject) => {
      waiting.set(ref, { resolve, reject });
      open ? ws.send(text) : queue.push(text);
    });
  }

  return {
    ask(request, { audience, scope, lifetime, page } = {}) {
      return call({ t: "ask", request, audience, scope, lifetime, page });
    },
    undo(id) {
      return call({ t: "undo", change: id });
    },
    applied() {
      return [...applied.keys()];
    },
    close() {
      ws.close();
    },
  };
}
