# ---------------------------------------------------------
# Configure the local dashboard build.
# ---------------------------------------------------------

.DEFAULT_GOAL := preview

SITE_DIR := site
DASHBOARD_DIR := $(SITE_DIR)/dashboard
TARGET_DIR := $(DASHBOARD_DIR)/target
WASM_TARGET := wasm32-unknown-unknown
WASM_FILE := $(TARGET_DIR)/$(WASM_TARGET)/release/night_shift_dashboard.wasm
BINDGEN_VERSION := 0.2.114
BINDGEN_DIR := $(TARGET_DIR)/wasm-bindgen-$(BINDGEN_VERSION)
BINDGEN := $(BINDGEN_DIR)/bin/wasm-bindgen
PREVIEW_DIR := $(TARGET_DIR)/preview
CACHED_REPORT := $(TARGET_DIR)/report/index.json
REPORT_URL := https://deathlabs.github.io/night-shift/data/index.json
PORT ?= 8000
REPORT ?= $(wildcard $(SITE_DIR)/data/index.json)
export NIGHT_SHIFT_PREVIEW_PORT := $(PORT)
export NIGHT_SHIFT_PREVIEW_REPORT := $(REPORT)

# ---------------------------------------------------------
# Install the WebAssembly binding generator.
# ---------------------------------------------------------

$(BINDGEN):
	cargo install wasm-bindgen-cli --version "$(BINDGEN_VERSION)" --locked --root "$(BINDGEN_DIR)"

# ---------------------------------------------------------
# Download the published report when the cache is empty.
# ---------------------------------------------------------

.SILENT: $(CACHED_REPORT)
$(CACHED_REPORT):
	echo "[*] Downloading the published Night Shift report"
	mkdir -p "$(@D)"
	set -e; \
		download=$$(mktemp "$@.XXXXXX"); \
		trap 'rm -f -- "$$download"' 0; \
		trap 'exit 1' HUP INT TERM; \
		curl --fail --silent --show-error --location --output "$$download" "$(REPORT_URL)"; \
		python3 -m json.tool "$$download" > /dev/null; \
		mv -f -- "$$download" "$@"

# ---------------------------------------------------------
# Build the dashboard and prepare the report data.
# ---------------------------------------------------------

.PHONY: build
.SILENT: build
build: $(if $(REPORT),,$(CACHED_REPORT)) $(BINDGEN)
	echo "[*] Building the dashboard"
	rustup target add "$(WASM_TARGET)"
	cargo build --manifest-path "$(DASHBOARD_DIR)/Cargo.toml" \
		--target "$(WASM_TARGET)" --release --locked --target-dir "$(TARGET_DIR)"
	mkdir -p "$(PREVIEW_DIR)/data"
	"$(BINDGEN)" --target web --no-typescript --out-dir "$(PREVIEW_DIR)/pkg" "$(WASM_FILE)"
	cp "$(SITE_DIR)/index.html" "$(SITE_DIR)/style.css" "$(SITE_DIR)/app.js" "$(PREVIEW_DIR)/"
	cp -- "$${NIGHT_SHIFT_PREVIEW_REPORT:-$(CACHED_REPORT)}" "$(PREVIEW_DIR)/data/index.json"

# ---------------------------------------------------------
# Serve the local dashboard.
# ---------------------------------------------------------

.PHONY: preview
.SILENT: preview
preview: build
	echo "[*] Open http://127.0.0.1:$$NIGHT_SHIFT_PREVIEW_PORT"
	python3 -m http.server "$$NIGHT_SHIFT_PREVIEW_PORT" --bind 127.0.0.1 --directory "$(PREVIEW_DIR)"
