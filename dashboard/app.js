const status = document.querySelector("#load-status");
const content = document.querySelector("#dashboard-content");
const percentages = new Intl.NumberFormat(undefined, { maximumFractionDigits: 2 });
const mode = document.querySelector("#standards-mode");
const reset = document.querySelector("#reset");
const download = document.querySelector("#export");
const note = document.querySelector("#standards-note");
const storageKey = "night-shift.standards.v1";
let standards;

// Success criteria from AGENTS.md.
const criteria = {
  lint: {
    title: "Maintainer time saved on lint fixes",
  },
  formatting: {
    title: "Maintainer time saved on formatting fixes",
  },
  sca: {
    title: "Maintainer time saved on Software Composition Analysis (SCA) fixes",
  },
  sast: {
    title: "Maintainer time saved on Static Application Security Testing (SAST) fixes",
  },
  dast: {
    title: "Maintainer time saved on Dynamic Application Security Testing (DAST) fixes",
  },
  scan: {
    title: "Repository scan coverage",
    outcome: "of eligible repositories are scanned",
  },
  coverage: {
    title: "Workflow failure detection coverage",
    outcome: "of verified failures are detected",
  },
  precision: {
    title: "Workflow failure detection precision",
    outcome: "of failure reports are correct",
  },
  diagnosis: {
    title: "Root cause identification accuracy",
    outcome: "of diagnoses are correct",
  },
  style: {
    title: "Style compliance",
    outcome: "of PRs pass style checks",
  },
  quality: {
    title: "Quality compliance",
    outcome: "of PRs pass quality checks",
  },
  security: {
    title: "Security compliance",
    outcome: "of PRs pass security checks",
  },
  repair: {
    title: "Root cause resolution rate",
    outcome: "of repairs resolve the root cause",
  },
  post_merge: {
    title: "Post-merge workflow success rate",
    outcome: "of workflows pass after merge",
  },
  end_to_end: {
    title: "End-to-end repair success rate",
    outcome: "of eligible failures are resolved end to end",
  },
};

function element(tag, className, text) {
  const result = document.createElement(tag);
  if (className) result.className = className;
  if (text != null) result.textContent = text;
  return result;
}

const headers = document.querySelector(".metrics-table").tHead.rows[0].cells;

function metricRow(title, standard, result, badge, detail) {
  const row = element("tr");
  const heading = element("th", "", title);
  heading.scope = "row";
  row.append(heading);
  for (const value of [standard, result, badge]) {
    const cell = element("td");
    cell.dataset.label = headers[row.cells.length].textContent;
    cell.append(value);
    row.append(cell);
  }
  if (detail) row.cells[2].append(element("span", "metric-detail", detail));
  return row;
}

function judgementBadge(value, target) {
  const judgement = value == null || target == null ? "None" : value >= target ? "Pass" : "Fail";
  const badge = element("span", "metric-status", judgement);
  badge.dataset.status = judgement.toLowerCase();
  return badge;
}

function monthlySavings(minutes) {
  if (minutes == null) return "Unavailable";
  const seconds = Math.round(minutes * 60);
  const hours = Math.floor(seconds / 3600);
  const remainder = (seconds % 3600) / 60;
  const parts = [];
  if (hours) parts.push(hours + (hours === 1 ? " hour" : " hours"));
  if (remainder || !hours) parts.push(percentages.format(remainder) + (remainder === 1 ? " minute" : " minutes"));
  return parts.join(", ") + " saved per month";
}

function standardField(key, targets, unit, formatted, update) {
  if (mode.value === "official") return formatted;
  const label = element("label");
  const input = element("input");
  input.type = "number";
  input.required = true;
  input.min = 0;
  input.max = unit === "%" ? 100 : Number.MAX_SAFE_INTEGER;
  input.step = unit === "%" ? "any" : 1;
  input.value = targets[key];
  input.setAttribute("aria-label", criteria[key].title + " (" + unit + ")");
  label.append(input, " " + unit);
  input.oninput = () => {
    input.setCustomValidity("");
    if (input.validity.valid) {
      const previous = targets[key];
      targets[key] = input.valueAsNumber;
      if (!Number.isSafeInteger(monthlyTotal(standards.monthly_minutes))) {
        targets[key] = previous;
        input.setCustomValidity("The monthly total is too large.");
      } else {
        saveSettings();
      }
    }
    if (!input.validity.valid) input.reportValidity();
    update(input.validity.valid ? targets[key] : null);
    download.disabled = !!content.querySelector("input:invalid");
  };
  return label;
}

function monthlyTotal(minutes) {
  return Object.values(minutes).reduce((sum, value) => sum + value, 0);
}

function monthlyRows(minutes = {}) {
  const monthlyTargets = standards.monthly_minutes;
  const entries = Object.entries(monthlyTargets);
  const target = monthlyTotal(monthlyTargets);
  const total = entries.reduce((sum, [key]) => sum + Math.round((minutes[key] ?? 0) * 60), 0) / 60;
  const summary = metricRow("Total maintainer time saved", monthlySavings(target),
    monthlySavings(total), judgementBadge(total, target));
  const categories = entries.map(([key, standard]) => {
    const value = minutes[key] ?? 0;
    const field = standardField(key, monthlyTargets, "min/month", monthlySavings(standard), next => {
      row.cells[3].replaceChildren(judgementBadge(value, next));
      const sum = content.querySelector("#efficiency input:invalid") ? null : monthlyTotal(monthlyTargets);
      summary.cells[1].textContent = monthlySavings(sum);
      summary.cells[3].replaceChildren(judgementBadge(total, sum));
    });
    const row = metricRow(criteria[key].title, field, monthlySavings(value), judgementBadge(value, standard));
    return row;
  });
  return [summary, ...categories];
}

