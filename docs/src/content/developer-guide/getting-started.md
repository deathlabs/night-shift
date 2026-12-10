# Getting Started

Install Git, Make, and Python 3.12. Install uv if you plan to build the docs.

## Set Up a Checkout

Clone the repository and enter it.

```bash
git clone https://github.com/deathlabs/night-shift.git
cd night-shift
```

Create and activate a virtual environment. Install Ruff at the version used by the verification job.

```bash
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install 'ruff==0.16.2'
```

## Check and Test the Source

Run the lint and format checks, then run the unit tests.

```bash
make check
make test
```

Run `make format` to apply Ruff formatting. See the [Makefile](https://github.com/deathlabs/night-shift/blob/main/Makefile) for the commands behind these targets.

## Build and Preview the Docs

From the repository root, build the site and start the preview.

```bash
make docs
```

Open [localhost:8001](http://localhost:8001). Press Ctrl+C to stop the preview. To use a different port, run `make docs DEV_ADDR=localhost:8002`.

The build uses the locked Zensical dependencies and writes the static site to `docs/src/public/`. Source pages are in `docs/src/content/`. Update navigation in `docs/src/zensical.toml` when you add, move, or rename a page.

To configure GitHub Actions and validate the first run, see [Deploying Night Shift](deploying-night-shift.md).
