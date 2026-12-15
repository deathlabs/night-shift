const cohortFilter = document.querySelector("#cohort-filter");
const repositoryFilter = document.querySelector("#repository-filter");
const showUnselected = document.querySelector("#show-unselected");
const status = document.querySelector("#load-status");
const content = document.querySelector("#dashboard-content");
const summaryCards = document.querySelector("#summary-cards");
const trendChart = document.querySelector("#trend-chart");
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
  ["Discovered", "discovered"],
  ["Attempted", "attempted"],
  ["Proposed", "proposed"],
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

function metric(title, value, note) {
  const card = element("div", "metric-card");
  card.append(
    element("span", "metric-label", title),
    element("strong", "metric-value", value),
    element("span", "metric-note", note),
  );
  return card;
}

function renderSummary(summary) {
  const { evaluated, passed } = summary.diagnosis_accuracy;
  const rate = evaluated > 0 ? numbers.format(Math.round((100 * passed) / evaluated)) + "%" : "—";
  summaryCards.replaceChildren(
    metric("Fix executions", count(summary.runs), "Remeasurements counted once"),
    metric("Failures discovered", count(summary.discovered), "From records with counts"),
    metric("Repairs proposed", count(summary.proposed), "From records with counts"),
    metric(
      "Diagnosis accuracy",
      rate,
      evaluated > 0 ? count(passed) + " of " + count(evaluated) + " evaluated passed" : "No cases scored",
    ),
  );
}

function renderTrend(records) {
  const recent = records.slice(0, 10).reverse();
  const max = Math.max(
    1,
    ...recent.flatMap(({ metrics }) => activityFields.map(([, key]) => metrics?.[key] ?? 0)),
  );
  const groups = recent.map(({ run, metrics }) => {
    const group = element("div", "trend-row");
    const heading = element("p", "trend-label", runDate(run));
    const bars = element("div", "trend-series");
    group.append(heading, bars);
    for (const [name, key] of activityFields) {
      const value = metrics?.[key];
      const row = element("div", "trend-reading");
      const track = element("div", "trend-track");
      const bar = element("span", "trend-bar trend-" + key);
      bar.style.width = (Number.isFinite(value) ? (100 * value) / max : 0) + "%";
      track.setAttribute("aria-hidden", "true");
      track.append(bar);
      row.append(element("span", "", name), track, element("span", "", count(value)));
      bars.append(row);
    }
    return group;
  });
  trendChart.replaceChildren(
    ...(groups.length ? groups : [element("p", "empty-state", "No runs match these filters.")]),
  );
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

    const render = () => {
      const view = JSON.parse(dashboard.view_json(
        cohortFilter.value,
        repositoryFilter.value,
        showUnselected.checked,
      ));
      renderSummary(view.summary);
      renderTrend(view.records);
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
