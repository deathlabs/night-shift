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
    $seconds | to_entries | sort_by(.key) | reverse[]
  | "| <span data-month=\"\(.key)\">\(.key)</span> | \($goal) min | \(.value / 60 | duration) | \(badge(.value; $goal)) |";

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
  | def metric($key; $name; $singular; $plural; $outcome; $empty):
      $rates[$key] as [$passed, $total] | $goals[$key] as $goal
      | (if $total == 1 then $singular else $plural end) as $unit
      | (if $total > 0 and $passed != null then 100 * $passed / $total else null end) as $percent
      | (if $total == 0 then $empty
         elif $passed == null then "Outcome unknown for \($total) \($unit)"
         else "\($passed) of \($total) \($unit) \($outcome)"
         end) as $count
      | (if $percent == null then "—" else "<strong>\($percent * 100 | round / 100)%</strong>" end) as $display
      | "<tr><td><span data-metric=\"\($key)\">\($name)</span></td><td>\($goal)%</td><td>\($count)</td><td>\($display)</td><td>\(judgement($percent; $goal))</td></tr>";
    def compliance($key; $name):
      metric($key; $name; "proposal"; "proposals"; "passed"; "No applicable proposals");
    metric("coverage"; "Workflow failure detection coverage"; "verified failure"; "verified failures"; "found"; "No verified failures"),
    metric("precision"; "Workflow failure detection precision"; "assessed report"; "assessed reports"; "correct"; "No assessed reports"),
    metric("diagnosis"; "Root cause identification accuracy"; "diagnosis"; "diagnoses"; "correct"; "No assessed diagnoses"),
    compliance("style"; "Style compliance"),
    compliance("quality"; "Quality compliance"),
    compliance("security"; "Security compliance"),
    metric("repair"; "Root cause resolution rate"; "repair"; "repairs"; "successful"; "No assessed repairs"),
    metric("post_merge"; "Post-merge workflow success rate"; "workflow"; "workflows"; "passed"; "No verified post-merge results"),
    metric("end_to_end"; "End-to-end repair success rate"; "verified eligible failure"; "verified eligible failures"; "resolved"; "No verified eligible failures");

.updated_at[:7] as $month |
"## Total Time Saved (Estimated)",
"",
"| Period | Goal | Estimated Time Saved | Judgement |",
"| --- | --- | --- | --- |",
total_savings,
"<!-- DASHBOARD -->",
"| Maintenance | Goal | **Estimated Time Saved** | Judgement |",
"| --- | --- | --- | --- |",
savings($month),
"",
"## Measures of Performance",
"",
"Results cover all reported runs. Judgements use unrounded percentages.",
"",
"<table id=\"performance\">",
"<colgroup span=\"2\"></colgroup><colgroup span=\"2\"></colgroup><colgroup></colgroup>",
"<thead><tr><th scope=\"col\">Metric</th><th scope=\"col\">Goal</th><th colspan=\"2\" scope=\"colgroup\">Result</th><th scope=\"col\">Judgement</th></tr></thead>",
"<tbody>",
performance,
"</tbody></table>",
"",
"<p class=\"dashboard-updated\">Last updated \(.updated_at | sub("T"; " ") | sub("Z$"; " UTC")).</p>"
