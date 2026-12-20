"use strict";
const $ = (id) => document.getElementById(id);
const all = (selector) => document.querySelectorAll(selector);
const paths = {
  users:
    "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2 M13 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0 M17 3.2a4 4 0 0 1 0 7.6 M22 21v-2a4 4 0 0 0-3-3.8",
  cube: "M12 2 3 7v10l9 5 9-5V7z M3 7l9 5 9-5 M12 12v10 M8 5l9 5",
  home: "M2 11l10-9 10 9 M5 9v12h5v-7h4v7h5V9",
  move: "M3 7h17l-4-4 M21 17H4l4 4",
  expand: "M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6",
  pause: "M8 5v14M16 5v14",
  play: "M6 4l13 8-13 8z",
  down: "M5 9l7 7 7-7",
  close: "M5 5l14 14 M5 19 19 5",
  info: "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0 M12 16v-5 M12 7v.3",
  gateway: "M9 3h6v5H9z M2 16h6v5H2z M16 16h6v5h-6z M12 8v4 M5 16v-4h14v4",
  ship: "M2 13l10-4 10 4-3 6-7-1-7 1z M5 11V5h14v6 M12 5V2 M12 10v7",
  north: "M12 2 3 21l9-5 9 5z",
  globe: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0 M2 12h20 M12 2q-9 10 0 20 9-10 0-20",
};
const icon = (name) =>
  '<svg aria-hidden="true" class="ico" viewBox="0 0 24 24"><path d="' + paths[name] + '"/></svg>';
all("[data-icon]").forEach((e) => (e.innerHTML = icon(e.dataset.icon)));
const esc = (value) =>
  String(value).replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c],
  );
const html = (id, markup) => {
  const e = $(id);
  if (e._last !== markup) {
    if (["gateway", "nodes", "stats"].includes(id) && e.childElementCount) {
      // Preserve button identity and keyboard focus while live values change.
      const next = document.createElement("template");
      next.innerHTML = markup;
      [...next.content.children].forEach((b, i) => {
        e.children[i].innerHTML = b.innerHTML;
      });
    } else e.innerHTML = markup;
    e._last = markup;
  }
};
const fmt = (n) => Number(n).toLocaleString("ru-RU", { maximumFractionDigits: 1 });
const time = (s) => new Date(s * 1000).toLocaleTimeString("ru-RU");
const elapsed = (ms) =>
  [Math.floor(ms / 3600000), Math.floor(ms / 60000) % 60, Math.floor(ms / 1000) % 60]
    .map((x) => String(x).padStart(2, "0"))
    .join(":");
const labels = { A: "Планета", B: "Причалы", C: "Паром", gateway: "Шлюз" };
const colors = { A: "green", B: "gold", C: "blue", gateway: "lilac" };
const parts = {
  wall: "Стена",
  floor: "Пол",
  roof: "Крыша",
  window: "Окно",
  door: "Проём",
  kit: "Комплект",
  scrap: "Материал",
};
const modes = { builder: "Стройка", relay: "Мастерская", tour: "Авторейс", test: "Проверка" };
const roles = ["A", "B", "C"];
const itemCount = (r) => r.bags + r.loose + r.cells;
let worlds = [],
  current = "",
  tab = "players",
  paused = false,
  sample = 0,
  lastSample = 0,
  broken = false;
let focusNode = "",
  activeSession;
const layers = { players: true, loose: true, parts: true };
const session = () => worlds.find((w) => w.id === current);
const scoped = (server) => !$("area").value || $("area").value === server;
const chip = (r) =>
  '<span class="chip ' + colors[r] + '"><b>' + esc(r) + "</b> " + labels[r] + "</span>";
const light = (n) =>
  n.status === "online"
    ? '<span class="light"><i></i>В сети</span>'
    : '<span class="light ' +
      (n.status === "offline" ? "bad" : "warn") +
      '"><i></i>' +
      { unknown: "Ожидание", delayed: "Задержка", offline: "Нет связи" }[n.status] +
      "</span>";
