#!/bin/sh
set -eu

readonly REPORT_FILE=repair-plan.md

parse_plan() {
  jq -eRs '
    def trim_blank_lines:
      sub("\\A(?:[ \\t]*\\n)+"; "") | sub("(?:\\n[ \\t]*)+\\z"; "");

    def parse_repair($number):
      def split_section($label):
        split("\n\($label):\n") |
        if length == 2 then . else
          error("repair \($number) must contain one \($label): label in order")
        end;

      split_section("Discussion") as [$issue, $remaining] |
      ($remaining | split_section("Recommendation")) as [$discussion, $recommendation] |
      {issue: $issue, discussion: $discussion, recommendation: $recommendation} |
      map_values(trim_blank_lines) |
      if all(.[]; test("\\S") and (test("(?m)^(Issue|Discussion|Recommendation):$") | not))
      then .
      else error("repair \($number) has a blank section or a misplaced label")
      end;

    gsub("\r\n"; "\n") |
    if test("\\A\\s*No issues recorded\\.\\s*\\z") then
      []
    else
      ("\n" + . + "\n" | split("\nIssue:\n")) as $sections |
      if ($sections | length) < 2 or ($sections[0] | test("\\S")) then
        error("expected a standalone Issue: label or No issues recorded.")
      else
        [$sections[1:] | to_entries[] | .key as $index | .value | parse_repair($index + 1)]
      end
    end
  '
}

render_plan() {
  jq -er '
    if length == 0 then
      "# Repair Plan\n\nNo issues recorded."
    else
      "# Repair Plan",
      (to_entries[] | .key as $index | .value |
        "\n## Repair \($index + 1)\n\n### Issue\n\n\(.issue)\n\n### Discussion\n\n\(.discussion)\n\n### Recommendation\n\n\(.recommendation)")
    end
  '
}

main() {
  if [ "$#" -gt 1 ]; then
    printf 'Usage: %s [INPUT.txt|-]\n' "${0##*/}" >&2
    printf 'Reads labeled text from a file or stdin, prints JSON, and writes %s.\n' "$REPORT_FILE" >&2
    return 2
  fi

  input=${1--}
  if [ "$input" != '-' ]; then
    exec < "$input"
  fi

  if [ -d "$REPORT_FILE" ]; then
    printf 'Report path is a directory: %s\n' "$REPORT_FILE" >&2
    return 1
  fi

  report_directory=$(mktemp -d ./.repair-plan.XXXXXX)
  staged_report=$report_directory/$REPORT_FILE
  parsed_plan=$report_directory/plan.json
  trap 'rm -f "$staged_report" "$parsed_plan"; rmdir "$report_directory"' 0
  trap 'exit 1' HUP INT TERM

  parse_plan > "$parsed_plan"
  render_plan < "$parsed_plan" > "$staged_report"
  mv -f "$staged_report" "$REPORT_FILE"
  cat "$parsed_plan"
}

main "$@"
