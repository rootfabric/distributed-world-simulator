"use strict";

// The gateway snapshot describes ownership. Only a worker can report its
// physical slots, including a shadow and a frozen slot during the same handoff.
const inspector = (() => {
  let section = "actors",
    lastRole = "";
  const value = (v, unit = "") => (v == null ? "—" : fmt(v) + unit);
  const coords = (p) => p.x.toFixed(1) + " / " + p.z.toFixed(1);
  const endpoint = (k) =>
    '<span class="chip ' +
    colors[k] +
    '" title="' +
    labels[k] +
    '">' +
    k +
    '<span class="regionName"> ' +
    labels[k] +
    "</span></span>";
  function graph(history) {
    if (!history || history.length < 2) return "";
    const scale = Math.max(25, ...history);
    const points = history
      .map((v, i) => [(i * 100) / (history.length - 1), 26 - (v * 24) / scale].join(","))
      .join(" ");
    return `<svg class="loadGraph" viewBox="0 0 100 28" aria-label="История нагрузки процессора"><polygon points="0,28 ${points} 100,28" fill="#59e6be1a"/><polyline points="${points}" stroke="#59e6be" fill="none" stroke-width="1.5"/></svg>`;
  }
  function meter(title, metric, suffix, extra = "") {
    return `<div><small>${title}</small><strong>${value(metric, suffix)}</strong>${extra}</div>`;
  }
  function display(head, rows, empty, note) {
    const line = (cells, tag) =>
      "<tr>" + cells.map((c) => `<${tag}>${c}</${tag}>`).join("") + "</tr>";
    const body = rows.length
      ? rows.map((c) => line(c, "td")).join("")
      : `<tr><td class="noRows" colspan="${head.length}">${empty}</td></tr>`;
    html("nodeTable", "<thead>" + line(head, "th") + "</thead><tbody>" + body + "</tbody>");
    $("nodeHint").textContent = note;
  }
  function summary(pairs) {
    html(
      "nodeTotals",
      pairs.map(([label, num]) => `<span>${label} <b>${value(num)}</b></span>`).join(""),
    );
  }
  function players(w, n, role) {
    const gw = role === "gateway";
    const here = w?.players.filter((p) => gw || p.server === role);
    const online = here?.filter((p) => p.online).length;
    const roster = new Map(w?.players.map((p) => [p.id, p]));
    const actors = gw ? w?.players : n.actors;
    const status = {
      active: '<span class="green">Активен</span>',
      shadow: '<span class="blue">Проекция</span>',
      frozen: '<span class="gold">Заморожен</span>',
    };
    if (gw)
      summary([
        ["В сети", online],
        ["Персонажи", here?.length],
        ["Переходы", w?.moves],
        ["Шаг", w?.tick],
      ]);
    else
      summary([
        ["В сети", online],
        ["Активны", n.active],
        ["Проекции", n.shadow],
        ["Заморожены", n.frozen],
        ["В активных рюкзаках", n.carried],
      ]);
    const rows = (actors || []).map((p) => {
      const owner = roster.get(p.id);
      const connected = owner
        ? owner.online
          ? '<span class="green">В сети</span>'
          : "Вне сети"
        : "—";
      return [
        "<b>" + esc(p.id) + "</b>",
        connected,
        gw ? endpoint(p.server) : status[p.phase],
        coords(p),
        value(p.bag),
        value(gw ? p.moves : p.epoch),
      ];
    });
    const empty = actors
      ? "На сервере сейчас нет персонажей"
      : n.pid && !gw
        ? "Для списка персонажей обновите игровой процесс до R8"
        : "Нет ответа от сервера";
    display(
      [
        "Игрок",
        "Связь",
        gw ? "Владелец" : "Состояние",
        "X / Z",
        "Рюкзак",
        gw ? "Переходы" : "Эпоха",
      ],
      rows,
      empty,
      gw
        ? "Шлюз показывает одного владельца каждого персонажа. Вышедший игрок сохраняет свой рюкзак."
        : "Состояния взяты с сервера, подключение — со шлюза. Эпоха растёт при смене владельца. Копии не добавляются к итогу мира.",
    );
  }
  function copies(w, n, role) {
    const view = w?.projections;
    const gw = role === "gateway";
    const concerns = (p) => gw || p.source === role || p.target === role;
    const present = view?.current.filter(concerns);
    const past = view?.recent.filter(concerns);
    const links = view?.links;
    if (view) {
      const others = gw ? roles : roles.filter((k) => k !== role);
      const totals = others.map((k) => {
        const out = gw ? roles.reduce((v, r) => v + (links[k + r] || 0), 0) : links[role + k] || 0;
        const incoming = gw
          ? roles.reduce((v, r) => v + (links[r + k] || 0), 0)
          : links[k + role] || 0;
        const first = gw ? k + " отдал" : role + " → " + k;
        const second = gw ? "принял" : k + " → " + role;
        return `<span class="flow">${first} <b>${fmt(out)}</b> <i></i> ${second} <b>${fmt(incoming)}</b></span>`;
      });
      html("nodeTotals", `<span>В передаче <b>${present.length}</b></span>` + totals.join(""));
    } else
      summary([
        ["Копии на сервере", n.shadow],
        ["Получено за сеанс", n.received],
      ]);
    const row = (p, live) => [
      time(p.ts),
      "<b>" + esc(p.id) + "</b>",
      endpoint(p.source) + " → " + endpoint(p.target),
      fmt(p.bag),
      live ? '<span class="gold">Передача</span>' : '<span class="green">Завершена</span>',
      live ? "—" : value(p.ms, " мс"),
    ];
    const rows = view
      ? [...present.map((p) => row(p, true)), ...past.map((p) => row(p, false))]
      : [];
    display(
      ["Время", "Игрок", "Маршрут", "Рюкзак", "Стадия", "Переход"],
      rows,
      !w
        ? "Нет связи со шлюзом"
        : !view
          ? "Для журнала проекций требуется шлюз R8"
          : "В последних передачах этот сервер не участвовал",
      (gw ? "" : "Регион принял копий за сеанс — " + value(n.received) + ". ") +
        "Шлюз учитывает подтверждённые копии по направлениям. В таблице видны текущие передачи и последние 32 перехода мира. Копия становится активной у соседа.",
    );
  }
  function objects(w, role) {
    const match = (k) => role === "gateway" || k === role;
    const regions = roles.filter(match);
    const sum = (k) => (w ? regions.reduce((v, r) => v + w.regions[r][k], 0) : null);
    summary([
      ["В рюкзаках", sum("bags")],
      ["Свободно", sum("loose")],
      ["Энергоэлементы вне рюкзаков", sum("cells")],
      ["Детали", sum("parts")],
    ]);
    const rows = (w?.objects || [])
      .filter((o) => match(o[4]))
      .map(([id, kind, x, z, server]) => [
        "№" + fmt(id),
        parts[kind] || esc(kind),
        endpoint(server),
        ["kit", "scrap"].includes(kind) ? "Свободен" : "Установлено",
        coords({ x, z }),
      ]);
    display(
      ["Объект", "Тип", "Регион", "Состояние", "X / Z"],
      rows,
      w ? "Нет свободных предметов и построек" : "Нет связи со шлюзом",
      "Шлюз относит предметы и постройки к региону по положению. Рюкзаки и энергоэлементы учтены в счётчиках. Предметы на палубе следуют за паромом.",
    );
  }
  function depot(w, role) {
    const regions = new Map(w.objects.map(o => [o[0], o[4]]));
    const here = w.fabric.parts.filter(p => role === "gateway" || regions.get(p.id) === role);
    const status = { ok: "Исправен", warning: "У предела", overload: "Перегрузка",
      damaged: "Повреждён", broken: "Сломан" };
    const sum = key => here.reduce((v, p) => v + p[key], 0);
    summary([["Помосты", here.length], ["Груз, кг", sum("stored_kg") + sum("loose_kg")],
      ["Поломки", sum("breaks")], ["Ремонты", sum("repairs")]]);
    display(["Помост", "Тара", "Игроки, кг", "На полу, кг", "Нагрузка / предел, Н", "Осадка, мм", "Состояние"],
      here.map(p => [
        "№" + fmt(p.id) + " " + endpoint(regions.get(p.id)),
        (p.container === "box" ? "Ящик " : "Бочка ") + fmt(p.stored_kg) + " кг",
        fmt(p.people_kg), fmt(p.loose_kg), fmt(p.load_n) + " / " + fmt(p.limit_n),
        fmt(p.settlement_m * 1000), status[p.state] + " · " + fmt(p.damage * 100 / 30) + "%",
      ]), "Поставьте помост клавишей 1 и левой кнопкой мыши",
      "Склад · Игроки взвешены с рюкзаками. Процент показывает накопленный урон. После разрыва связей груз лежит на основании. Для ремонта освободите помост и нажмите H.");
  }
  function fabric(w, role) {
    const f = w?.fabric;
    if (f?.profile === "depot-v1") return depot(w, role);
    const header = ["Деталь", "Регион", "Масса, кг", "Нагрузка, Н", "Связи", "Осадка, мкм"];
    const states = {
      off: "Расчёт выключен на шлюзе",
      pending: "Пересчёт после изменения постройки…",
      error: "Расчёт недоступен",
    };
    if (!w || f?.status !== "ready") {
      summary([]);
      const reason = !w ? "Нет связи со шлюзом" : states[f?.status] || "Нет данных FABRIC";
      display(header, [], reason, f?.status === "error"
        ? "SHADOW · " + f.reason + ". Правила стройки не изменены."
        : "Наблюдение доступно в «Стройке» и «Авторейсе» с поддержкой FABRIC.");
      return;
    }
    const objects = new Map(w.objects.map(o => [o[0], o]));
    const here = f.parts.filter(p => role === "gateway" || objects.get(p.id)[4] === role);
    const mass = here.reduce((sum, p) => sum + p.kg, 0);
    const peak = Math.max(0, ...here.map(p => p.load_n));
    summary([["Детали", here.length], ["Масса, кг", mass], ["Пик, Н", peak],
      role === "gateway" ? ["Реакция основания, Н", f.reaction_n] : ["Версия расчёта", f.generation]]);
    const rows = here.sort((a, b) => b.load_n - a.load_n || a.id - b.id).map(p => {
      const [id, kind, , , server] = objects.get(p.id);
      return [
        (parts[kind] || esc(kind)) + " №" + fmt(id),
        endpoint(server),
        fmt(p.kg),
        '<span class="fabricLoad"><b>' + fmt(p.load_n) + '</b><meter min="0" max="' +
          peak + '" value="' + p.load_n + '" aria-label="Доля максимальной нагрузки"></meter></span>',
        p.links.map(v => "№" + fmt(v)).join(", ") || "—",
        kind === "roof" ? fmt(p.settlement_m * 1e6) : "—",
      ];
    });
    display(header, rows, "Пока нет установленных деталей",
      "SHADOW · Оценка собственного веса. Сталь занимает 1 % объёма, g = 9,81 м/с². Стены принимают вес крыши. Пол и стены опираются на основание. Полосы сравнивают нагрузки с пиком в таблице. Расчёт не меняет мир.");
  }
  function show(s, role) {
    const n = s.servers[role],
      gw = role === "gateway",
      load = n.load;
    if (lastRole !== role) $("nodeScroll").scrollTo(0, 0);
    lastRole = role;
    all(".switcher [data-role]").forEach((b) =>
      b.setAttribute("aria-pressed", String(b.dataset.role === role)),
    );
    all("[data-section]").forEach((b) => {
      b.classList.toggle("current", b.dataset.section === section);
      b.setAttribute("aria-pressed", String(b.dataset.section === section));
    });
    html("freezeView", icon(paused ? "play" : "pause"));
    $("freezeView").title = paused ? "Возобновить обновление" : "Приостановить обновление";
    $("freezeView").setAttribute("aria-label", $("freezeView").title);
    const stamp = paused ? "Пауза · " + time(sample) : time(sample);
    const meta = n.pid
      ? "PID " + n.pid + " · " + elapsed(n.uptime) + (gw ? " · Порт " + s.port : "")
      : "Нет свежих данных";
    html(
      "nodeStatus",
      light(n) +
        "<span>" +
        meta +
        "</span><span>" +
        (wMissing(s, role) ? "Шлюз недоступен · " : "") +
        stamp +
        "</span>",
    );
    html(
      "nodeLoad",
      meter("ЦП · 100% = 1 ядро", load?.cpu_pct, "%", graph(load?.cpu_history)) +
        meter("Память · RSS", load?.rss_mib, " МиБ") +
        meter(gw ? "Симуляция" : "Команды в секунду", load?.rate, gw ? " Гц" : "") +
        meter("Время ответа", n.rtt, " мс"),
    );
    if (section === "copies") copies(s.world, n, role);
    else if (section === "fabric") fabric(s.world, role);
    else if (section === "objects") objects(s.world, role);
    else players(s.world, n, role);
  }
  function wMissing(s, role) {
    return !s.world && role !== "gateway";
  }
  return {
    show,
    reset() {
      section = "actors";
      lastRole = "";
    },
    select(next) {
      section = next;
      $("nodeScroll").scrollTo(0, 0);
      show(session(), focusNode);
    },
  };
})();
