def round6: if . == null then null else . * 1000000 | round / 1000000 end;
# Cost in USD from per-million-token rates. Cached input is part of input_tokens.
def cost($pricing): . as $usage
  | ($pricing.models[$usage.model // ""]) as $rate
  | if $usage == null or $rate == null or $usage.input_tokens == null or $usage.output_tokens == null
    then null
    else ((($usage.input_tokens - $usage.cached_input_tokens) * $rate.input_per_million
          + $usage.cached_input_tokens * ($rate.cached_input_per_million // $rate.input_per_million)
          + $usage.output_tokens * $rate.output_per_million) / 1000000) | round6
    end;
