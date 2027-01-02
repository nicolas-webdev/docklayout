{
  // Tiles are drawn for this page. They stand for kinds of apps, not for real ones.
  const line = 'stroke="#45220b" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"';
  const art = {
    mail: ["#7cc8ff", `<path d="M11 16h26v17H11z" fill="#fff" ${line}/><path d="m12 17 12 9 12-9" fill="none" ${line}/>`],
    calendar: ["#fff", `<path d="M2 15V12a9 9 0 0 1 9-9h26a9 9 0 0 1 9 9v3z" fill="#ef4b24"/><g fill="#45220b"><circle cx="14" cy="24" r="2.6"/><circle cx="24" cy="24" r="2.6"/><circle cx="34" cy="24" r="2.6"/><circle cx="14" cy="34" r="2.6"/></g><circle cx="24" cy="34" r="4.4" fill="#ffca16" ${line}/>`],
    notes: ["#ffda25", `<path d="M13 11h22v19l-7 7H13z" fill="#fffbe6" ${line}/><path d="M35 30h-7v7M18 18h12M18 24h8" fill="none" ${line}/>`],
    terminal: ["#1b2b74", `<path d="m12 16 8 8-8 8M24 33h12" fill="none" stroke="#fff3a6" stroke-width="3.6" stroke-linecap="round" stroke-linejoin="round"/>`],
    web: ["#48c9b0", `<circle cx="24" cy="24" r="13" fill="#eafff9" ${line}/><path d="M11 24h26M24 11c-8 8-8 18 0 26 8-8 8-18 0-26" fill="none" ${line}/>`],
    chat: ["#8ddb5c", `<path d="M24 12c9 0 15 5 15 11s-6 11-15 11c-2 0-4 0-6-1l-7 4 2-7c-3-2-4-4-4-7 0-6 6-11 15-11Z" fill="#fff" ${line}/>`],
    music: ["#ff7d5c", `<path d="M19 33V14l15-3v18" fill="none" ${line}/><ellipse cx="15" cy="33" rx="4.6" ry="3.8" fill="#fff" ${line}/><ellipse cx="30" cy="29.5" rx="4.6" ry="3.8" fill="#fff" ${line}/>`],
    game: ["#b79bff", `<path d="M15 16h18c5 0 8 5 8 11 0 7-6 8-9 3H16c-3 5-9 4-9-3 0-6 3-11 8-11Z" fill="#fff" ${line}/><path d="M16 20v6m-3-3h6" fill="none" ${line}/><circle cx="32" cy="23" r="2.6" fill="#ef4b24"/>`],
    film: ["#ff9fc0", `<rect x="9" y="13" width="30" height="22" rx="4" fill="#fff" ${line}/><path d="m21 19 8 5-8 5z" fill="#ef4b24" ${line}/>`],
    photo: ["#bfe6ff", `<path d="M8 35 18 21l7 8 5-5 10 11z" fill="#3fae7c" ${line}/><circle cx="32" cy="15" r="4.4" fill="#ffca16" ${line}/>`],
    book: ["#e9c79b", `<path d="M24 16c-4-3-9-3-14-2v20c5-1 10-1 14 2 4-3 9-3 14-2V14c-5-1-10-1-14 2v20" fill="#fff" ${line}/>`],
    folder: [null, `<path d="M4 14c0-3 2-4 4-4h10l5 5h17c3 0 4 2 4 4v17c0 3-2 4-4 4H8c-3 0-4-2-4-4z" fill="#5f9bff" ${line}/><path d="M4 22h40" fill="none" ${line}/>`],
  };
  const tile = (id) => {
    const [fill, drawing] = art[id];
    const plate = fill ? `<rect x="1.5" y="1.5" width="45" height="45" rx="11" fill="${fill}"/>` : "";
    const rim = fill ? `<rect x="1.5" y="1.5" width="45" height="45" rx="11" fill="none" ${line}/>` : "";
    return `<svg viewBox="0 0 48 48" aria-hidden="true">${plate}${drawing}${rim}</svg>`;
  };

  const ja = document.documentElement.lang === "ja";
  const text = ja
    ? {
        save: "現在の Dock を保存…", undo: "直前の切り替えを取り消す", name: "レイアウトの名前", ok: "保存",
        hint: "この Dock は絵です。タイルをドラッグして並べ替え、保存して切り替えてみてください。",
        bad: "名前に使えるのは、半角英数字と . _ - です。", taken: "その名前はもうあります。",
        now: (name) => `${name} に切り替えました`, saved: (name) => `${name} を保存しました`, undone: "元の Dock に戻しました",
        copied: "コピーしました", copy: "コピー", move: "左右の矢印キーで移動",
        apps: { mail: "メール", calendar: "カレンダー", notes: "メモ", terminal: "ターミナル", web: "ブラウザ", chat: "チャット", music: "音楽", game: "ゲーム", film: "映画", photo: "写真", book: "本", folder: "フォルダ" },
      }
    : {
        save: "Save Current Dock…", undo: "Undo Last Switch", name: "Layout name", ok: "Save",
        hint: "This Dock is a drawing. Drag its tiles around, save the row, then switch.",
        bad: "Use letters, numbers, and . _ - only.", taken: "That name is taken.",
        now: (name) => `Switched to ${name}`, saved: (name) => `Saved ${name}`, undone: "Put back the Dock you had",
        copied: "Copied", copy: "Copy", move: "Use the left and right arrow keys to move it",
        apps: { mail: "Mail", calendar: "Calendar", notes: "Notes", terminal: "Terminal", web: "Browser", chat: "Chat", music: "Music", game: "Game", film: "Movies", photo: "Photos", book: "Books", folder: "Folder" },
      };

  // "|" is a spacer. "/" is the line before folders and stacks.
  const layouts = [
    ["Focus", ["notes", "|", "music"]],
    ["Weekend", ["game", "film", "music", "|", "photo", "book", "/", "folder"]],
    ["Work", ["mail", "calendar", "chat", "|", "terminal", "web", "notes", "/", "folder"]],
  ];
  let dock = [...layouts[2][1]];
  const before = [];
  const same = (a, b) => a.join() === b.join();
  const fixed = (id) => id === "|" || id === "/";

  const list = document.querySelector("#dock");
  const raft = document.querySelector(".raft");
  const duck = document.querySelector(".duck");
  const menu = document.querySelector("#menu");
  const said = document.querySelector("#said");

  menu.innerHTML = `<div id="rows" role="group"></div><hr>
    <button type="button" id="save">${text.save}</button>
    <form id="naming" hidden><input id="layout-name" aria-label="${text.name}" placeholder="${text.name}" maxlength="18" autocomplete="off" autocapitalize="off" spellcheck="false"><button>${text.ok}</button></form>
    <button type="button" id="undo">${text.undo}</button><hr>
    <p class="hint" id="hint">${text.hint}</p>`;
  const rows = menu.querySelector("#rows");
  const naming = menu.querySelector("#naming");
  const field = menu.querySelector("#layout-name");
  const undo = menu.querySelector("#undo");
  const hint = menu.querySelector("#hint");

  const drawDock = () => {
    list.innerHTML = dock
      .map((id, at) =>
        id === "|" ? '<li class="gap" aria-hidden="true"></li>'
        : id === "/" ? '<li class="rule" aria-hidden="true"></li>'
        : `<li data-at="${at}" tabindex="0" aria-label="${text.apps[id]}. ${text.move}">${tile(id)}</li>`)
      .join("");
  };
  const drawMenu = () => {
    rows.innerHTML = layouts
      .map(([name, row], at) =>
        `<button type="button" role="menuitemradio" aria-checked="${same(row, dock)}" data-layout="${at}"><span class="minis">${row.filter((id) => !fixed(id)).slice(0, 4).map(tile).join("")}</span><span></span></button>`)
      .join("");
    // Names are typed by the visitor, so they go in as text.
    rows.querySelectorAll("button").forEach((button, at) => { button.lastElementChild.textContent = layouts[at][0]; });
    undo.disabled = before.length === 0;
  };

  // The real Dock also disappears for a moment while it restarts.
  let busy;
  const change = (next, message) => {
    clearTimeout(busy);
    dock = next;
    drawMenu();
    raft.classList.add("under");
    duck.classList.remove("bob");
    void duck.getBoundingClientRect();
    duck.classList.add("bob");
    busy = setTimeout(() => {
      drawDock();
      raft.classList.remove("under");
      said.textContent = message;
    }, matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 420);
  };

  rows.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button) return;
    const at = Number(button.dataset.layout);
    const [name, row] = layouts[at];
    if (same(row, dock)) return;
    before.push(dock);
    before.splice(0, before.length - 10);
    change([...row], text.now(name));
    rows.children[at].focus({ preventScroll: true });
  });
  undo.addEventListener("click", () => change(before.pop(), text.undone));
  menu.querySelector("#save").addEventListener("click", () => {
    naming.hidden = !naming.hidden;
    if (!naming.hidden) field.focus({ preventScroll: true });
  });
  naming.addEventListener("submit", (event) => {
    event.preventDefault();
    const name = field.value.trim();
    const problem = !/^[A-Za-z0-9._-]+$/.test(name) ? text.bad
      : layouts.some(([other]) => other.toLowerCase() === name.toLowerCase()) ? text.taken : "";
    hint.textContent = said.textContent = problem || text.saved(name);
    if (problem) return;
    layouts.push([name, [...dock]]);
    layouts.sort(([a], [b]) => a.localeCompare(b));
    field.value = "";
    naming.hidden = true;
    drawMenu();
  });

  const move = (from, step) => {
    const to = from + step;
    if (to < 0 || to >= dock.length || dock[to] === "/" || dock[from] === "folder") return from;
    dock = [...dock];
    [dock[from], dock[to]] = [dock[to], dock[from]];
    drawDock();
    drawMenu();
    return to;
  };
  list.addEventListener("keydown", (event) => {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
    const item = event.target.closest("li[data-at]");
    if (!step || !item) return;
    event.preventDefault();
    const at = move(Number(item.dataset.at), step);
    list.children[at].focus({ preventScroll: true });
  });
  let held = -1;
  list.addEventListener("pointerdown", (event) => {
    const item = event.target.closest("li[data-at]");
    if (!item || event.button) return;
    held = Number(item.dataset.at);
    item.classList.add("held");
    list.setPointerCapture(event.pointerId);
  });
  list.addEventListener("pointermove", (event) => {
    if (held < 0) return;
    const left = list.children[held - 1]?.getBoundingClientRect();
    const right = list.children[held + 1]?.getBoundingClientRect();
    const step = left && event.clientX < left.left + left.width / 2 ? -1 : right && event.clientX > right.left + right.width / 2 ? 1 : 0;
    if (!step) return;
    held = move(held, step);
    list.children[held].classList.add("held");
  });
  const drop = () => {
    list.children[held]?.classList.remove("held");
    held = -1;
  };
  list.addEventListener("pointerup", drop);
  list.addEventListener("pointercancel", drop);

  // The drawings further down use the same tiles.
  const place = (selector, row) => {
    const target = document.querySelector(selector);
    target.innerHTML = row.map((id) => id === "|" ? '<span class="gap"></span>' : id === "/" ? '<span class="rule"></span>' : tile(id)).join("");
  };
  place("#strip", ["mail", "calendar", "chat", "|", "terminal", "web", "notes", "/", "folder"]);
  const earlier = [["notes", "music"], ["game", "film", "music"], ["mail", "web", "chat", "notes"], ["photo", "book", "music", "film", "web"], ["mail", "calendar", "chat", "terminal", "web", "notes"]];
  document.querySelector("#pile").innerHTML = earlier.map((row, at) => `<li style="opacity:${(0.44 + at * 0.14).toFixed(2)}">${row.map(tile).join("")}</li>`).join("");

  document.querySelectorAll("[data-copy]").forEach((button) => {
    button.textContent = text.copy;
    button.hidden = false;
    button.addEventListener("click", async () => {
      await navigator.clipboard.writeText(button.dataset.copy);
      button.textContent = said.textContent = text.copied;
      setTimeout(() => { button.textContent = text.copy; }, 1600);
    });
  });

  drawDock();
  drawMenu();
}
