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
