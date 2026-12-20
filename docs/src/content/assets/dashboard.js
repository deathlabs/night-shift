// Leave the generated tables intact when JavaScript or the report is unavailable.
async function enhanceDashboard(controls) {
  const response = await fetch("../data/dashboard.json", { cache: "no-cache" });
  if (!response.ok) throw new Error(response.statusText);
  const { months, rates, standards, updated_at } = await response.json();
  const storageKey = "night-shift.standards.v1";
  const month = controls.querySelector("#month");
  const limits = new Map(Object.keys(months).map(key => [key, workMinutes(key)]));
  const rows = new Map();
  let goals = structuredClone(standards);
  let monthlyGoals = {};

  function workMinutes(key) {
    const date = new Date(key + "-01T00:00:00Z");
    const startMonth = date.getUTCMonth();
    let weekdays = 0;
    while (date.getUTCMonth() === startMonth) {
      const day = date.getUTCDay();
      if (day >= 1 && day <= 5) weekdays++;
      date.setUTCDate(date.getUTCDate() + 1);
    }
    return weekdays * 8 * 60;
  }

  function sum(values) {
    return Object.values(values).reduce((total, value) => total + value, 0);
  }

  function valid(group, value) {
    return Number.isFinite(value) && value >= 0 &&
      (group === "percentages" ? value <= 100 : Number.isSafeInteger(value));
  }

  try {
    const saved = JSON.parse(localStorage.getItem(storageKey));
    for (const key of limits.keys()) {
      const value = saved?.monthlyGoals?.[key];
      if (valid("monthly_minutes", value)) monthlyGoals[key] = value;
    }
    const custom = saved?.mode === "custom" ? saved.custom : saved;
    for (const [group, targets] of Object.entries(goals)) {
      for (const key of Object.keys(targets)) {
        const savedTargets = custom?.[group];
        const value = savedTargets?.[key] ??
          (group === "percentages" && key === "fix" ? savedTargets?.["re" + "pair"] : undefined);
        if (valid(group, value)) targets[key] = value;
      }
    }
    if (!Number.isSafeInteger(sum(goals.monthly_minutes))) goals = structuredClone(standards);
  } catch {
    // The official goals also work when storage is blocked or corrupt.
  }

  function updateJudgement(badge, result, goal) {
    const verdict = result == null ? "None" : result >= goal ? "Pass" : "Fail";
    badge.textContent = verdict;
    badge.dataset.verdict = verdict;
  }

  function render() {
    const values = months[month.value];
    const targets = Object.values(goals.monthly_minutes);
    for (const [key, { cells, slider, display }] of rows) {
      let goal, result;
      if (limits.has(key)) {
        const limit = limits.get(key);
        goal = monthlyGoals[key] ?? targets.reduce((sum, value) => sum + Math.min(value, limit), 0);
        result = Number(cells[cells.length - 1].firstElementChild.dataset.seconds) / 60;
      } else if (key in rates) {
        const [passed, total] = rates[key];
        goal = goals.percentages[key];
        result = total && passed != null ? 100 * passed / total : null;
      } else {
        goal = Math.min(goals.monthly_minutes[key], limits.get(month.value));
        result = values[key];
        const seconds = Math.round(result * 60);
        cells[2].textContent = Math.floor(seconds / 60) + " min" +
          (seconds % 60 ? " " + seconds % 60 + " s" : "");
      }
      const percent = key in rates;
      slider.max = percent ? "100" : String(limits.has(key) ? Math.max(limits.get(key), goal) : limits.get(month.value));
      slider.value = goal;
      display.textContent = goal + (percent ? "%" : " min");
      slider.setAttribute("aria-valuetext", goal + (percent ? "%" : " minutes"));
      updateJudgement(cells[cells.length - 1].firstElementChild, result, goal);
    }
  }

  const format = new Intl.DateTimeFormat("en", { month: "long", year: "numeric", timeZone: "UTC" });
  month.replaceChildren(...Object.keys(months).sort().reverse().map(key =>
    new Option(format.format(new Date(key + "-01T00:00:00Z")), key)
  ));
  month.value = updated_at.slice(0, 7);
  month.addEventListener("change", render);
  for (const label of document.querySelectorAll("[data-metric], [data-month]")) {
    const key = label.dataset.metric ?? label.dataset.month;
    const cells = label.closest("tr").cells;
    if (!limits.has(key)) cells[cells.length - 1].replaceChildren(document.createElement("span"));
    cells[2].dataset.label = label.closest("table").tHead.rows[0].cells[2].textContent;

    const percent = key in rates;
    const group = percent ? "percentages" : "monthly_minutes";
    const slider = document.createElement("input");
    slider.type = "range";
    slider.min = "0";
    slider.step = percent ? "0.1" : "1";
    slider.setAttribute("aria-label", label.textContent + (percent ? " goal in percent" : " goal in minutes"));
    const display = document.createElement("span");
    const editor = document.createElement("div");
    editor.className = "goal-editor";
    editor.append(slider, display);

    rows.set(key, { cells, slider, display });
    slider.addEventListener("input", () => {
      if (limits.has(key)) monthlyGoals[key] = slider.valueAsNumber;
      else goals[group][key] = slider.valueAsNumber;
      render();
      try { localStorage.setItem(storageKey, JSON.stringify({ ...goals, monthlyGoals })); } catch { /* Session only. */ }
    });
    cells[1].replaceChildren(editor);
  }
  controls.querySelector("#reset").addEventListener("click", () => {
    goals = structuredClone(standards);
    monthlyGoals = {};
    try { localStorage.removeItem(storageKey); } catch { /* Session only. */ }
    render();
  });
  render();
  controls.hidden = false;
  document.querySelector("#goal-help").hidden = false;
}

