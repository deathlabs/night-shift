<div class="trends-page-header">
  <h1>Trends</h1>
  <select id="trend-period" aria-label="Trend time period">
    <option value="7" selected>Past 7 days</option>
    <option value="30">Past 30 days</option>
    <option value="120">Past 120 days</option>
  </select>
</div>

<div id="failure-count-chart" class="run-chart" hidden>
  <h3>Workflows over time</h3>
  <svg role="img" aria-labelledby="failure-chart-title failure-chart-description"></svg>
  <div class="run-chart-legend" aria-hidden="true"></div>
</div>

<div id="issues-created-chart" class="run-chart" hidden>
  <h3>Issues over time</h3>
  <svg role="img" aria-labelledby="issues-chart-title issues-chart-description"></svg>
  <div class="run-chart-legend" aria-hidden="true"></div>
</div>

<div id="pull-requests-chart" class="run-chart" hidden>
  <h3>Pull requests over time</h3>
  <svg role="img" aria-labelledby="prs-chart-title prs-chart-description"></svg>
  <div class="run-chart-legend" aria-hidden="true"></div>
</div>
