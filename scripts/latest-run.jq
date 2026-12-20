# Older reports lack an inventory or an explicit previous PR field.
def day: fromdateiso8601 / 86400 | floor;
def item($today):
  if (.repository | test("\\Adeathlabs/[A-Za-z0-9_.-]+\\z"; "i"))
     and (.repository | split("/") | last | IN(".", "..") | not)
     and (.number | type == "number" and . > 0 and floor == .)
     and (.type | IN("issue", "pull_request")) and (.title | type == "string")
  then {repository, number, type, title, days: ([$today - (.created_at | day), 0] | max)}
  else error("Invalid public inventory item") end;

.inventory as $inventory
| .records[-1] as $record
| if $record == null then null else
    $record
    | .discovery.repositories as $repos
    | (.metrics.selection_known != false and all(.cases[]; .status != "unselected")) as $known
    | {
        id: .run.id,
        scanned: (if $repos then [$repos[] | select(.scanned)] | length else null end),
        incomplete: (($repos | length) == 0 or any($repos[]?; .scanned != true)),
        failures: (.cases | length),
        previous: (if $known and all(.cases[]; .status != "no_change" or has("previous_pr_url"))
          then [.cases[] | select(.status == "no_change") | .previous_pr_url | strings] | unique | length
          else null end),
        proposed: (if $known then [.cases[] | select(.status == "pr_proposed") | .pr_url | strings] | unique | length
          else null end),
        updated_at: ($inventory.updated_at // .run.finished_at),
        items: (if $inventory and ($repos | length) > 0 then
          ($inventory.updated_at | day) as $today | $inventory.items | map(item($today))
          else null end)
      }
  end