const controls = document.querySelector("#controls");
if (controls) enhanceDashboard(controls).catch(console.error);

const updated = document.querySelector(".dashboard-updated");
if (updated) document.querySelector("footer .md-footer-meta__inner")?.append(updated);

// Latest run tables use the same three columns: item, title and age in days.
function enableRunSort(table) {
  const headers = Array.from(table.tHead.rows[0].cells);
  const body = table.tBodies[0];
  const rows = Array.from(body.rows);
  const collator = new Intl.Collator("en", { numeric: true, sensitivity: "base" });

  function sort(column, direction) {
    const order = direction === "ascending" ? 1 : -1;
    const sorted = rows.slice().sort((a, b) => {
      if (column === 2) return order * (a.dataset.days - b.dataset.days);
      return order * collator.compare(a.cells[column].textContent, b.cells[column].textContent);
    });
    body.append(...sorted);
    headers.forEach(header => header.removeAttribute("aria-sort"));
    headers[column].setAttribute("aria-sort", direction);
  }

  headers.forEach((header, column) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "run-sort";
    button.textContent = header.textContent;
    button.addEventListener("click", () => {
      sort(column, header.getAttribute("aria-sort") === "ascending" ? "descending" : "ascending");
    });
    header.scope = "col";
    header.replaceChildren(button);
  });
  sort(2, "descending");
}

function renderOpenItems(heading, items, type) {
  const next = document.getElementById(heading).nextElementSibling;
  const table = next.matches("table") ? next : next.querySelector("table");
  const rows = items?.filter(item => item.type === type);
  if (!rows?.length) {
    const message = document.createElement("p");
    message.textContent = rows ? "None." : "Open items unavailable for this report.";
    next.replaceWith(message);
    return;
  }
  const body = table.tBodies[0] || table.createTBody();
  body.replaceChildren();
  for (const { repository, number, title, days } of rows) {
    const row = body.insertRow();
    row.dataset.days = days;
    const link = document.createElement("a");
    const path = type === "issue" ? "issues" : "pull";
    link.href = `https://github.com/${repository}/${path}/${number}`;
    link.textContent = `${repository.split("/")[1]}#${number}`;
    row.insertCell().append(link);
    row.insertCell().textContent = title;
    const age = row.insertCell();
    age.style.textAlign = "right";
    age.textContent = days === 0 ? "Today" : `${days} day${days === 1 ? "" : "s"}`;
  }
  enableRunSort(table);
}

async function renderLatestRun(link) {
  const response = await fetch("../../data/latest-run.json", { cache: "no-cache" });
  if (!response.ok) throw new Error(response.statusText);
  const run = await response.json();
  if (!run) {
    link.textContent = "No Night Shift runs recorded yet.";
  } else {
    const anchor = document.createElement("a");
    anchor.href = `https://github.com/deathlabs/night-shift/actions/runs/${run.id}`;
    anchor.textContent = anchor.href;
    link.replaceChildren(anchor);
    for (const key of ["scanned", "failures", "previous", "proposed"]) {
      document.getElementById(key).textContent = run[key] ?? "—";
    }
    document.getElementById("coverage-note").hidden = !run.incomplete;
    if (run.updated_at) updated.textContent = `Last updated ${run.updated_at.replace("T", " ").replace("Z", " UTC")}.`;
  }
  renderOpenItems("issues", run?.items, "issue");
  renderOpenItems("pull-requests", run?.items, "pull_request");
}

const runLink = document.getElementById("run-link");
if (runLink) renderLatestRun(runLink).catch(error => {
  runLink.textContent = "Could not load the latest run.";
  console.error(error);
});
