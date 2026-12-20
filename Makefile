# ---------------------------------------------------------
# Set default values.
# ---------------------------------------------------------

.DEFAULT_GOAL := docs
PORT ?= 8001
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
