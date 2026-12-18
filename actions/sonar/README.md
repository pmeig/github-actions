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

Each module job builds, tests, writes its fragment and uploads it as `sonar-part-<name>-<hash>` (kept 90 days);
the `sonar` job downloads the parts and scans. An unchanged module is neither built nor tested: `sonar/restore`
takes the artifact of the same name from the latest successful run of `main`. Nothing is deleted.

```yaml
jobs:
  rust:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      actions: read          # sonar/restore reads the artifacts of other runs
    steps:
      - uses: actions/checkout@v6
      - id: module           # computed once, before the build
        run: echo "hash=${{ hashFiles('windows/**', '!**/target/**', '!**/coverage/**', '!**/node_modules/**') }}" >> "$GITHUB_OUTPUT"
      - id: saved
        uses: pmeig/github-actions/actions/sonar/restore@main
        with:
          name: rust
          hash: ${{ steps.module.outputs.hash }}
      - if: steps.saved.outputs.found != 'true'    # absent or expired: rebuild
        run: bash .github/ci/rust.sh
      - if: steps.saved.outputs.found != 'true'
        uses: pmeig/github-actions/actions/rust/sonar/setup@main
        with:
          workspace: windows
          name: rust
      - uses: actions/upload-artifact@v6    # also when restored: the 90 days start again
        with:
          name: sonar-part-rust-${{ steps.module.outputs.hash }}
          path: sonar-fragments/rust
          if-no-files-found: error
          overwrite: true    # re-run of this job
          retention-days: 90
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

- Put in the hash everything that changes the result of the module (shared code, lockfiles, the workflow).
- Only a successful run of `main` of this repository is trusted: run the pipeline on pushes to `main` too.
- A repository whose artifact retention is shorter than 90 days shortens it.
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
