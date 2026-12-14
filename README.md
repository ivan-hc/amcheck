This repo will include Github Actions YAML files.
Used by "AM": The package manager for AppImage packages and other portable apps for GNU/Linux.

### ["AM" Application Manager](https://github.com/ivan-hc/AM)

# Included actions:

 - AMCHECK (`AMCHECK.yml`): scheduled/manual sweep. Checks out the AM install scripts at a pinned commit, tests up to 750 apps per run, records test, size and requirements results in `results/`, and can open a PR with the measured fields and any missing site icons.
 - AMCHECK (manual + upload icons) (`AMCHECK-manual-and-upload-icons.yml`): manual, targeted runs (by app name or count), uploading per-chunk icon artifacts.
 - Publish requirement images (`publish-req-images.yml`): manual only. Builds the four requirement Docker images and pushes them to GHCR tagged `latest` and by commit SHA, so runs pull them instead of rebuilding.
 - AMCHECK core (`_amcheck-core.yml`): the reusable workflow both AMCHECK workflows call. Not run on its own.

The install scripts being tested live in the AM repo, not here. AMCHECK runs start on a schedule (every 6 hours, `AMCHECK.yml` only), by manual dispatch, or via `repository_dispatch` (type `check`), for example from AM:

![trigger](https://github.com/user-attachments/assets/3a66f3be-ce4b-4bce-bb51-78e25c8add80)

