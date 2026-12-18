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
        const value = custom?.[group]?.[key];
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
