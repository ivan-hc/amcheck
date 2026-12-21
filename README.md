This repo will include Github Actions YAML files.
Used by "AM": The package manager for AppImage packages and other portable apps for GNU/Linux.

### ["AM" Application Manager](https://github.com/ivan-hc/AM)

# Included actions:

 - AMCHECK (`AMCHECK.yml`): scheduled/manual sweep. Checks out the AM install scripts at a pinned commit, tests up to 750 apps per run, records test, size and requirements results in `results/`, and can open a PR with the measured fields and any missing site icons. With the PR flow on it also records a StartupWMClass census for apps whose desktop file does not define it, and syncs it to [StartupWMCrapList](https://github.com/ivan-hc/StartupWMCrapList) as one `app : class` list (a class prefixed `*` is automated, the rest are user-authored).
 - AMCHECK (manual + upload icons) (`AMCHECK-manual-and-upload-icons.yml`): manual, targeted runs (by app name or count), uploading per-chunk icon artifacts.
 - Publish requirement images (`publish-req-images.yml`): manual only. Builds the four requirement Docker images and pushes them to GHCR tagged `latest` and by commit SHA, so runs pull them instead of rebuilding.
 - AMCHECK core (`_amcheck-core.yml`): the reusable workflow both AMCHECK workflows call. Not run on its own.

The install scripts being tested live in the AM repo, not here. AMCHECK runs start on a schedule (every 6 hours, `AMCHECK.yml` only), by manual dispatch, or via `repository_dispatch` (type `check`), for example from AM:

<img width="312" height="256" alt="All workflows" src="https://github.com/user-attachments/assets/5bedbfc8-a63a-4101-9fb7-fc29820b52db" />
<img width="319" height="210" alt="publish-req-images.yml" src="https://github.com/user-attachments/assets/acf6e16c-bd30-4f5b-937a-5c9856c1ff8c" />
<br>
<img width="322" height="744" alt="AMCHECK.yml" src="https://github.com/user-attachments/assets/48729a7c-0af2-4968-9d58-9372a6225f05" />
<img width="321" height="743" alt="AMCHECK-manual-and-upload-icons.yml" src="https://github.com/user-attachments/assets/36513015-8bf2-4c1c-8ba8-49b7af4072e4" />

