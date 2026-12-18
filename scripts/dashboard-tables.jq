def judgement($value; $goal):
  if $value == null then "None" elif $value >= $goal then "Pass" else "Fail" end;

def duration:
  (. * 60 | round) as $seconds
  | "\($seconds / 60 | floor) min" + (if $seconds % 60 == 0 then "" else " \($seconds % 60) s" end);

def row($key; $name; $goal; $result; $verdict):
  "| <span data-metric=\"\($key)\">\($name)</span> | \($goal) | \($result) | \($verdict) |";

def monthly_seconds: map(. * 60 | round) | add // 0;

def total_savings:
  (.months | map_values(monthly_seconds)) as $seconds
  | (.standards.monthly_minutes | add) as $goal
  | def badge($saved; $target):
      judgement($saved; $target * 60) as $status
      | "<span data-seconds=\"\($saved)\" data-verdict=\"\($status)\">\($status)</span>";
    ($goal * ($seconds | length)) as $target
  | ($seconds | add // 0) as $total
  | "| <span id=\"all-months\">All reported months</span> | \($target) min | **\($total / 60 | duration)** | \(badge($total; $target)) |",
    ($seconds | to_entries | sort_by(.key) | reverse[]
     | "| \(.key) | \($goal) min | \(.value / 60 | duration) | \(badge(.value; $goal)) |");

def savings($month):
  .standards.monthly_minutes as $goals | .months[$month] as $values
  | {lint:"Lint", formatting:"Formatting",
     sca:"Software Composition Analysis", sast:"Static Application Security Testing",
     dast:"Dynamic Application Security Testing"} | to_entries[]
  | $goals[.key] as $goal
  | $values[.key] as $minutes
  | row(.key; .value; ($goal | duration); ($minutes | duration); judgement($minutes; $goal));

def performance:
  .rates as $rates | .standards.percentages as $goals
  | {scan:"Repository scan coverage", coverage:"Workflow failure detection coverage",
     precision:"Workflow failure detection precision", diagnosis:"Root cause identification accuracy",
     style:"Style compliance", quality:"Quality compliance", security:"Security compliance",
     repair:"Root cause resolution rate", post_merge:"Post-merge workflow success rate",
     end_to_end:"End-to-end repair success rate"} | to_entries[]
  | $rates[.key] as [$passed, $total] | $goals[.key] as $goal
  | (if $total > 0 and $passed != null then 100 * $passed / $total else null end) as $percent
  | (if $percent == null then "Unavailable" else "\($percent * 100 | round / 100)%" end) as $display
  | row(.key; .value; "\($goal)%"; "\($display) (\($passed // "unknown") of \($total))"; judgement($percent; $goal));

.updated_at[:7] as $month |
"## Total Estimated Maintainer Time Saved",
"",
"| Period | Goal | Estimated Time Saved | Judgement |",
"| --- | ---: | ---: | --- |",
total_savings,
"<!-- DASHBOARD -->",
"| Maintenance | Goal | **Estimated Time Saved** | Judgement |",
"| --- | ---: | ---: | --- |",
savings($month),
"",
"## Measures of Performance",
"",
"Results cover all reported runs. Judgements use unrounded percentages.",
"",
"| Metric | Goal | Result | Judgement |",
"| --- | ---: | ---: | --- |",
performance,
"",
"<p class=\"dashboard-updated\">Last updated \(.updated_at | sub("T"; " ") | sub("Z$"; " UTC")).</p>"
