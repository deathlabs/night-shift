# ---------------------------------------------------------
# Set default values.
# ---------------------------------------------------------

.DEFAULT_GOAL := docs
PORT ?= 8001
export PORT REPORT

# ---------------------------------------------------------
# Generate the dashboard.
# ---------------------------------------------------------

.PHONY: dashboard
.SILENT: dashboard
dashboard:
	./scripts/build-dashboard.sh

# ---------------------------------------------------------
# Preview the docs.
# ---------------------------------------------------------

.PHONY: docs
.SILENT: docs
docs: dashboard
	sh scripts/preview-docs.sh
