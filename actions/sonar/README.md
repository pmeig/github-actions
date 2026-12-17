# Sonar: one project, several modules

1. Each module writes its **fragment** after its tests with coverage: `actions/rust/sonar/setup`,
   `actions/gradle/sonar/setup`, or `actions/node/sonar/setup` with `fragment: 'true'`.
   A fragment (`sonar-fragments/<name>/`) holds the module properties, the coverage reports and, for Gradle,
   the compiled classes.
2. **One** step, `actions/sonar/scan`, gathers the fragments, completes the root `sonar-project.properties`
   (lists merged, existing values kept) and runs the single scan. The reports end up as comma lists, paths from
   the root, e.g. `sonar.javascript.lcov.reportPaths=sonar-fragments/pwa/reports/1-lcov.info,sonar-fragments/web/reports/1-lcov.info`
   (also the output `reports`). Without fragment nor coverage input, the existing configuration is scanned as is.

Keep in the root file what belongs to no module (project key, issue exclusions, e2e folders). A module
described by a fragment should not be listed there.

## Pipeline: modules in parallel, then one scan

Each module job builds, tests, writes its fragment and uploads it as `sonar-part-<name>` (kept one day); the
`sonar` job downloads the parts and scans. The last fragment of each module also lives in the GitHub Actions cache:
an unchanged module is neither built nor tested.

```yaml
jobs:
  rust:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      actions: write         # only to delete the previous saved fragment
    steps:
      - uses: actions/checkout@v6
      - id: module           # computed once, before the build
        run: echo "hash=${{ hashFiles('windows/**', '!**/target/**', '!**/coverage/**', '!**/node_modules/**') }}" >> "$GITHUB_OUTPUT"
      - id: saved            # the fragment of this exact state of the module
        uses: actions/cache/restore@v5
        with:
          path: sonar-fragments/rust
          key: sonar-fragment|rust|${{ steps.module.outputs.hash }}
      - if: steps.saved.outputs.cache-hit != 'true'    # absent: rebuild
        run: bash .github/ci/rust.sh
      - if: steps.saved.outputs.cache-hit != 'true'
        uses: pmeig/github-actions/actions/rust/sonar/setup@main
        with:
          workspace: windows
          name: rust
      - if: steps.saved.outputs.cache-hit != 'true'    # the new report replaces the previous one
        uses: pmeig/github-actions/actions/sonar/save@main
        with:
          name: rust
          hash: ${{ steps.module.outputs.hash }}
      - uses: actions/upload-artifact@v6
        with:
          name: sonar-part-rust
          path: sonar-fragments/rust
          if-no-files-found: error
          overwrite: true    # re-run of this job
          retention-days: 1
  # web, android: the same, each with its own name

  sonar:
    needs: [rust, web, android]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
        with:
          fetch-depth: 0
      - uses: pmeig/github-actions/actions/sonar/scan@main
        with:
          artifacts: sonar-part-
          expect: rust,web,android
        env:
          SONAR_TOKEN: ${{ secrets.SONAR_TOKEN }}
```

- The hash is computed once, before the build.
- Put in the hash everything that changes the result of the module (shared code, lockfiles, the workflow).
- No `restore-keys`: it would bring back the fragment of an older state. No entry (module changed, or evicted
  after 7 days unused) means rebuild.
- One saved fragment per module and per ref: a pull request reads the one of its base branch and keeps its own.
  Without `actions: write`, the previous entries stay until evicted (warning, the job does not fail).
- `expect` lists every module, `main` included: a missing part fails the scan.
- The type-aware TypeScript rules need `node_modules` in the `sonar` job.

## Coverage outputs

Every setup (`rust`, `gradle`, `node`, `java`) has an output `coverage`: the report path(s), relative to the
repository root, comma separated. Fragments already carry their reports, so `scan` needs nothing more for them.
For a module without fragment (Maven, or a node module keeping its own properties), pass the output to `scan`;
the report file must be at that path in the sonar job:

```yaml
- uses: pmeig/github-actions/actions/sonar/scan@main
  with:
    jacoco-coverage: ${{ needs.backend.outputs.coverage }}
```

Such a module gets its coverage only: list its sources and tests in the root `sonar-project.properties`.
