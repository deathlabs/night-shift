const cohortFilter = document.querySelector("#cohort-filter");
const repositoryFilter = document.querySelector("#repository-filter");
const showUnselected = document.querySelector("#show-unselected");
const status = document.querySelector("#load-status");
const content = document.querySelector("#dashboard-content");
const summaryCards = document.querySelector("#summary-cards");
const workPerRun = document.querySelector("#work-per-run");
const runList = document.querySelector("#run-list");
const numbers = new Intl.NumberFormat();
const dates = new Intl.DateTimeFormat(undefined, {
  dateStyle: "medium",
  timeStyle: "short",
});

const evaluationFields = [
  ["Task compliance", "task_compliance"],
  ["Diagnosis", "diagnosis_accuracy"],
  ["Repair CI", "repair_correctness"],
  ["Post-merge CI", "post_merge_status"],
];
const activityFields = [
  ["Failures found", "discovered"],
  ["Repairs attempted", "attempted"],
  ["Fixes proposed", "proposed"],
];
const benchmarkMetrics = [
  ["Diagnosis accuracy", 87, 90],
  ["Repository coverage", 100, 100],
  ["Human repair time saved", 50, 50],
];

function element(tag, className, text) {
  const result = document.createElement(tag);
  if (className) result.className = className;
  if (text != null) result.textContent = text;
  return result;
}

function count(value) {
  return Number.isFinite(value) ? numbers.format(value) : "—";
}

function label(value) {
  return (value ?? "unavailable").replaceAll("_", " ");
}

function runDate(run) {
  const date = new Date(run.started_at);
  return run.started_at && Number.isFinite(date.getTime())
    ? dates.format(date)
    : "Time unavailable";
}

function runDuration(seconds) {
  if (!Number.isFinite(seconds)) return null;
  return seconds < 60
    ? count(seconds) + " s"
    : count(Math.floor(seconds / 60)) + " min " + count(seconds % 60) + " s";
}

function githubLink(url, text) {
  try {
    const address = new URL(url);
    if (
      address.protocol !== "https:" ||
      address.host !== "github.com" ||
      address.username ||
      address.password
    ) {
      return null;
    }
    const link = element("a", "", text);
    link.href = address.href;
    return link;
  } catch {
    return null;
  }
}

function benchmarkCard(title, value, standard) {
  const card = element("div", "metric-card");
  const passed = value >= standard;
  card.dataset.status = passed ? "pass" : "fail";
  card.style.setProperty("--metric-value", value + "%");
  card.style.setProperty("--metric-standard", standard + "%");
  const reading = element("div", "metric-reading");
  const badge = element("span", "pill", passed ? "PASS" : "FAIL");
  badge.dataset.status = card.dataset.status;
  reading.append(element("strong", "metric-value", value + "%"), badge);
  const track = element("div", "metric-track");
  track.setAttribute("aria-hidden", "true");
  const threshold = (standard === 100 ? "" : "≥") + standard + "%";
  card.append(
    element("h3", "metric-label", title),
    reading,
    track,
    element("p", "metric-note", "Standard: " + threshold),
  );
  return card;
}

