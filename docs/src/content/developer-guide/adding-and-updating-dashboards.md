# Adding and Updating Dashboards

## Adding Trends

The [Trends page](../dashboards/trends.md) charts failing workflows discovered in each recorded Night Shift run. Keep its run history data, page markup, and chart rendering aligned:

* `scripts/get-tracked-items.sh --latest-run-events` collects creation dates for Night Shift authored issues and pull requests, plus merge dates for pull requests. `scripts/refresh-latest-run.sh` stores those events in the report inventory.
* `scripts/latest-run.jq` builds `run_history` from `data/index.json`. Each entry contains the run timestamp, the number of cases in that run, and recorded skill reads when available. It also prepares trend events from the refreshed public inventory. Use the completion time when available and the start time otherwise.
* `docs/src/content/dashboards/trends.md` provides the chart container and accessible SVG labels.
* `docs/src/content/assets/dashboard.js` loads the generated history. Past 7 days shows one aggregate per UTC date. Past 30 days groups the range into 4 buckets; Past 120 days groups it into 4 monthly buckets. X axis labels use UTC dates formatted as `YYYY-MM-DD`, or `YYYY-MM` for Past 120 days; the Y axis shows the total count of failing workflows per bucket. The top skills chart ranks recorded reads from runs inside the selected period.
* `docs/src/content/assets/dashboard.css` styles the chart for the documentation theme and allows horizontal scrolling when history grows.

When adding another trend, first define the recorded value and its time source. Add that data to the generated report output, then update the chart markup and rendering so its labels describe the plotted values. Add the new page to `docs/src/zensical.toml` and link it from the dashboards index. Preview the change using [Proposing a Change to the Docs](proposing-a-change-to-the-docs.md).
