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
function enableRunSort(table, initialColumn = 2, initialDirection = "descending") {
  const headers = Array.from(table.tHead.rows[0].cells);
  const body = table.tBodies[0];
  const rows = Array.from(body.rows);
  const collator = new Intl.Collator("en", { numeric: true, sensitivity: "base" });

  function sort(column, direction) {
    const order = direction === "ascending" ? 1 : -1;
    const sorted = rows.slice().sort((a, b) => {
      const left = a.cells[column].dataset.value;
      const right = b.cells[column].dataset.value;
      if (left != null && right != null) {
        if (!left || !right) return Number(!left) - Number(!right);
        return order * (Number(left) - Number(right));
      }
      if (column === 2 && a.dataset.days != null) return order * (a.dataset.days - b.dataset.days);
      if (column === 1 && a.dataset.count != null) return order * (Number(a.dataset.count) - Number(b.dataset.count));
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
  sort(initialColumn, initialDirection);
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

function renderTrendChart(container, series, period, now = Date.now()) {
  const svg = container.querySelector("svg");
  const width = 720, height = 340;
  const margin = { top: 20, right: 58, bottom: 64, left: 88 };
  const plotWidth = width - margin.left - margin.right;
  const plotHeight = height - margin.top - margin.bottom;
  const day = 24 * 60 * 60 * 1000;
  let starts, bucketSize;
  if (period === "1") {
    bucketSize = day / 24;
    starts = Array.from({ length: 24 }, (_, index) => now - day + index * bucketSize);
  } else if (period === "7") {
    const current = new Date(now);
    const today = Date.UTC(current.getUTCFullYear(), current.getUTCMonth(), current.getUTCDate());
    bucketSize = day;
    starts = Array.from({ length: 7 }, (_, index) => today - (6 - index) * day);
  } else {
    const days = Number(period);
    bucketSize = days * day / 4;
    const first = now - days * day;
    starts = Array.from({ length: 4 }, (_, index) => first + index * bucketSize);
  }
  const lines = series.map(item => ({
    ...item,
    buckets: starts.map(time => ({ time: new Date(time).toISOString(), value: 0, observations: 0 })),
  }));
  for (const item of lines) {
    for (const event of item.events) {
      const time = Date.parse(event.time);
      const index = Math.min(starts.length - 1, Math.floor((time - starts[0]) / bucketSize));
      if (Number.isFinite(time) && time <= now && index >= 0 && index < item.buckets.length) {
        item.buckets[index].value += event.value ?? 1;
        item.buckets[index].observations++;
      }
    }
  }
  const maxY = Math.max(1, ...lines.flatMap(item => item.buckets.map(bucket => bucket.value)));
  const y = value => margin.top + plotHeight - value / maxY * plotHeight;
  const x = index => margin.left + (starts.length <= 1 ? plotWidth / 2 : index / (starts.length - 1) * plotWidth);
  const make = (name, attrs = {}, textContent) => {
    const element = document.createElementNS("http://www.w3.org/2000/svg", name);
    for (const [key, value] of Object.entries(attrs)) element.setAttribute(key, value);
    if (textContent !== undefined) element.textContent = textContent;
    return element;
  };
  const heading = container.previousElementSibling;
  const title = make("title", { id: `${container.id}-title` }, heading?.textContent ?? "Trend chart");
  const description = make("desc", { id: `${container.id}-description` },
    `Counts for ${series.map(item => item.name).join(" and ")} in each time bucket.`);
  svg.replaceChildren(title, description);
  svg.setAttribute("aria-labelledby", `${container.id}-title ${container.id}-description`);
  svg.setAttribute("viewBox", `0 0 ${width} ${height}`);
  svg.style.width = `${width}px`;
  container.querySelector(".run-chart-legend").replaceChildren(...series.map((item, index) => {
    const entry = document.createElement("span");
    const swatch = document.createElement("span");
    swatch.className = `run-chart-swatch run-chart-${item.color}`;
    swatch.setAttribute("aria-hidden", "true");
    entry.append(swatch, document.createTextNode(item.name));
    return entry;
  }));

  const ySteps = Math.min(4, maxY);
  for (let step = 0; step <= ySteps; step++) {
    const value = series[0]?.unit === "USD"
      ? Number((maxY * step / ySteps).toFixed(series[0].tickPrecision ?? 4))
      : Math.round(maxY * step / ySteps);
    const position = y(value);
    svg.append(make("line", { x1: margin.left, x2: width - margin.right, y1: position, y2: position, class: "run-chart-grid" }));
    svg.append(make("text", { x: margin.left - 10, y: position + 4, "text-anchor": "end", class: "run-chart-tick" }, value));
  }

  starts.forEach((time, index) => {
    const position = x(index);
    svg.append(make("line", { x1: position, x2: position, y1: margin.top + plotHeight, y2: margin.top + plotHeight + 5, class: "run-chart-axis" }));
    if (period === "1" && index % 3 !== 0) return;
    const timestamp = new Date(time + (period === "120" ? bucketSize / 2 : 0));
    const label = Number.isNaN(timestamp.valueOf()) ? "Unknown date" :
      period === "1" ? timestamp.toISOString().slice(11, 16) :
      `${timestamp.getUTCFullYear()}-${String(timestamp.getUTCMonth() + 1).padStart(2, "0")}` +
      (period === "120" ? "" : `-${String(timestamp.getUTCDate()).padStart(2, "0")}`);
    svg.append(make("text", { x: position, y: margin.top + plotHeight + 22, "text-anchor": "middle", class: "run-chart-tick" }, label));
  });

  if (lines.some(item => item.buckets.some(bucket => bucket.observations > 0))) {
    for (const item of lines) {
      const points = item.buckets.map(bucket => !item.observedOnly || bucket.observations > 0);
      const path = item.buckets.flatMap((bucket, index) => points[index]
        ? [ `${points[index - 1] ? "L" : "M"} ${x(index)} ${y(bucket.value)}` ]
        : []).join(" ");
      svg.append(make("path", { d: path, class: `run-chart-line run-chart-${item.color}` }));
      for (const [index, bucket] of item.buckets.entries()) {
        if (!points[index]) continue;
        svg.append(make("circle", { cx: x(index), cy: y(bucket.value), r: 4, class: `run-chart-point run-chart-${item.color}` }));
      }
    }
  } else {
    svg.append(make("text", { x: margin.left + plotWidth / 2, y: margin.top + plotHeight / 2, "text-anchor": "middle", class: "run-chart-tick" },
      series[0]?.emptyMessage ?? "No activity recorded in this period."));
  }

  svg.append(make("line", { x1: margin.left, x2: width - margin.right, y1: margin.top + plotHeight, y2: margin.top + plotHeight, class: "run-chart-axis" }));
  svg.append(make("text", { x: margin.left + plotWidth / 2, y: height - 8, "text-anchor": "middle", class: "run-chart-label" }, period === "1" ? "Hour starting (UTC)" : "Time"));
  svg.append(make("text", { x: 16, y: margin.top + plotHeight / 2, transform: `rotate(-90 16 ${margin.top + plotHeight / 2})`, "text-anchor": "middle", class: "run-chart-label" }, series[0]?.unit ?? "Total count"));
  container.hidden = false;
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
    for (const key of ["scanned", "failures", "proposed"]) {
      document.getElementById(key).textContent = run[key] ?? "—";
    }
    document.getElementById("open-issues-count").textContent = run.open_issues ?? "—";
    document.getElementById("open-pull-requests-count").textContent = run.open_pull_requests ?? "—";
    document.getElementById("new-issues").textContent = run.new_issues ?? "—";
    document.getElementById("subagents-started").textContent = run.subagents_started ?? "—";
    document.getElementById("skill-reads").textContent = run.skill_reads ?? "—";
    document.getElementById("tool-calls").textContent = run.unique_tools_called ?? "—";
    document.getElementById("coverage-note").hidden = !run.incomplete;
    if (run.updated_at) updated.textContent = `Last updated ${run.updated_at.replace("T", " ").replace("Z", " UTC")}.`;
  }
  renderOpenItems("open-issues", run?.items, "issue");
  renderOpenItems("open-pull-requests", run?.items, "pull_request");
}

function activityTools(activity) {
  if (Array.isArray(activity?.called_tools)) return activity.called_tools;
  const tools = activity?.tools;
  const innerTools = activity?.inner_tools;
  if (!Array.isArray(tools) && !Array.isArray(innerTools)) return null;
  const totals = new Map();
  for (const tool of tools ?? []) {
    // exec is the wrapper invocation. Its actual tools are represented by inner_tools.
    if (tool.name !== "exec" || innerTools == null) totals.set(tool.name, (totals.get(tool.name) ?? 0) + tool.calls);
  }
  for (const tool of innerTools ?? []) {
    totals.set(tool.name, (totals.get(tool.name) ?? 0) + tool.calls);
  }
  return [...totals].map(([name, calls]) => ({ name, calls }));
}

function activityCount(activity) {
  const tools = activity?.called_tools != null || activity?.inner_tools != null
    ? activityTools(activity) : activity?.tools;
  return tools?.reduce((total, tool) => total + tool.calls, 0) ?? null;
}

async function renderTrends() {
  const containers = new Map(Array.from(document.querySelectorAll(".run-chart"), container => [container.id, container]));
  const response = await fetch("../../data/latest-run.json", { cache: "no-cache" });
  if (!response.ok) throw new Error(response.statusText);
  const run = await response.json();
  if (run?.updated_at) updated.textContent = `Last updated ${run.updated_at.replace("T", " ").replace("Z", " UTC")}.`;
  let history = run?.run_history ?? [];
  let report;
  const reportResponse = await fetch("../../data/index.json", { cache: "no-cache" });
  if (!reportResponse.ok) throw new Error(reportResponse.statusText);
  report = await reportResponse.json();
  if (report.records?.length) {
    history = report.records.map(record => ({
        run: record.run.id,
        time: record.run.finished_at ?? record.run.started_at,
        failures: record.cases.length,
        subagents_started: record.activity?.subagents_started ?? null,
        skills: record.activity?.skills ?? null,
        tools: record.activity?.tools ?? null,
        inner_tools: record.activity?.inner_tools ?? null,
        called_tools: activityTools(record.activity),
        tool_calls: activityCount(record.activity),
        skill_reads: record.activity?.skills?.reduce((sum, skill) => sum + skill.reads, 0) ?? null,
        agent_tool_calls: record.activity?.agents?.map(agent => ({
          name: agent.name,
          calls: activityCount(agent),
          cost_usd: agent.thread_cost_usd ?? null,
        })) ?? [],
        cost_usd: record.activity?.totals?.cost_usd ?? null,
      }));
  }
  let trendEvents = run?.trend_events;
  if (!trendEvents) {
    const submitted = new Map();
    const merged = new Map();
    for (const record of report?.records ?? []) {
      const time = record.run.finished_at ?? record.run.started_at;
      for (const item of record.cases ?? []) {
        if (item.status === "pr_proposed" && item.pr_url && !submitted.has(item.pr_url)) {
          submitted.set(item.pr_url, { time, value: 1 });
        }
        const mergedAt = item.pull_request_outcome?.merged_at;
        if (item.pr_url && mergedAt) merged.set(item.pr_url, { time: mergedAt, value: 1 });
      }
    }
    trendEvents = {
      issues_created: report?.inventory?.events
        ? report.inventory.events.filter(item => item.type === "issue").map(item => ({ time: item.created_at, value: 1 }))
        : (report?.inventory?.items ?? run?.items ?? []).filter(item => item.type === "issue" && item.created_at)
          .map(item => ({ time: item.created_at, value: 1 })),
      prs_submitted: report?.inventory?.events
        ? report.inventory.events.filter(item => item.type === "pull_request").map(item => ({ time: item.created_at, value: 1 }))
        : [...submitted.values()],
      prs_merged: report?.inventory?.events
        ? report.inventory.events.filter(item => item.type === "pull_request" && item.merged_at)
          .map(item => ({ time: item.merged_at, value: 1 }))
        : [...merged.values()],
    };
  }
  const agentNames = [...new Set(history.flatMap(item => (item.agent_tool_calls ?? []).filter(agent => agent.calls != null).map(agent => agent.name)))];
  const seriesByChart = new Map([
    ["failure-count-chart", [{ name: "Failing workflows", color: "red", events: history.map(item => ({ time: item.time, value: item.failures })) }]],
    ["issues-created-chart", [{ name: "Issues created", color: "green", emptyMessage: "No issues were created in this period.", events: trendEvents.issues_created ?? [] }]],
    ["pull-requests-chart", [
      { name: "Pull requests created", color: "green", events: trendEvents.prs_submitted ?? [] },
      { name: "Pull requests merged", color: "blue", events: trendEvents.prs_merged ?? [] },
    ]],
    ["activity-chart", [
      { name: "Subagents invoked", color: "blue", events: (history ?? [])
        .filter(item => item.subagents_started != null)
        .map(item => ({ time: item.time, value: item.subagents_started })) },
      { name: "Skills read", color: "green", events: (history ?? [])
        .filter(item => item.skill_reads != null)
        .map(item => ({ time: item.time, value: item.skill_reads })) },
    ]],
    ["tool-calls-chart", [{ name: "Tool calls", color: "green", unit: "Calls", observedOnly: true, events: history
      .filter(item => item.tool_calls != null)
      .map(item => ({ time: item.time, value: item.tool_calls })) }]],
    ["agent-tool-calls-chart", (agentNames.length ? agentNames : [null]).map((name, index) => ({
      ...(name == null ? { name: "Tools called per agent", events: [], emptyMessage: "No per-agent tool-call data is available for runs in this period." } : {}),
      name: name ?? "Tools called per agent",
      color: ["blue", "green", "red"][index % 3],
      unit: "Calls",
      observedOnly: true,
      emptyMessage: "No per-agent tool-call data is available for runs in this period.",
      events: name == null ? [] : history.flatMap(item => {
        const agent = item.agent_tool_calls?.find(entry => entry.name === name);
        return agent?.calls != null ? [{ time: item.time, value: agent.calls }] : [];
      }),
    }))],
    ["cost-chart", [{ name: "Cost", color: "purple", unit: "USD", observedOnly: true,
      emptyMessage: "No cost estimates are available for runs in this period.", events: history
      .filter(item => item.cost_usd != null)
      .map(item => ({ time: item.time, value: item.cost_usd })) }]],
  ]);
  const period = document.getElementById("trend-period");
  function renderTopActivity(container, entries, measure, activity, limit) {
    const now = Date.now();
    const days = Number(period.value);
    const today = new Date();
    const start = period.value === "7"
      ? Date.UTC(today.getUTCFullYear(), today.getUTCMonth(), today.getUTCDate()) - 6 * 86400000
      : now - days * 86400000;
    const totals = new Map();
    for (const item of history ?? []) {
      const time = Date.parse(item.time);
      if (!Number.isFinite(time) || time < start || time > now || !Array.isArray(item[entries])) continue;
      for (const { name, [measure]: count } of item[entries]) {
        if (typeof name !== "string") continue;
        if (measure === "cost_usd" && count == null) {
          if (!totals.has(name)) totals.set(name, null);
          continue;
        }
        if (!Number.isFinite(count) || count < 0 || (count === 0 && measure !== "cost_usd")) continue;
        // Older reports could store a shell brace group as a single skill name.
        const names = entries === "skills" && /^\{[A-Za-z0-9_.-]+(,[A-Za-z0-9_.-]+)+\}$/.test(name)
          ? new Set(name.slice(1, -1).split(","))
          : [name];
        for (const entry of names) {
          totals.set(entry, (totals.get(entry) ?? 0) + count);
        }
      }
    }
    const ranked = [...totals]
      .sort((a, b) => (b[1] ?? -1) - (a[1] ?? -1) || a[0].localeCompare(b[0])).slice(0, limit);
    const wrapper = document.createElement("div");
    if (ranked.length) {
      wrapper.className = "ranked-activity-table-wrap";
      const table = document.createElement("table");
      const head = table.createTHead().insertRow();
      const firstHeading = document.createElement("th");
      firstHeading.scope = "col";
      firstHeading.textContent = entries === "skills" ? "Skill" : entries === "called_tools" ? "Tool" : "Agent";
      const countHeading = document.createElement("th");
      countHeading.scope = "col";
      countHeading.textContent = measure === "reads" ? "Times read"
        : measure === "calls" ? "Times called" : "Estimated cost";
      head.append(firstHeading, countHeading);
      const body = table.createTBody();
      for (const [name, total] of ranked) {
        const row = body.insertRow();
        row.dataset.count = total ?? -1;
        row.insertCell().textContent = name;
        row.insertCell().textContent = total == null ? "—" : measure === "cost_usd" ? `$${total.toFixed(6)}` : total;
      }
      wrapper.append(table);
      enableRunSort(table, 1, "descending");
    } else {
      wrapper.textContent = "No " + activity + " recorded in this period.";
    }
    container.replaceChildren(wrapper);
    container.hidden = false;
  }
  function renderPeriod() {
    for (const [id, series] of seriesByChart) renderTrendChart(containers.get(id), series, period.value);
    renderTopActivity(containers.get("top-skills-chart"), "skills", "reads", "skill reads", 10);
    renderTopActivity(containers.get("top-tools-chart"), "called_tools", "calls", "tool calls across all agents", 100);
    renderTopActivity(containers.get("agent-cost-chart"), "agent_tool_calls", "cost_usd", "costs by agent", Infinity);
  }
  period.addEventListener("change", renderPeriod);
  renderPeriod();
}

const trendsCharts = document.querySelectorAll(".run-chart");
if (trendsCharts.length) renderTrends().catch(error => {
  for (const chart of trendsCharts) {
    chart.hidden = false;
    const heading = chart.previousElementSibling;
    if (heading?.matches("h2")) heading.textContent = "Trends unavailable";
  }
  console.error(error);
});

const runLink = document.getElementById("run-link");
if (runLink) renderLatestRun(runLink).catch(error => {
  runLink.textContent = "Could not load the latest run.";
  console.error(error);
});
