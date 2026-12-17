const status = document.querySelector("#load-status");
const content = document.querySelector("#dashboard-content");
const percentages = new Intl.NumberFormat(undefined, { maximumFractionDigits: 2 });
const showSampleData = true;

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
    target: 100,
  },
  coverage: {
    title: "Workflow failure detection coverage",
    outcome: "of verified failures are detected",
    target: 95,
  },
  precision: {
    title: "Workflow failure detection precision",
    outcome: "of failure reports are correct",
    target: 95,
  },
  diagnosis: {
    title: "Root cause identification accuracy",
    outcome: "of diagnoses are correct",
    target: 90,
  },
  style: {
    title: "Style compliance",
    outcome: "of PRs pass style checks",
    target: 100,
  },
  quality: {
    title: "Quality compliance",
    outcome: "of PRs pass quality checks",
    target: 100,
  },
  security: {
    title: "Security compliance",
    outcome: "of PRs pass security checks",
    target: 100,
  },
  repair: {
    title: "Root cause resolution rate",
    outcome: "of repairs resolve the root cause",
    target: 90,
  },
  post_merge: {
    title: "Post-merge workflow success rate",
    outcome: "of workflows pass after merge",
    target: 95,
  },
  end_to_end: {
    title: "End-to-end repair success rate",
    outcome: "of eligible failures are resolved end to end",
    target: 80,
  },
};

function element(tag, className, text) {
  const result = document.createElement(tag);
  if (className) result.className = className;
  if (text != null) result.textContent = text;
  return result;
}


// Illustrative totals for one month, with overhead counted once per pull request.
const sample = {
  monthlyTargets: { lint: 60, formatting: 30, sca: 60, sast: 60, dast: 60 },
  monthlyMinutes: { lint: 150, formatting: 75, sca: 150, sast: 100, dast: 80 },
  discovery: {
    completed_scans: 120, eligible_scans: 120, audited_scans: 80,
    found_failures: 57, expected_failures: 60, assessed_reports: 58, resolved_failures: 47,
  },
  capabilities: {
    diagnosis: { passed: 54, failed: 4 },
    style: { passed: 52, failed: 0 },
    quality: { passed: 51, failed: 1 },
    security: { passed: 50, failed: 0, not_applicable: 2 },
    repair: { passed: 49, failed: 3 },
    post_merge: { passed: 43, failed: 2 },
  },
};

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
  const hours = Math.floor(minutes / 60);
  const remainder = minutes % 60;
  const parts = [];
  if (hours) parts.push(hours + (hours === 1 ? " hour" : " hours"));
  if (remainder || !hours) parts.push(remainder + (remainder === 1 ? " minute" : " minutes"));
  return parts.join(", ") + " saved per month";
}

function monthlyRows(monthlyMinutes, targets) {
  // The published report's median percentages cannot be summed into monthly minutes.
  const entries = Object.entries(monthlyMinutes ?? {});
  const monthlyTargetMinutes = targets ? Object.values(targets).reduce((sum, target) => sum + target, 0) : null;
  const total = entries.length ? entries.reduce((sum, [, minutes]) => sum + minutes, 0) : null;
  const summary = metricRow("Total maintainer time saved", monthlySavings(monthlyTargetMinutes),
    monthlySavings(total), judgementBadge(total, monthlyTargetMinutes));
  const categories = entries.map(([key, minutes]) => {
    const target = targets[key];
    return metricRow(criteria[key].title, monthlySavings(target), monthlySavings(minutes),
      judgementBadge(minutes, target));
  });
  return [summary, ...categories];
}

function capabilityRows(discovery, capabilities) {
  const rows = [];
  function rate(key, passed, total, detail) {
    const { title, outcome, target } = criteria[key];
    const percent = total && passed != null ? 100 * passed / total : null;
    const result = percent == null ? "Unavailable" : percentages.format(percent) + "% " + outcome;
    rows.push(metricRow(title, target + "% " + outcome, result,
      judgementBadge(percent, target), detail));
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
    fetch("./data/index.json"),
  ]);
  if (!response.ok) throw new Error("Expected the published report (HTTP " + response.status + ").");
  await wasm.default({ module_or_path: binaryUrl });
  const dashboard = new wasm.Dashboard(await response.text());

  return JSON.parse(dashboard.view_json("", "", false));
}

async function renderDashboard() {
  content.hidden = true;
  status.hidden = false;
  status.textContent = "Loading metrics…";
  try {
    const view = showSampleData ? sample : await loadReport();
    const savings = monthlyRows(view.monthlyMinutes, view.monthlyTargets);
    document.querySelector("#efficiency").replaceChildren(...savings);
    document.querySelector("#effectiveness").replaceChildren(...capabilityRows(view.discovery, view.capabilities));
    content.hidden = false;
    status.hidden = true;
  } catch (error) {
    status.textContent = "Could not load the dashboard metrics.";
    console.error(error);
  }
}

renderDashboard();