function metrics(w) {
  const values = Object.values(w.regions);
  const sum = (k) => values.reduce((total, r) => total + r[k], 0);
  const d = w.durations.map(Number).sort((a, b) => a - b);
  const cards = [
    [
      "Игроки",
      sum("players"),
      "Вне сети · " + fmt(w.players.length - sum("players")),
      "users",
      "green",
      "players",
    ],
    [
      "Предметы",
      sum("bags") + sum("loose") + sum("cells"),
      "В рюкзаках " + fmt(sum("bags")) + " · В мире " + fmt(sum("loose") + sum("cells")),
      "cube",
      "gold",
      "items",
    ],
    ["Постройки", sum("parts"), fmt(w.regions.C.parts) + " на пароме", "home", "lilac", "parts"],
    [
      "Переходы",
      w.moves,
      d.length
        ? "Медиана · " +
          fmt((d[Math.floor((d.length - 1) / 2)] + d[Math.floor(d.length / 2)]) / 2) +
          " мс"
        : "Между серверами",
      "move",
      "blue",
      "move",
    ],
  ];
  html(
    "stats",
    cards
      .map(
        ([title, n, caption, image, color, key]) =>
          '<button class="metric" data-card="' +
          key +
          '"><span><span class="label">' +
          title +
          '</span><span class="num">' +
          fmt(n) +
          "</span><small>" +
          caption +
          '</small></span><div class="badge ' +
          color +
          '">' +
          icon(image) +
          "</div></button>",
      )
      .join(""),
  );
}
function trend(records) {
  if (records.length < 2) return "";
  const a = records.slice(-40);
  const points = a
    .map((v, i) =>
      [(i * 60) / (a.length - 1), 21 - Math.min(20, Math.max(0, v - 20) * 1.3)].join(","),
    )
    .join(" ");
  return (
    '<svg class="trend" viewBox="0 0 60 24" aria-label="Частота симуляции"><polyline fill="none" stroke="#59e6be" stroke-width="1.6" points="' +
    points +
    '"/></svg>'
  );
}
function serverRow(s, role) {
  const n = s.servers[role],
    gateway = role === "gateway",
    r = s.world?.regions[role];
  const last = s.history.slice(-8);
  const rate = last.length ? fmt(last.reduce((sum, n) => sum + n, 0) / last.length) + " Гц" : "—";
  const summary = gateway
    ? "Порт " + s.port + " · " + (n.uptime ? rate : "—")
    : r
      ? r.players + " игр. · " + fmt(itemCount(r)) + " предм. · " + r.parts + " дет."
      : n.active == null
        ? "Нет снимка"
        : "Активных позиций · " + n.active;
  return (
    '<button class="server" data-role="' +
    role +
    '"><div class="badge ' +
    colors[role] +
    '">' +
    (gateway ? icon("gateway") : role) +
    '</div><div class="info"><strong>' +
    labels[role] +
    "</strong><small>" +
    summary +
    "</small></div>" +
    (gateway && n.uptime ? trend(s.history) : "") +
    '<div class="right">' +
    light(n) +
    "<small>" +
    (n.rtt == null ? "—" : fmt(n.rtt) + " мс") +
    "</small></div></button>"
  );
}
function renderServers(s) {
  const up = roles.filter((k) => s.servers[k].status === "online").length;
  $("up").textContent = up + " из 3 в сети";
  $("up").className = up === 3 ? "" : "warn";
  html("gateway", serverRow(s, "gateway"));
  html("nodes", roles.map((r) => serverRow(s, r)).join(""));
}
const xy = (x, z) => "translate(" + (297 + x * 17) + " " + (203 + z * 17) + ")";
function draw(w) {
  $("voyage").textContent =
    w.phase === "FLIGHT"
      ? "Паром в пути " + (w.heading === 1 ? "→" : "←")
      : w.ship < 9
        ? "Паром у западного причала"
        : "Паром у восточного причала";
  $("ferry").setAttribute("transform", xy(w.ship, 0));
  let things = "";
  for (const [id, kind, x, z, server, turn] of w.objects) {
    const loose = kind === "scrap" || kind === "kit";
    if (!(loose ? layers.loose : layers.parts)) continue;
    const tile = kind === "floor" || kind === "roof";
    const shape = loose
      ? '<rect x="-5" y="-5" width="10" height="10" rx="2" transform="rotate(45)" fill="#ffcb74" stroke="#684728" stroke-width="1.5"/>'
      : tile
        ? '<rect x="-16" y="-16" height="32" width="32" fill="#7754b7" fill-opacity=".65" stroke="#c3a2ff"/><path d="M-13 -11h26m-26 7h26m-26 7h26m-26 7h26" stroke="#c8aefa" opacity=".55"/>'
        : '<path d="' +
          (kind === "door" ? "M-17 0h7M10 0h7" : "M-17 0H17") +
          '" stroke="#d7baff" stroke-width="4"/>';
    things +=
      '<g transform="' +
      xy(x, z) +
      " rotate(" +
      turn * 90 +
      ')"><title>' +
      parts[kind] +
      " №" +
      esc(id) +
      " · " +
      esc(server) +
      "</title>" +
      shape +
      "</g>";
  }
  html("things", things);
  const groups = new Map();
  if (layers.players)
    for (const p of w.players.filter((p) => p.online)) {
      const key = w.players.length > 8 ? Math.round(p.x / 2) + "/" + Math.round(p.z / 2) : p.id;
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(p);
    }
  let markers = "";
  for (const group of groups.values()) {
    const p = group[0],
      color = p.id === "P2" ? "#82c7ff" : "#54ffd2";
    const label = group.length > 1 ? "×" + group.length : p.id;
    const sign = p.z < 0 ? -1 : 1;
    markers +=
      '<g transform="' +
      xy(p.x, p.z) +
      '"><title>' +
      group.map((a) => esc(a.id)).join(", ") +
      " · " +
      esc(p.server) +
      '</title><circle r="14" fill="' +
      color +
      '" opacity=".18"/><circle r="8" fill="' +
      color +
      '" stroke="#071822" stroke-width="2.5"/><path d="M0 ' +
      sign * 8 +
      "l16 " +
      sign * 10 +
      '" stroke="' +
      color +
      '"/><rect x="12" y="' +
      (sign * 20 - 11) +
      '" width="37" height="22" fill="#071823" stroke="' +
      color +
      '" rx="6"/><text x="30" y="' +
      (sign * 20 + 5) +
      '" text-anchor="middle" fill="' +
      color +
      '" font-size="14" font-weight="700">' +
      esc(label) +
      "</text></g>";
  }
  html("markers", markers);
}
function table(w) {
  all("[data-tab]").forEach((b) => b.classList.toggle("current", tab === b.dataset.tab));
  let head, rows;
  if (tab === "players") {
    head = ["Игрок", "Сервер", "Координаты X, Z", "Рюкзак", "Переходы"];
    rows = w.players
      .filter((p) => scoped(p.server))
      .map((p) => [
        '<span class="player ' +
          (!p.online ? "muted" : p.id === "P2" ? "blue" : "green") +
          '"><i></i>' +
          esc(p.id) +
          (p.online ? "" : " · вне сети") +
          "</span>",
        chip(p.server),
        '<span class="coord">' + p.x.toFixed(1) + "  /  " + p.z.toFixed(1) + "</span>",
        fmt(p.bag),
        fmt(p.moves),
      ]);
  } else if (tab === "items") {
    head = ["Сервер", "В рюкзаках", "Лежат в мире", "Ячейки вне сумок", "Всего"];
    rows = roles.filter(scoped).map((role) => {
      const r = w.regions[role];
      return [chip(role), fmt(r.bags), r.loose, r.cells, fmt(itemCount(r))];
    });
  } else {
    head = ["Деталь", "Сервер", "X", "Z", "Поворот"];
    rows = w.objects
      .filter((a) => !["kit", "scrap"].includes(a[1]) && scoped(a[4]))
      .map(([id, kind, x, z, s, t]) => [
        parts[kind] + " <small>№" + esc(id) + "</small>",
        chip(s),
        esc(x),
        esc(z),
        t * 90 + "°",
      ]);
  }
  html(
    "listing",
    "<thead><tr>" +
      head.map((t) => "<th>" + t + "</th>").join("") +
      "</tr></thead><tbody>" +
      (rows.length
        ? rows
            .map((row) => "<tr>" + row.map((c) => "<td>" + c + "</td>").join("") + "</tr>")
            .join("")
        : '<tr><td class="empty" colspan="5">Нет записей</td></tr>') +
      "</tbody>",
  );
}
const verbs = {
  build: "Установка",
  remove: "Разбор",
  craft: "Крафт",
  handle: "Подбор / сброс",
  give: "Передача",
  cell: "Груз",
  join: "Вход в мир",
  leave: "Выход из мира",
  launch: "Паром отправился",
  dock: "Паром прибыл",
  win: "Груз доставлен",
  reset: "Новый рейс",
};
function events(w) {
  let markup = "";
  for (const [, ts, kind, who, detail, server, ms] of w.events) {
    const cat =
      kind === "move"
        ? "move"
        : ["join", "leave"].includes(kind)
          ? "connection"
          : ["launch", "dock", "win", "reset"].includes(kind)
            ? "ferry"
            : "work";
    if ($("eventFilter").value && $("eventFilter").value !== cat) continue;
    const [color, image] = {
      move: ["blue", "move"],
      connection: ["green", "users"],
      ferry: ["green", "ship"],
      work: ["lilac", "cube"],
    }[cat];
    let text = cat === "move" ? esc(detail) + " → " + esc(server) : verbs[kind] || esc(kind);
    if (cat === "work" && kind !== "cell") text += " №" + esc(detail);
    markup +=
      '<div class="event"><time>' +
      time(ts) +
      '</time><span class="' +
      color +
      '">' +
      icon(image) +
      "</span>" +
      (who ? "<b>" + esc(who) + "</b>" : "") +
      " " +
      text +
      '<div class="spacer"></div><small>' +
      (cat === "move" ? fmt(ms) + " мс" : esc(server)) +
      "</small></div>";
  }
  html("events", markup || '<div class="empty">Пока нет событий</div>');
}
function showDetails(role) {
  focusNode = role;
  const s = session();
  $("dialogTitle").textContent = role
    ? labels[role] + " · " + (role === "gateway" ? "шлюз мира" : "сервер " + role)
    : "Как читать показатели";
  if (!role) {
    $("details").innerHTML =
      "<p><strong>Игроки.</strong> Подключённые клиенты. После выхода персонаж и его рюкзак остаются в мире до завершения сессии.</p><p><strong>Предметы.</strong> Содержимое рюкзаков, свободные предметы и энергоэлементы вне рюкзаков. Комплект из двух материалов считается одним предметом.</p><p><strong>Постройки.</strong> Количество установленных деталей. Они учитываются отдельно от предметов.</p><p><strong>Переходы.</strong> Завершённые смены сервера с начала сессии. Медиана рассчитана по последним 100 переходам.</p><p><strong>Серверы.</strong> Время ответа на опрос в мс включает ожидание обработки. Нажмите на сервер, чтобы увидеть его собственные данные. Если ответа нет 2,5 с, показатели скрываются.</p>";
  } else if (s) {
    const n = s.servers[role],
      r = s.world?.regions[role];
    const rows = [
      ["Состояние", light(n)],
      ["Время ответа", n.rtt == null ? "—" : fmt(n.rtt) + " мс"],
      ["Время работы", n.uptime ? elapsed(n.uptime) : "—"],
      ["Процесс Godot", n.pid ?? "—"],
    ];
    if (role === "gateway")
      rows.push(["Игровой порт", s.port], ["Шаг симуляции", s.world?.tick ?? "—"]);
    else
      rows.push(
        ["Игроки в сети", r?.players ?? "—"],
        ["Активные персонажи", n.active ?? "—"],
        ["Копии при передаче", n.shadow ?? "—"],
        ["Ожидают передачи", n.frozen ?? "—"],
        ["Предметы в активных рюкзаках", n.carried ?? "—"],
        ["Постройки", r?.parts ?? "—"],
      );
    html(
      "details",
      rows
        .map(
          ([key, v]) => '<div class="row"><span>' + key + "</span><strong>" + v + "</strong></div>",
        )
        .join("") +
        "<p>Шлюз учитывает каждого игрока один раз. Серверы отвечают независимо, поэтому при переходе их данные могут кратковременно различаться.</p>",
    );
  }
  if (!$("dialog").open) $("dialog").showModal();
}
function status(text, tone = "") {
  $("live").className = "state " + tone;
  html("live", "<i></i>" + text);
}
function render() {
  if (!paused && !broken && worlds.length && !session()) current = worlds[0].id;
  const s = session(),
    w = s?.world;
  if (activeSession !== s?.id) {
    activeSession = s?.id;
    $("area").value = "";
    $("eventFilter").value = "";
    tab = "players";
    if (focusNode) $("dialog").close();
  }
  const stale = broken || (!paused && sample && Date.now() / 1000 - sample > 3);
  const text = stale
    ? "Сборщик недоступен. Повторяем подключение."
    : paused
      ? "Обновление приостановлено. На экране снимок на " + time(sample) + "."
      : s && !w
        ? "Шлюз не отвечает. Счётчики скрыты до следующего снимка."
        : s && Object.values(s.servers).some((n) => n.status !== "online")
          ? "Некоторые серверы не ответили вовремя. Проверьте состояние узлов."
          : "";
  $("alert").textContent = text;
  $("alert").hidden = !text;
  if (paused) status("Пауза", "warn");
  else if (stale) status("Нет связи", "bad");
  else if (!s) status("Ожидание", "warn");
  else if (Object.values(s.servers).every((n) => n.status === "offline" || n.status === "unknown"))
    status("Нет связи", "bad");
  else if (text) status("Частично", "warn");
  else status("В сети");
  html(
    "choose",
    worlds
      .map(
        (item) =>
          '<option value="' +
          esc(item.id) +
          '">' +
          esc(item.name) +
          " · " +
          modes[item.mode] +
          " · " +
          item.port +
          "</option>",
      )
      .join(""),
  );
  $("choose").value = current;
  $("choose").disabled = !s;
  $("title").textContent = s?.name || "Миры";
  $("mode").textContent = s ? modes[s.mode] : "";
  $("mode").hidden = !s;
  $("clock").textContent = sample ? time(sample) : "";
  $("session").textContent = s
    ? "Время работы   " + (s.servers.gateway.uptime ? elapsed(s.servers.gateway.uptime) : "—")
    : "";
  $("stamp").textContent = "Миров · " + worlds.filter((i) => i.world).length + "   /   Опрос 0,5 с";
  $("empty").hidden = !!s || !!stale;
  $("content").hidden = !s || !!stale;
  if ((!w || stale) && $("mapPanel").classList.contains("full")) toggleMap();
  if (!s || stale) {
    if (focusNode) $("dialog").close();
    return;
  }
  renderServers(s);
  for (const e of all("#stats,.map,.inventory,.events")) e.hidden = !w;
  if (w) {
    metrics(w);
    draw(w);
    table(w);
    events(w);
  }
  if (focusNode && $("dialog").open) showDetails(focusNode);
}
async function poll() {
  if (paused) return;
  try {
    const response = await fetch("/api/worlds", { signal: AbortSignal.timeout(2200) });
    if (!response.ok) throw new Error();
    const body = await response.json();
    if (paused || body.sample < lastSample) return;
    worlds = body.worlds;
    sample = lastSample = body.sample;
    broken = false;
  } catch {
    broken = true;
  }
  render();
}
function toggleMap() {
  const on = $("mapPanel").classList.toggle("full");
  $("expand").setAttribute("aria-expanded", String(on));
  $("expand").setAttribute("aria-label", on ? "Свернуть карту" : "Развернуть карту");
  $("expand").title = $("expand").getAttribute("aria-label");
  $("expand").innerHTML = icon(on ? "close" : "expand");
}
$("expand").onclick = toggleMap;
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && !$("dialog").open && $("mapPanel").classList.contains("full"))
    toggleMap();
});
$("pause").innerHTML = icon("pause");
$("pause").onclick = () => {
  paused = !paused;
  $("pause").innerHTML = icon(paused ? "play" : "pause");
  $("pause").title = paused ? "Возобновить обновление" : "Приостановить обновление";
  $("pause").setAttribute("aria-label", $("pause").title);
  if (paused) render();
  else poll();
};
$("help").onclick = () => {
  $("details")._last = "";
  showDetails("");
};
$("close").onclick = () => $("dialog").close();
$("dialog").onclose = () => (focusNode = "");
$("choose").onchange = (e) => {
  current = e.target.value;
  render();
};
$("area").onchange = $("eventFilter").onchange = render;
document.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b) return;
  const d = b.dataset;
  if (d.role) showDetails(d.role);
  if (d.tab) {
    tab = d.tab;
    render();
  }
  if (d.layer) {
    layers[d.layer] = !layers[d.layer];
    b.setAttribute("aria-pressed", String(layers[d.layer]));
    render();
  }
  if (d.card) {
    if (d.card === "move") $("eventFilter").value = "move";
    else {
      tab = d.card;
      $("area").value = "";
    }
    render();
    document
      .querySelector(d.card === "move" ? ".events" : ".inventory")
      .scrollIntoView({ block: "nearest", behavior: "smooth" });
  }
});
poll();
setInterval(poll, 500);