function renderActivityChart(title, key, records, ticks) {
  const chart = element("figure", "panel activity-chart chart-" + key);
  const scroll = element("div", "activity-scroll");
  scroll.tabIndex = 0;
  scroll.setAttribute("role", "region");
  scroll.setAttribute("aria-label", title + " plot");
  const plot = element("div", "activity-plot");
  const axis = element("div", "activity-axis");
  axis.setAttribute("aria-hidden", "true");
  const maximum = ticks[0];
  for (const [index, tick] of ticks.entries()) {
    const label = element("span", "", count(tick));
    label.style.top = (100 * index) / (ticks.length - 1) + "%";
    axis.append(label);
  }
  const runs = element("ol", "activity-runs");
  runs.setAttribute("aria-label", "Runs in chronological order");
  runs.style.setProperty("--axis-steps", ticks.length - 1);
  for (const { run, metrics } of records) {
    const runName = "#" + run.id;
    const point = element("li", "activity-run");
    const amount = metrics?.[key];
    const value = element("span", "activity-value", count(amount));
    if (!Number.isFinite(amount)) {
      value.setAttribute("aria-label", "Unavailable");
      value.title = "Unavailable";
    }
    const bar = element("span", "activity-bar");
    bar.style.height = (Number.isFinite(amount) ? (100 * amount) / maximum : 0) + "%";
    bar.append(value);
    const track = element("div", "activity-track");
    track.append(bar);
    const name = element("span", "activity-run-name", runName);
    name.title = runDate(run);
    if (run.attempt > 1) name.append(element("small", "", "Attempt " + run.attempt));
    point.append(track, name);
    runs.append(point);
  }
  plot.append(axis, runs);
  scroll.append(plot);
  chart.append(element("figcaption", "", title), scroll);
  return chart;
}

function renderWorkPerRun(records) {
  if (!records.length) {
    workPerRun.replaceChildren(element("p", "empty-state", "No runs match these filters."));
    return;
  }
  const chronological = records.slice().reverse();
  const peak = records.reduce((highest, { metrics }) => Math.max(
    highest,
    ...activityFields.map(([, key]) => metrics?.[key] ?? 0),
  ), 1);
  const steps = Math.min(peak, 4);
  const interval = Math.ceil(peak / steps);
  const ticks = Array.from({ length: steps + 1 }, (_, index) => (steps - index) * interval);
  const charts = element("div", "activity-charts");
  charts.style.setProperty("--run-count", chronological.length);
  charts.append(...activityFields.map(([title, key]) => renderActivityChart(title, key, chronological, ticks)));
  workPerRun.replaceChildren(charts);
}

function caseEvaluations(entry) {
  const postMerge = entry.pull_request_outcome?.post_merge_status;
  return evaluationFields.map(([title, key]) => [
    title,
    key === "post_merge_status" && postMerge
      ? { status: postMerge, evidence: [entry.pull_request_outcome.post_merge_evidence_url] }
      : entry[key],
  ]);
}

function issueLink(entry, run, evaluations) {
  const failed = evaluations.flatMap(([title, result]) => [
    ...(result?.status === "fail" ? [[title, result]] : []),
    ...(result?.judgment?.status === "fail"
      ? [[title + " (independent review)", result.judgment]]
      : []),
  ]);
  if (failed.length === 0) return null;
  const address = new URL("https://github.com/deathlabs/night-shift/issues/new");
  const evidence = failed.flatMap(([title, result]) => [
    "- " + title + ": " + label(result.status),
    ...(result.evidence ?? [])
      .map((item) => githubLink(item, "")?.href)
      .filter(Boolean)
      .map((item) => "  - " + item),
  ]);
  address.search = new URLSearchParams({
    title: "Night Shift evaluation failed for " + entry.repository,
    body: [
      "## Deficiency",
      failed.map(([title]) => title).join(", "),
      "",
      "## Evidence",
      "- Night Shift run: https://github.com/deathlabs/night-shift/actions/runs/" + run.id,
      "- Failing workflow: " + entry.run_url,
      ...(entry.pr_url ? ["- Proposed PR: " + entry.pr_url] : []),
      ...evidence,
      "",
      "## Desired improvement",
      "Describe how Night Shift should handle this case.",
      "",
      "## Acceptance criteria",
      "- Re-evaluate this case and verify that the failed checks pass.",
    ].join("\n"),
  });
  return githubLink(address.href, "Draft improvement issue");
}

