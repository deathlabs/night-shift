.discussions as $d
| if ($d.frequency == "weekly"
    and ($d.week_starts_on | IN("monday","tuesday","wednesday","thursday","friday","saturday","sunday"))
    and ($d.organization | test("^[A-Za-z0-9-]+$"))
    and ($d.repository | test("^[A-Za-z0-9_.-]+$"))
    and ($d.category | test("^[A-Za-z0-9-]+$"))
    and ($d.timezone | test("^[A-Za-z0-9_+/-]+$"))
    and (.triggers | [.scheduled,.manual] | all(.[]; type == "boolean"))
    and (.sections | [.summary,.needs_attention,.pull_requests,.issues,.feedback,.run_results]
      | all(.[]; type == "boolean") and any(.[]; .)))
  then "owner=\($d.organization)", "repo=\($d.repository)",
    "enabled=\(if env.GITHUB_EVENT_NAME == "schedule" then .triggers.scheduled else .triggers.manual end)"
  else error("Invalid reporting configuration") end
