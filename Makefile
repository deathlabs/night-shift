# ---------------------------------------------------------
# Default settings.
# ---------------------------------------------------------

.DEFAULT_GOAL := check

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