function renderCase(entry, run) {
  const card = element("article", "case-detail");
  const heading = element("h4", "case-title", entry.repository + " · " + entry.workflow);
  const evaluations = caseEvaluations(entry);
  const links = element("p", "case-links");
  links.append(
    ...[
      githubLink(entry.run_url, "Failing workflow"),
      githubLink(entry.pr_url, "Proposed PR"),
      issueLink(entry, run, evaluations),
    ].filter(Boolean),
  );
  const list = element("dl", "case-table");
  for (const [title, result] of evaluations) {
    const value = element("dd");
    const state = result?.status ?? "unavailable";
    const badge = element("span", "case-status", label(state));
    badge.dataset.status = state;
    value.append(badge);
    const evidence = (result?.evidence ?? [])
      .map((reference, index) => githubLink(reference, "Evidence " + (index + 1)))
      .filter(Boolean);
    if (evidence.length) {
      const evidenceLinks = element("span", "case-evidence");
      evidenceLinks.append(...evidence);
      value.append(evidenceLinks);
    }
    if (result?.judgment) {
      value.append(element("span", "case-judgment", "Independent review: " + label(result.judgment.status)));
    }
    list.append(element("dt", "", title), value);
  }
  const caseStatus = element("span", "pill", label(entry.status));
  caseStatus.dataset.status = entry.status;
  card.append(heading, caseStatus, links, list);
  return card;
}

function renderRun(record, index) {
  const { run, metrics, cases } = record;
  const card = element("details", "run-card");
  card.open = index === 0;
  const heading = element("summary", "run-summary");
  const details = element("span", "run-meta", [
    runDate(run),
    run.branch,
    run.cohort ? label(run.cohort) : null,
    runDuration(run.duration_seconds),
    metrics?.attempted == null ? "Attempts unavailable" : count(metrics.attempted) + " attempted",
  ].filter(Boolean).join(" · "));
  const runStatus = element("span", "pill", label(run.conclusion));
  runStatus.dataset.status = run.conclusion;
  heading.append(
    element("span", "run-title", "Run " + run.id + " · Attempt " + run.attempt),
    details,
    runStatus,
  );
  const body = element("div", "run-body");
  const runLink = githubLink(
    run.url ?? "https://github.com/deathlabs/night-shift/actions/runs/" + run.id,
    "Open workflow run",
  );
  if (runLink) body.append(runLink);
  if (cases.length === 0) {
    body.append(element("p", "empty-state", "No cases match these filters."));
  } else {
    body.append(...cases.map((entry) => renderCase(entry, run)));
  }
  card.append(heading, body);
  return card;
}

function setOptions(select, values, formatter) {
  for (const value of values) {
    const option = element("option", "", formatter(value));
    option.value = value;
    select.append(option);
  }
}

async function start() {
  try {
    const [wasm, response] = await Promise.all([
      import("./pkg/night_shift_dashboard.js"),
      fetch("./data/index.json"),
    ]);
    if (!response.ok) throw new Error("Expected the published report (HTTP " + response.status + ").");
    await wasm.default();
    const dashboard = new wasm.Dashboard(await response.text());
    const filters = JSON.parse(dashboard.filters_json());
    setOptions(cohortFilter, filters.cohorts, label);
    setOptions(repositoryFilter, filters.repositories, (repository) => repository);
    summaryCards.replaceChildren(...benchmarkMetrics.map(
      ([title, value, standard]) => benchmarkCard(title, value, standard),
    ));

    const render = () => {
      const view = JSON.parse(dashboard.view_json(
        cohortFilter.value,
        repositoryFilter.value,
        showUnselected.checked,
      ));
      renderWorkPerRun(view.records);
      runList.replaceChildren(
        ...(view.records.length
          ? view.records.map(renderRun)
          : [element("p", "empty-state", "No runs match these filters.")]),
      );
      status.textContent = count(view.records.length) + " matching run records";
    };
    for (const control of [cohortFilter, repositoryFilter, showUnselected]) {
      control.addEventListener("change", render);
    }
    render();
    content.hidden = false;
  } catch (error) {
    status.textContent = "Could not load the Night Shift report. Reload the page to try again.";
    console.error(error);
  }
}

start();
