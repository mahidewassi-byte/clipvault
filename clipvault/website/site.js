// The demo: keeps what is copied on this page in memory only. Nothing is sent or stored.
const $ = (id) => document.getElementById(id);
const copies = new Map(); // text -> { text, count, last, note }
let total = 0, clock = 0, sort = "recent";

function add(raw, real = true) {
  const text = raw.trim();
  if (!text) return;
  let copy = copies.get(text);
  if (!copy) {
    copy = { text, count: 0, note: makeNote(text, copies.size + 1) };
    copies.set(text, copy);
  }
  copy.count++;
  copy.last = ++clock;
  copy.note.querySelector("small").textContent = `${copy.count}×`;
  copy.note.style.zIndex = clock;
  if (!copy.note.isConnected) $("pile").append(copy.note);
  if (real) {
    replay(copy.note, "new");
    $("count").textContent = ++total;
    replay($("count"), "pop");
  }
  renderWindow();
}

function replay(element, name) {
  element.classList.remove(name);
  void element.offsetWidth; // Restarts the animation.
  element.classList.add(name);
}

function makeNote(text, i) {
  const note = document.createElement("button");
  note.className = `note ${["", "butter", "ice"][i % 3]}`;
  const label = document.createElement("span");
  label.textContent = text.length > 100 ? `${text.slice(0, 100)}…` : text;
  note.append(label, document.createElement("small"));
  const spread = Math.min(1, $("pile").clientWidth / 560);
  note.style.setProperty("--x", `${(((i * 83) % 190) - 95) * spread}px`);
  note.style.setProperty("--y", `${((i * 67) % 230) - 115}px`);
  note.style.setProperty("--r", `${((i * 37) % 19) - 9}deg`);
  note.onclick = () => copyText(text);
  return note;
}

function renderWindow() {
  const query = $("search").value.trim().toLowerCase();
  const found = [...copies.values()]
    .filter((copy) => copy.text.toLowerCase().includes(query))
    .sort((a, b) => (sort === "most" ? b.count - a.count : 0) || b.last - a.last);
  $("items").replaceChildren(...found.map((copy) => {
    const row = document.createElement("button");
    const label = document.createElement("span");
    label.textContent = copy.text.slice(0, 200);
    const count = document.createElement("b");
    count.textContent = `${copy.count}×`;
    row.append(label, count);
    row.onclick = () => copyText(copy.text);
    return row;
  }));
  if (!found.length) {
    const empty = document.createElement("p");
    empty.textContent = "No matches. Try a different word.";
    $("items").append(empty);
  }
}

async function copyText(text) {
  try {
    await navigator.clipboard.writeText(text);
  } catch {
    return false; // The browser refused, so don't count a copy that didn't happen.
  }
  add(text);
  return true;
}

document.addEventListener("copy", () => {
  const field = document.activeElement;
  add(field === $("search") ? field.value.slice(field.selectionStart, field.selectionEnd) : String(getSelection()));
});
$("search").addEventListener("input", renderWindow);
document.querySelectorAll("[data-sort]").forEach((tab) => {
  tab.onclick = () => {
    sort = tab.dataset.sort;
    document.querySelectorAll("[data-sort]").forEach((t) => t.setAttribute("aria-pressed", t === tab));
    renderWindow();
  };
});
$("lines").querySelectorAll("button").forEach((button) => {
  button.setAttribute("aria-label", `Copy: ${button.previousElementSibling.textContent}`);
  button.onclick = async () => {
    button.textContent = (await copyText(button.previousElementSibling.textContent)) ? "Copied" : "Try ⌘C";
    setTimeout(() => (button.textContent = "Copy"), 1500);
  };
});
["Kind regards,", "18 Harbour Road", "git status", "Your first copy goes on top"].forEach((text) => add(text, false));
