// The owner's screen (HealsUI.Owner). Everything users wrote is put in as
// text (textContent), never as markup.
const base = document.querySelector("script[data-base]").dataset.base;
const status = document.getElementById("status");

function el(tag, text, cls) {
  const e = document.createElement(tag);
  if (text !== undefined) e.textContent = text;
  if (cls) e.className = cls;
  return e;
}

function describe(p) {
  if (p.op === "set_text") return `${p.target}: text → “${p.text}”`;
  if (p.op === "move") return `${p.target}: move before ${p.before}`;
  return `${p.target}: ${p.op}`;
}

function who(c) {
  const to = c.audience === "me" ? "themselves" : c.audience === "team" ? `team ${c.scope}` : "everyone";
  return `#${c.id} · ${c.by} for ${to} · ${c.lifetime} · ${c.state}`;
}

async function act(id, action) {
  const r = await fetch(`${base}/changes/${id}/${action}`, {
    method: "POST", headers: { "x-heals-ui": "1" }, credentials: "same-origin",
  });
  status.textContent = r.ok ? "" : `Couldn't ${action} #${id} (${(await r.json()).error}).`;
  load();
}

function item(c) {
  const li = el("li");
  li.append(el("p", who(c), "who"));
  if (c.request) li.append(el("blockquote", c.request));
  const ul = el("ul");
  for (const p of c.patches) ul.append(el("li", describe(p)));
  li.append(ul);
  const buttons = c.state === "pending" ? ["approve", "reject"] : c.state === "applied" ? ["undo"] : [];
  for (const b of buttons) {
    const btn = el("button", b);
    btn.addEventListener("click", () => act(c.id, b));
    li.append(btn);
  }
  return li;
}

async function load() {
  const r = await fetch(`${base}/changes`, { credentials: "same-origin" });
  if (!r.ok) { status.textContent = "Couldn't load the changes."; return; }
  const { changes } = await r.json();
  const pending = document.getElementById("pending");
  const recent = document.getElementById("recent");
  pending.replaceChildren(...changes.filter((c) => c.state === "pending").map(item));
  recent.replaceChildren(...changes.filter((c) => c.state !== "pending").map(item));
  if (!pending.children.length) pending.append(el("li", "Nothing waiting.", "empty"));
}

load();
setInterval(load, 10000);
