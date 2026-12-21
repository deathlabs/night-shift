include "public-activity";
include "pricing";

# Only reprice a single thread with explicit model and cache accounting.
def recover_cost:
  if .thread_cost_usd != null or .thread_cached_input_tokens == null or .threads != 1 then .
  else .thread_cost_usd = ({model, input_tokens: .thread_input_tokens,
    cached_input_tokens: .thread_cached_input_tokens, output_tokens: .thread_output_tokens}
    | cost($rates[0])) end;

. as $snapshot
| $measurement | select(length == 1) | .[0]
| select(.schema_version == 1 and .run.id == $snapshot.run.id
         and .run.attempt == $snapshot.run.attempt and .activity != null)
| if (.activity.agents | type) == "array" then
    .activity.agents |= map(recover_cost)
    | if .activity.totals.cost_usd == null and .activity.totals.threads > 0
         and .activity.totals.threads == ([.activity.agents[].threads] | add)
         and all(.activity.agents[]; .thread_cost_usd != null)
      then .activity.totals.cost_usd = ([.activity.agents[].thread_cost_usd] | add | round6)
      else . end
  else . end
| public_activity as $recovered
| $snapshot
| .activity as $old
| .activity = ($recovered + ($old | with_entries(select(.value != null))))
| if $old.totals.cost_usd == null and $recovered.totals.cost_usd != null then
    .activity.totals.cost_usd = $recovered.totals.cost_usd
  else . end
| if ($recovered.agents | length) > 0 then
    .activity.agents = ([$recovered.agents[], $old.agents[]?]
      | group_by(.name) | map(map(with_entries(select(.value != null))) | add))
  else . end
