# ---------------------------------------------------------
# Set default values.
# ---------------------------------------------------------

.DEFAULT_GOAL := docs
PORT ?= 8001
FUTURE_DOCS := local/future-docs
export PORT REPORT

# ---------------------------------------------------------
# Build the dashboard.
# ---------------------------------------------------------

.PHONY: dashboard
.SILENT: dashboard
dashboard:
	./scripts/build-dashboard.sh

# ---------------------------------------------------------
# Build the docs.
# ---------------------------------------------------------

.PHONY: docs
.SILENT: docs
docs: dashboard
	./scripts/build-docs.sh

# ---------------------------------------------------------
# Build the future docs.
# ---------------------------------------------------------

.PHONY: trends
.SILENT: trends
trends: scripts/codex_session_stats.py
	python3 "$<" ~/.codex/sessions -o "$@"

.PHONY: future-docs
.SILENT: future-docs
future-docs: trends
	jq -c -L scripts --slurpfile rates config/pricing.json -f "$(FUTURE_DOCS)/activity.jq" "$<" > "$(FUTURE_DOCS)/content/activity.json"
	cp docs/src/content/assets/dashboard.js docs/src/content/assets/dashboard.css docs/src/content/assets/theme.css "$(FUTURE_DOCS)/content/"
	uvx --from "$$(cat docs/requirements.txt)" zensical serve \
		--config-file "$(FUTURE_DOCS)/zensical.toml" --dev-addr "127.0.0.1:$(PORT)"
