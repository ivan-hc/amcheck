# test-apps

Minimal artificial C fixture programs for the build-gate tests in
`.github/scripts/measure/test-*.sh`. They replace the inline heredoc-compiled
fixtures previously rebuilt in every test file, so they are compiled
once, in parallel, and every test reuses the same binaries.

## Why the sampling windows can be 2s

Each app does its `dlopen` / `vkCreateInstance` / init-error work in the first
milliseconds, then sleeps 60s and is killed when sampled. There is no GUI
warmup, unlike real apps which need ~20s to reach a steady state. A 2s window
is therefore enough for the probe/single tests to observe the intended
behaviour. (`exits`, `glerr`, `missing`, `clean`, and `evidence-app` do not
sleep; they are observed by their exit, output, or linkage instead.)

## Apps

| App | Serves |
|-----|--------|
| `gl` | Loads `libGL.so.1` via `dlopen`, then sleeps. Probe/single tests: `opengl=yes`. |
| `vk` | Loads `libvulkan.so.1` and calls `vkCreateInstance`, then sleeps. Probe/single tests: `vulkan=yes`. |
| `none` | Sleeps with no GL/Vulkan use. Probe/single tests: both `no`. |
| `exits` | Exits 3 with no loader or init error. Probe/single tests: both `no`, `launched=no`. |
| `glerr` | Prints a GL init error (`glXCreateContext failed: ...`) and exits 3. Probe/single tests: `opengl=yes`. |
| `missing` | `dlopen("libnosuchthing.so.9")` fails. Probe/single/requires tests: `needs_libraries_from_host`, missing library named. |
| `dlgl` | `dlopen("libGL.so.1")` and returns at once. Requires test: a GL library missing from the image is reported at run time (`GL1`). |
| `clean` | Trivial dynamic program (`return 0`). Requires test: no requirements. Also the `TEST_APPS_BIN` reuse sentinel in `lib.sh`. |
| `clean-static` | `clean.c` built `-static` (no interpreter). Kind tests: `Static Binary`. |
| `linkmain` | Linked against `libfoo.so.3` (`-l:libfoo.so.3`), which tests deliberately do not ship into the fixture tree. Requires tests: reported statically as `foo3`. |
| `libfoo.so.3` | Shared library with soname `libfoo.so.3`, built from `src/stub.c`. Link target for `linkmain`; must not be copied into fixture trees. |
| `libshipped.so` | Shared library with soname `libshipped.so`, built from `src/stub.c`. Link target for `use-shipped*`; tests copy it into `lib/` in the fixture tree. |
| `use-shipped` | `src/use.c` linked `-lshipped` with `-Wl,-rpath,'$ORIGIN/lib'`. Kind tests: `Portable Bundle` (the tree ships its library). |
| `use-shipped-norpath` | Same as `use-shipped` without the rpath. Kind tests: `Binary` (library not shipped in tree). |
| `evidence-app` | Links libz and names `renderer_opengl2.so` / `libGL.so.1` in its strings. Evidence tests: `MAIN`, `NEEDED` (libz), `DLOPEN`, and `BUNDLED` lines. |

`evidence-app` is optional: if the zlib header/library is missing, `build.sh`
warns to stderr and skips just that target; the overall build still succeeds.

## Build, publish and pull

Build everything into a directory with:

```sh
bash test-apps/build.sh <outdir>
```

`build.sh` uses `${CC:-gcc}`, builds `libfoo.so.3`/`libshipped.so` first (from `src/stub.c` with
`-Wl,-soname,...`), then builds the rest in parallel background jobs and `wait`s. It exits
non-zero if any required target fails, and writes `<outdir>/.complete` last: a directory
without that marker is a partial build and is never reused. `required.txt` lists the
fixtures every consumer needs; `evidence-app` is optional locally (it needs the zlib header)
and mandatory in the published image.

The gate does not compile them. `.github/workflows/publish-test-apps.yml` builds them and pushes
`ghcr.io/<owner>/amcheck-test-apps:<hash>` (and `latest`), an image holding only the binaries.
`<hash>` is `bash test-apps/hash.sh`, the content hash of `build.sh`, `required.txt`,
`Dockerfile` and `src/*`. The workflow runs when `test-apps/` changes on main, or by hand,
and skips a hash that is already published. The package must be public.

`bash test-apps/pull.sh <outdir>` pulls the image for the current hash and copies the fixtures
out (it exits 1 when the image or a required fixture is missing). The gate tries it first and,
when there is no image for the hash (a fixture changed and is not published yet), builds locally
and prints a warning.

Tests `. test-apps/lib.sh` and call `ensure_test_apps <fallback-dir>`:

- If `$TEST_APPS_BIN` is set and holds `.complete`, it is reused as-is (`TEST_APPS_SHARED=1`,
  nothing built). This is the gate path: one step pulls (or builds) the fixtures and exports
  `TEST_APPS_BIN`, and the following gate test steps share it.
- Otherwise it builds via `build.sh` into `<fallback-dir>`, sets `TEST_APPS_BIN=<fallback-dir>`
  and `TEST_APPS_SHARED=0`, and exports `TEST_APPS_BIN`. This is the standalone path: a test run
  on its own self-builds into its own temp dir.

Note on `linkmain`: `build.sh` links it with `-L<outdir> -l:libfoo.so.3`, so its soname is
`libfoo.so.3`, but `<outdir>` must not ship the library into fixture trees: tests copy only
the binary, so the link fails at run time exactly like a real missing library. Conversely,
`use-shipped` expects tests to place `libshipped.so` under `lib/` next to the binary so
`$ORIGIN/lib` resolves.