function configureMonths(view) {
  const selector = document.querySelector("#month");
  const months = new Set(Object.keys(view.monthly_minutes));
  for (const { run } of view.records) {
    if (run.started_at) months.add(run.started_at.slice(0, 7));
  }
  if (!months.size) months.add(new Date().toISOString().slice(0, 7));
  selector.replaceChildren(...Array.from(months).sort().reverse().map(month => new Option(month, month)));
  selector.onchange = () => {
    const rows = monthlyRows(view.monthly_minutes[selector.value]);
    document.querySelector("#efficiency").replaceChildren(...rows);
    download.disabled = !!content.querySelector("input:invalid");
  };
  return selector.onchange;
}

function capabilityRows(discovery, capabilities) {
  const rows = [];
  function rate(key, passed, total, detail) {
    const { title, outcome } = criteria[key];
    const target = standards.percentages[key];
    const percent = total && passed != null ? 100 * passed / total : null;
    const result = percent == null ? "Unavailable" : percentages.format(percent) + "% " + outcome;
    const field = standardField(key, standards.percentages, "%", target + "% " + outcome, next => {
      row.cells[3].replaceChildren(judgementBadge(percent, next));
    });
    const row = metricRow(title, field, result, judgementBadge(percent, target),
      detail || (passed == null ? "" : passed + " of " + total));
    rows.push(row);
  }
  function assessed(key) {
    const counts = capabilities[key];
    rate(key, counts.passed, counts.passed + counts.failed);
  }
  rate("scan", discovery.completed_scans, discovery.eligible_scans);
  rate("coverage", discovery.found_failures, discovery.expected_failures);
  rate("precision", discovery.found_failures, discovery.assessed_reports);
  assessed("diagnosis");
  for (const key of ["style", "quality", "security"]) {
    const checks = capabilities[key];
    const configured = checks.passed + checks.failed + (checks.pending ?? 0) +
      (checks.missing ?? 0) + (checks.unavailable ?? 0);
    rate(key, checks.passed, configured);
  }
  assessed("repair");
  assessed("post_merge");
  rate("end_to_end", discovery.ambiguous_audits ? null : discovery.resolved_failures,
    discovery.expected_failures,
    discovery.ambiguous_audits ? "Audit totals do not identify which repaired runs were verified." : "");
  return rows;
}

async function loadReport() {
  const moduleUrl = new URL("./pkg/night_shift_dashboard.js", import.meta.url);
  const binaryUrl = new URL("./pkg/night_shift_dashboard_bg.wasm", import.meta.url);
  moduleUrl.search = binaryUrl.search = new URL(import.meta.url).search;
  const [wasm, response] = await Promise.all([
    import(moduleUrl),
    fetch("./data/index.json", { cache: "no-cache" }),
  ]);
  if (!response.ok) throw new Error("Expected the published report (HTTP " + response.status + ").");
  await wasm.default({ module_or_path: binaryUrl });
  const dashboard = new wasm.Dashboard(await response.text());

  return JSON.parse(dashboard.view_json("", "", false));
}

async function loadStandards() {
  const response = await fetch("./standards.json", { cache: "no-cache" });
  if (!response.ok) throw new Error("Could not load standards.json");
  return response.json();
}

let custom;

function saveSettings(clear = false) {
  try {
    if (clear) {
      localStorage.removeItem(storageKey);
      return;
    }
    localStorage.setItem(storageKey, JSON.stringify({ mode: mode.value, custom }));
  } catch {
    note.textContent = "Browser storage is unavailable. Changes apply only to this page.";
  }
}

function configureStandards(view, official) {
  mode.value = "official";
  custom = structuredClone(official);
  try {
    const saved = JSON.parse(localStorage.getItem(storageKey));
    if (saved) {
      for (const [group, targets] of Object.entries(custom)) {
        for (const key of Object.keys(targets)) {
          const value = saved.custom?.[group]?.[key];
          if (typeof value === "number" && value >= 0 &&
              (group === "percentages" ? value <= 100 : Number.isSafeInteger(value))) {
            targets[key] = value;
          }
        }
      }
      if (!Number.isSafeInteger(monthlyTotal(custom.monthly_minutes))) custom = structuredClone(official);
      if (saved.mode === "custom") mode.value = "custom";
    }
  } catch {
    // Use official standards if storage is blocked or corrupt.
  }

  const renderMonth = configureMonths(view);
  function render() {
    const editing = mode.value === "custom";
    standards = editing ? custom : official;
    reset.hidden = download.hidden = !editing;
    note.textContent = editing
      ? "Edit the Standard column. Changes apply to all months in this browser only."
      : "All months use the current project standards. Select Custom to try different values.";
    document.querySelector("#effectiveness").replaceChildren(...capabilityRows(view.discovery, view.capabilities));
    renderMonth();
  }

  mode.onchange = () => {
    render();
    saveSettings();
  };
  reset.onclick = () => {
    custom = structuredClone(official);
    mode.value = "official";
    render();
    saveSettings(true);
    mode.focus();
  };
  download.onclick = () => {
    const link = element("a");
    link.href = "data:application/json;charset=utf-8," + encodeURIComponent(JSON.stringify(custom, null, 2) + "\n");
    link.download = "standards.json";
    link.click();
  };
  render();
}

async function renderDashboard() {
  content.hidden = true;
  status.hidden = false;
  status.textContent = "Loading metrics…";
  try {
    const [view, official] = await Promise.all([loadReport(), loadStandards()]);
    configureStandards(view, official);
    content.hidden = false;
    status.hidden = true;
  } catch (error) {
    status.textContent = "Could not load the dashboard metrics.";
    console.error(error);
  }
}

renderDashboard();
