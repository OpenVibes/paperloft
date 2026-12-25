(() => {
  const $ = s => document.querySelector(s);
  document.documentElement.classList.add("js");
  const calm = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Copy buttons
  document.querySelectorAll(".cmd").forEach(box => {
    const b = document.createElement("button");
    b.type = "button"; b.textContent = "Copy";
    b.addEventListener("click", async () => {
      try { await navigator.clipboard.writeText(box.querySelector("pre").textContent); b.textContent = "Copied"; }
      catch { getSelection().selectAllChildren(box.querySelector("pre")); b.textContent = "Selected"; }
      setTimeout(() => { b.textContent = "Copy"; }, 1600);
    });
    box.append(b);
  });
  if (!$("#try")) return;

  // Covers: the real ones from the app. y = the height that must stay in view.
  const covers = [["tiles", "Tiles"], ["ribbons", "Ribbons"], ["facets", "Facets"], ["blocks", "Blocks"], ["overprint", "Overprint"], ["arches", "Arches"],
    ["ridges", "Ridges"], ["dunes", "Dunes"], ["pines", "Pines"], ["harbour", "Harbour"], ["valley", "Valley"], ["poppies", "Poppies"],
    ["saturn", "Saturn"], ["eclipse", "Eclipse"], ["earthrise", "Earthrise"], ["nebula", "Nebula"], ["spiral", "Spiral"], ["starchart", "Star chart"]];
  const swatches = $("#swatches");
  function put(box, src, x) {
    const img = new Image(); img.alt = ""; img.src = src;
    img.decode().catch(() => {}).then(() => {
      box.style.setProperty("--x", x); img.className = "in"; box.append(img);
      setTimeout(() => { while (box.children.length > 1 && box.lastChild === img) box.firstChild.remove(); }, calm ? 0 : 750);
    });
  }
  covers.forEach(([id, name], i) => {
    const b = document.createElement("button");
    b.type = "button"; b.title = name; b.setAttribute("aria-label", name + " cover");
    b.setAttribute("aria-pressed", id === "harbour");
    b.style.backgroundImage = `url(images/covers/${id}-thumb.webp)`;
    b.addEventListener("click", () => {
      if (b.getAttribute("aria-pressed") === "true") return;
      swatches.querySelectorAll("button").forEach(o => o.setAttribute("aria-pressed", o === b));
      $("#cover-name").textContent = "Cover: " + name;
      const r = b.getBoundingClientRect();
      put($("#cover"), `images/covers/${id}.webp`, r.left + r.width / 2 + "px");
      if (online) put($("#p-cover"), `images/covers/${id}.webp`, "50%"); else waitingCover = id;
    });
    swatches.append(b);
  });

  // One list, two devices, a small three-way merge.
  let online = true, waitingCover = null, next = 4;
  const clone = l => l.map(i => ({ ...i }));
  let page = [{ id: 1, text: "Move the notes onto my own server", done: true }, { id: 2, text: "Tick this and watch the phone", done: false },
    { id: 3, text: "Take the phone offline, then change both", done: false }];
  let phone = clone(page), base = clone(page), fresh = new Set();
  const status = $("#p-status");
  function draw(el, list, mine) {
    el.replaceChildren(...list.map(item => {
      const li = document.createElement("li"), b = document.createElement("button"), s = document.createElement("span");
      li.className = (item.done ? "done " : "") + (fresh.has(mine + item.id) ? "fresh" : "");
      b.type = "button"; b.setAttribute("role", "checkbox"); b.setAttribute("aria-checked", item.done); b.setAttribute("aria-label", item.text);
      s.textContent = item.text;
      b.addEventListener("click", () => { item.done = !item.done; changed(mine); el.children[list.indexOf(item)].firstChild.focus({ preventScroll: true }); });
      li.append(b, s); return li;
    }));
  }
  const changes = (l) => l.filter(i => { const b = base.find(x => x.id === i.id); return !b || b.done !== i.done; });
  function render() { draw($("#list-page"), page, "page"); draw($("#list-phone"), phone, "phone"); fresh.clear(); }
  function merge() {
    const a = changes(page), b = changes(phone);
    const out = clone(base);
    for (const c of [...a, ...b]) { const o = out.find(x => x.id === c.id); if (o) o.done = c.done; else out.push({ ...c }); }
    b.forEach(c => fresh.add("page" + c.id)); a.forEach(c => fresh.add("phone" + c.id));
    page = clone(out); phone = clone(out); base = out;
    return [a.length, b.length];
  }
  let timer;
  function changed() {
    clearTimeout(timer);
    if (online) { render(); status.textContent = "Syncing"; timer = setTimeout(() => { merge(); render(); status.textContent = "Synced just now"; }, calm ? 0 : 350); return; }
    render(); say();
  }
  function say() {
    const n = changes(phone).length;
    status.textContent = "Offline. " + (n ? n + (n === 1 ? " change" : " changes") + " saved here" : "Still works");
  }
  $("#add").addEventListener("submit", e => {
    e.preventDefault();
    const t = $("#add-text").value.trim(); if (!t) return;
    if (page.length >= 6) page.splice(page.findIndex(i => i.id > 3), 1), base = base.filter(i => page.some(p => p.id === i.id)), phone = phone.filter(i => page.some(p => p.id === i.id));
    page.push({ id: next++, text: t, done: false }); $("#add-text").value = ""; changed();
  });
  const wifi = $("#wifi");
  wifi.addEventListener("click", () => {
    online = !online; clearTimeout(timer);
    wifi.setAttribute("aria-checked", online);
    wifi.lastElementChild.textContent = online ? "Phone is online" : "Phone is offline";
    status.classList.toggle("off", !online);
    if (!online) { merge(); render(); say(); return; }
    const [a, b] = merge(); render();
    if (waitingCover) { put($("#p-cover"), `images/covers/${waitingCover}.webp`, "50%"); waitingCover = null; }
    status.textContent = a && b ? `Merged ${b} from here, ${a} from the page` : "Synced just now";
  });
  render();

  // Mac, browser, Ask AI
  const tabs = [...document.querySelectorAll("[role=tab]")];
  const pick = t => tabs.forEach(o => {
    const on = o === t; o.setAttribute("aria-selected", on); o.tabIndex = on ? 0 : -1;
    document.getElementById(o.getAttribute("aria-controls")).hidden = !on;
  });
  tabs.forEach((t, i) => {
    t.addEventListener("click", () => pick(t));
    t.addEventListener("keydown", e => {
      const d = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0; if (!d) return;
      const n = tabs[(i + d + tabs.length) % tabs.length]; pick(n); n.focus();
    });
  });
  pick(tabs[0]);

  // Page history
  const versions = [
    ["Sunday, you", ["75% water. Too sticky."]],
    ["Tuesday, phone", ["75% water, a longer rest."]],
    ["Friday, you", ["75% water, a longer rest, and finally an open crumb."]],
    ["Friday, Claude", ["75% water, a longer rest, and finally an open crumb.", "Bake 20 minutes with the lid on, 22 without."]],
    ["Now", ["75% water, a longer rest, and finally an open crumb.", "Bake 20 minutes with the lid on, 22 without.", "Next time: a pinch more salt."]]];
  const range = $("#hist-range"), when = $("#hist-when"), restore = $("#hist-restore");
  let undo = null;
  function show() {
    const v = versions[range.value], before = range.value > 0 ? versions[range.value - 1][1] : [];
    $("#hist-text").replaceChildren(...v[1].map(t => {
      const p = document.createElement("p"), s = document.createElement("span");
      s.textContent = t; if (!before.includes(t) && +range.value < range.max) s.className = "was";
      p.append(s); return p;
    }));
    when.textContent = v[0]; range.setAttribute("aria-valuetext", v[0]);
    restore.textContent = undo && +range.value === +range.max ? "Undo" : "Restore";
    restore.disabled = +range.value === +range.max && !undo;
  }
  range.addEventListener("input", show);
  restore.addEventListener("click", () => {
    if (+range.value === +range.max) { versions[range.max][1] = undo; undo = null; }
    else { undo = versions[range.max][1]; versions[range.max][1] = versions[range.value][1]; range.value = range.max; }
    show();
  });
  show();

  // Claude
  const asks = [
    { t: [["you", "Add bread to my groceries"], ["tool", "search_notes", "groceries"], ["tool", "edit_page", "Groceries"], ["out", "Added “Sourdough bread” under Basil."]], s: $("#sheet").innerHTML },
    { t: [["you", "Compare the two flats in a table"], ["tool", "read_page", "Flat hunting"], ["tool", "create_table", "Flat hunting"], ["out", "Added a table with rent, size and commute for both."]],
      s: `<p class="sheet-title">🔑 Flat hunting</p><table class="fresh-block"><tr><th></th><th>Mill Lane</th><th>Canal Street</th></tr><tr><th>Rent</th><td>920</td><td>1,050</td></tr><tr><th>Size</th><td>48 m²</td><td>55 m²</td></tr><tr><th>To work</th><td>25 min</td><td>12 min</td></tr></table>` },
    { t: [["you", "Which plants need water today?"], ["tool", "ask_notes", "plants to water today"], ["out", "The tomatoes. Your Watering page says every morning. Herbs had theirs yesterday, so they can wait until tomorrow."]],
      s: `<p class="sheet-title">💧 Watering</p><p class="para"><span class="fresh-block">Tomatoes every morning,</span> herbs every second day.</p><ul class="todos plain"><li class="done"><i></i><span>Herbs, yesterday</span></li><li><i></i><span>Tomatoes, today</span></li></ul>` }];
  let run = 0;
  function play(n) {
    const me = ++run, a = asks[n], term = $("#term"), sheet = $("#sheet");
    document.querySelectorAll("[data-ask]").forEach(b => b.setAttribute("aria-pressed", +b.dataset.ask === n));
    const lines = a.t.map(([k, x, y]) => {
      const p = document.createElement("p"); p.className = "t-" + k + " step";
      if (k === "tool") { const b = document.createElement("b"); b.textContent = x; p.append(b, " " + y); } else p.textContent = x;
      return p;
    });
    term.replaceChildren(lines[0]);
    lines.slice(1).forEach((p, i) => setTimeout(() => {
      if (me !== run) return;
      term.append(p); if (i === lines.length - 2) sheet.innerHTML = a.s;
    }, calm ? 0 : 450 * (i + 1)));
  }
  document.querySelectorAll("[data-ask]").forEach(b => b.addEventListener("click", () => play(+b.dataset.ask)));

  // Film
  const stage = $("#film-stage"), video = $("#film-video");
  const fail = () => { stage.classList.remove("playing"); $("#film-err").hidden = false; };
  video.controls = false;
  $("#film-play").addEventListener("click", () => { video.controls = true; video.play().catch(fail); });
  video.addEventListener("play", () => stage.classList.add("playing"));
  video.addEventListener("ended", () => { video.controls = false; stage.classList.remove("playing"); });
  video.querySelector("source").addEventListener("error", fail);
})();
