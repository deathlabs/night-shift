# Compare by item URL and reply kind/ID. Never reproduce comment bodies.
def changed($old):
  if $old == null then "New"
  elif .state != $old.state then (if .state == "open" then "Reopened" elif .merged then "Merged" else "Closed" end)
  else null end;

def attention:
  if .state == "open" and .type == "pull_request" then
    [if .failing then "Failing Actions checks" else empty end,
     if (.replies | map(select(.kind == "review" and (.state | IN("CHANGES_REQUESTED","APPROVED","DISMISSED"))))
         | group_by(.login) | any(.[]; max_by(.id).state == "CHANGES_REQUESTED"))
     then "Changes requested" else empty end]
  else [] end;

def status:
  if .merged then "Merged"
  elif .state == "closed" then "Closed"
  elif .type == "issue" then "Open"
  elif .draft then "Draft"
  elif any(.replies[]; .kind == "review") then "Open"
  else "Awaiting tracked review" end;

def item:
  # Keep titles inside a code span and prevent multiline Markdown or mentions.
  (.title // "" | gsub("[\\r\\n`@]"; " ") | .[:120]) as $title
  | "[\(.repository)#\(.number)](\(.url)) `\($title)`";

def section($name; $rows):
  "### \($name)\n\n" + (if ($rows|length) == 0 then "None." else ($rows|map("* " + .)|join("\n")) end);

def inventory($type):
  [.[] | select(.type == $type and (.state == "open" or .change != null))
   | item + " — " + (if .change and .change != status then .change + " · " else "" end) + status];

$config[0].sections as $show
| INDEX($previous[0][]; .url) as $before
| map($before[.url] as $old
    | . + {change: changed($old), attention: attention,
      feedback: [.replies[] | . as $reply
        | select(($first and .kind == "review" and .submitted_at != null and .submitted_at < env.RUN_STARTED_AT) | not)
        | select(any($old.replies[]?; .id == $reply.id and .kind == $reply.kind) | not)]}) as $items
| $coverage[0].repositories as $repos
| [$repos[] | select(.scanned)] as $scanned
| [
    if ($repos|length) == 0 or ($scanned|length) != ($repos|length) then
      "**Incomplete coverage.** Scanned \($scanned|length) of \($repos|length) repositories. The previous comparison point remains in use."
    else empty end,
    if $first then "No earlier snapshot available. Changes cover this run only." else empty end,
    if $show.summary then
      section("Summary"; [
        "Repositories scanned **\($scanned|length)**",
        "Open pull requests **\([$items[] | select(.type == "pull_request" and .state == "open")] | length)**",
        "Open issues **\([$items[] | select(.type == "issue" and .state == "open")] | length)**",
        "New items or state changes **\([$items[] | select(.change)] | length)**",
        "Items needing attention **\([$items[] | select(.attention != [])] | length)**"
      ])
    else empty end,
    if $show.needs_attention then section("Needs attention"; [$items[] | select(.attention != []) | item + " — " + (.attention|join(", "))]) else empty end,
    if $show.pull_requests then section("Pull requests"; $items | inventory("pull_request")) else empty end,
    if $show.issues then section("Issues"; $items | inventory("issue")) else empty end,
    if $show.feedback then section("New feedback"; [$items[] | item as $link | .feedback[]
      | "\(.login) · \(.state // .kind | ascii_downcase | gsub("_"; " ")) on \($link)"]) else empty end,
    if $show.run_results then
      section("Run results"; [
        "Workflow failures found **\($failures|length)**",
        if $fix[0].cases == null or $fix[0].selection_known == false then "Repair results unavailable."
        else
          "Repairs proposed **\([$fix[0].cases[] | .pr_url // empty] | unique | length)**",
          "Failed attempts **\([$fix[0].cases[] | select(.status == "failed")] | length)**"
        end
      ])
    else empty end
  ] | join("\n\n")
| if utf8bytelength > 60000 then .[:14000] | sub("[^\\n]*$"; "") + "\nReport truncated. See the workflow run for the full inventory." else . end
