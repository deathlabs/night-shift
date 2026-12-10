# ---------------------------------------------------------
# Default settings.
# ---------------------------------------------------------

.DEFAULT_GOAL := check
DEV_ADDR ?= localhost:8001

# ---------------------------------------------------------
# Check, test, and format the Night Shift source.
# ---------------------------------------------------------

.PHONY: check
.SILENT: check
check:
	ruff check night_shift tests
	ruff format --check night_shift tests

.PHONY: test
.SILENT: test
test:
	python3 -m unittest discover -s tests -v

.PHONY: format
.SILENT: format
format:
	ruff format night_shift tests

# ---------------------------------------------------------
# Build and serve the docs locally.
# ---------------------------------------------------------

.PHONY: docs
.SILENT: docs
docs:
	cd docs/src && \
		uv run --locked zensical build --strict && \
		exec uv run --locked zensical serve --dev-addr "$(DEV_ADDR)"
