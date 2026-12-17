def keys_are($expected):
  type == "object" and (keys | sort) == ($expected | sort);
def monthly_keys: ["lint", "formatting", "sca", "sast", "dast"];
def percentage_keys: ["scan", "coverage", "precision", "diagnosis", "style", "quality", "security", "repair", "post_merge", "end_to_end"];
if length != 1 then error("expected one standards configuration") else .[0] end |
if (keys_are(["monthly_minutes", "percentages"]) and
    (.monthly_minutes | keys_are(monthly_keys)) and
    (.percentages | keys_are(percentage_keys)) and
    ([.monthly_minutes[]] | all(.[]; type == "number" and . >= 0 and floor == . and . <= 9007199254740991)) and
    ([.monthly_minutes[]] | add <= 9007199254740991) and
    ([.percentages[]] | all(.[]; type == "number" and . >= 0 and . <= 100)))
then . else error("invalid standards configuration") end
