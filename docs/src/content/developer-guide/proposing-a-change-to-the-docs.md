# Proposing a Change to the Docs

This guide explains how to propose changes to the Night Shift documentation.
It assumes you have a local copy of the [Night Shift repository](https://github.com/deathlabs/night-shift).

**Step 1.** Install GNU Make, curl, jq, and rsync.

**Step 2.** Install [uv](https://docs.astral.sh/uv/).

**Step 3.** Start the Zensical preview server from the repository root.

```bash
make docs
```

This command runs `make dashboard` to download the public report and generate the pages in `docs/build/`.
Open [Night Shift](http://127.0.0.1:8001/night-shift/) in your browser.

To preview a local report on another port, use this command instead.

```bash
make docs REPORT=/path/to/index.json PORT=8002
```

**Step 4.** Edit the pages under `docs/src/content/`. Update the navigation in `docs/src/zensical.toml` when you add, rename, or reorder a page.
Save your changes to reload the preview automatically.

**Step 5.** Check the pages you changed in your browser. Follow the links and confirm that the navigation opens the correct pages.
Stop the preview with `Ctrl+C`, then run the same strict build check that GitHub Actions uses.

```bash
uvx --from "$(cat docs/requirements.txt)" zensical build --strict \
  --config-file docs/build/zensical.toml
```

**Step 6.** Open a pull request. Describe what changed and how you checked it.
