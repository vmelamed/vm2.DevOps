# Architecture

<!-- TOC tocDepth:2..5 chapterDepth:2..6 -->

- [Architecture](#architecture)
  - [Layers](#layers)
    - [Layer 1: Consumer Workflows](#layer-1-consumer-workflows)
      - [Push De-dupe Logic](#push-de-dupe-logic)
      - [Gathering Inputs](#gathering-inputs)
    - [Layer 2: Reusable Workflows](#layer-2-reusable-workflows)
      - [CI Pipeline (`_ci.yaml`)](#ci-pipeline-_ciyaml)
        - [Build (`_build.yaml`)](#build-_buildyaml)
        - [Test (`_test.yaml`)](#test-_testyaml)
        - [Benchmarks (`_benchmarks.yaml`)](#benchmarks-_benchmarksyaml)
        - [Pack (`_pack.yaml`)](#pack-_packyaml)
        - [Gate Job Pattern (`postrun-ci`)](#gate-job-pattern-postrun-ci)
      - [Prerelease (`_prerelease.yaml`)](#prerelease-_prereleaseyaml)
      - [Release (`_release.yaml`)](#release-_releaseyaml)
        - [Example Walkthrough](#example-walkthrough)
        - [Prerelease Guard](#prerelease-guard)
      - [Clear Cache (`_clear_cache.yaml`)](#clear-cache-_clear_cacheyaml)
    - [Layer 3: Bash Scripts](#layer-3-bash-scripts)
      - [CI Scripts (`/.github/actions/scripts/`)](#ci-scripts-githubactionsscripts)
      - [Composite Action (`action.yaml`)](#composite-action-actionyaml)
      - [Bash Library (`/scripts/bash/lib/`)](#bash-library-scriptsbashlib)
      - [Testing the Bash Library and Scripts](#testing-the-bash-library-and-scripts)
      - [Design of the Library Outputs](#design-of-the-library-outputs)
        - [Logging Functions](#logging-functions)
        - [Free Form Output to the GitHub Step Summary](#free-form-output-to-the-github-step-summary)
        - [Communicating Key-Value Pairs to Downstream Jobs via GitHub Actions Output](#communicating-key-value-pairs-to-downstream-jobs-via-github-actions-output)
      - [Utility Scripts (`/scripts/bash/src/`)](#utility-scripts-scriptsbashsrc)
  - [Caching Strategy](#caching-strategy)
    - [NuGet Package Cache (dual-layer)](#nuget-package-cache-dual-layer)
    - [Build Artifact Handoff (workflow artifacts, not cache)](#build-artifact-handoff-workflow-artifacts-not-cache)
    - [Cache Cleanup](#cache-cleanup)
  - [Benchmark Threshold Management](#benchmark-threshold-management)
    - [Per-run threshold reset (`reset-benchmark-thresholds`)](#per-run-threshold-reset-reset-benchmark-thresholds)
    - [Rebuilding benchmark history](#rebuilding-benchmark-history)
    - [When to use which](#when-to-use-which)
    - [Rebuild Benchmark History — Quick Reference](#rebuild-benchmark-history--quick-reference)
  - [Script Distribution](#script-distribution)
  - [NuGet Authentication](#nuget-authentication)
  - [Actions Secrets](#actions-secrets)
  - [Dependabot Secrets](#dependabot-secrets)
  - [Naming Conventions](#naming-conventions)

<!-- /TOC -->

vm2.DevOps provides CI/CD automation framework for .NET NuGet packages through a four-layer architecture.

## Layers

```text
┌─────────────────────────────────────────────────────────┐
│  Consumer Workflows  (vm2.Templates content)            │
│  CI.yaml · Prerelease.yaml · Release.yaml · …           │
├─────────────────────────────────────────────────────────┤
│  Reusable Workflows  (vm2.DevOps/.github/workflows/)    │
│  _ci · _build · _test · _benchmarks · _pack             │
│  _prerelease · _release · _clear_cache                  │
├─────────────────────────────────────────────────────────┤
│  Bash Scripts  (vm2.DevOps/.github/actions/scripts/)    │
│  build · run-tests · run-benchmarks · pack              │
│  validate-input · changelog-and-tag                     │
│  compute-release-version · download-artifact            │
├─────────────────────────────────────────────────────────┤
│  Bash Library  (vm2.DevOps/scripts/bash/lib/)           │
│  core.sh · gh_core.sh · 22 component modules            │
└─────────────────────────────────────────────────────────┘
```

### Layer 1: Consumer Workflows

The GitHub Actions workflows at this level originate at **`vm2.Templates/templates/AddNewPackage/content/.github/workflows/`** -
the source of truth (*SOT*). They are practically copied to every new vm2 repo's `.github/workflows` when it is created with
`dotnet install new vm2pkg`. These are the thin, per-repo entry points.

Changes in the workflow templates must be kept in sync with the template's original SOT and vice versa (although the SOT is quite
stable these days). This is achieved by executing the standalone script `diff-shared.sh`. The script compares and then copies or
merges the source-of-truth template files into the files with shared content, like the workloads at this level.

Each consumer workflow sets repo-specific parameters (project paths, coverage thresholds, etc.) and delegates to a reusable
workflow via GitHub Actions property `uses: vmelamed/vm2.DevOps/.github/workflows/_*.yaml@main`. For example, `CI.yaml` calls
`_ci.yaml`, `Prerelease.yaml` calls `_prerelease.yaml`, and so on, see the diagram below.

```text
Top-level Workflows      Reusable Workflows                  Bash Scripts                     Bash Library
vm2.*                    vm2.DevOps/.github/workflows        vm2.DevOps/.github/scripts/      vm2.DevOps/scripts/bash/lib/

═══════════════════════► ══════════════════════════════════► ═══════════════════════════════► ════════════════════════════

CI.yaml ───────┬───────► actions/gather-inputs/action.yaml
               └───────► _ci.yaml ─┬───────────────────────► validate-commits.sh ───────────►
                                   ├───────────────────────► validate-inputs.sh ────────────►
                                   ├──► _build.yaml ───────► build.sh ──────────────────────►
                                   ├──► _test.yaml ────────► run-tests.sh ──────────────────►
                                   ├──► _benchmarks.yaml ──► run-benchmarks.sh ─────────────►
                                   └──► _pack.yaml ────────► pack.sh ───────────────────────►

Prerelease.yaml ───────► _prerelease.yaml ───────────────┬─► compute-prerelease-version.sh ─►
                                                         ├─► changelog-and-tag.sh ──────────►
                                                         └─► pack.sh ───────────────────────►

Release.yaml ──────────► _release.yaml ──────────────────┬─► compute-release-version.sh ────►
                                                         ├─► changelog-and-tag.sh ──────────►
                                                         └─► pack.sh ───────────────────────►

```

The actual `dotnet nuget push` is not shown above: it runs back in each *consumer's own* `Prerelease.yaml`/`Release.yaml`
(their own `publish-prerelease`/`publish-release` job), not in a vm2.DevOps script. NuGet.org trusted publishing validates
the OIDC token's `job_workflow_ref` claim against the workflow file requesting it, which for a reusable workflow always
names the reusable workflow itself, never the repository that called it — so a shared `_prerelease.yaml`/`_release.yaml`
can never satisfy a trust policy scoped to a consumer's own repo, and the login (and therefore the push) must happen there
instead. See [NuGet Authentication](#nuget-authentication) below, and `_prerelease.yaml`'s own comments, for the full
reasoning.

#### Push De-dupe Logic

When a branch has an open pull request, both `push` and `pull_request` events fire on every commit. To avoid duplicate CI runs,
each consumer `CI.yaml` includes de-dupe logic in the `prerun-ci` job:

1. For pushes to non-main branches, the workflow queries `gh pr list` for open PRs matching the
   branch.
1. If an open PR exists, the push-triggered run sets `skip-push=true` and the `run-ci` job is
   skipped (the PR-triggered run handles CI).
1. If no open PR exists, the push-triggered run proceeds and adds the `SHORT_RUN` preprocessor
   symbol for faster (albeit less comprehensive) benchmarks.

This ensures each commit runs CI exactly once regardless of event type.

#### Gathering Inputs

The workflows at this level have a number of inputs: GitHub Actions `vars`, `secrets`, and `env`-s, manually triggered actions
bring inputs from the UI, default values, etc. To handle and prioritize the inputs, a composite action `gather-inputs`
(`vm2.DevOps/.github/actions/gather-inputs/action.yaml`) at this level gathers the relevant inputs and exports them as finalized
parameters (`uses: ... with:...`) for the downstream reusable workflows and scripts to consume. The input-gathering action also
performs some normalization and validation of inputs, ensuring consistent formats (e.g., JSON arrays for project paths),
enforcing required parameters, etc.

> [!Note] When extending the composite action, remember that `vars` and `env` are not automatically passed through to reusable
> workflows, so they must be explicitly included in the action's `outputs` and then passed as `with` parameters to the reusable
> workflows. See `gather-inputs/action.yaml` for the full implementation.

### Layer 2: Reusable Workflows

Located in **`vm2.DevOps/.github/workflows/`**. All are `workflow_call` triggered.

#### CI Pipeline (`_ci.yaml`)

Orchestrates the full CI process. Accepts JSON arrays of project paths and fans out via matrix strategy.

```text
_ci.yaml ─┬───────────────────────► validate-commits.sh ──►
          ├───────────────────────► validate-inputs.sh ───►
          ├──► _build.yaml ───────► build.sh ─────────────►
          ├──► _test.yaml ────────► run-tests.sh ─────────►
          ├──► _benchmarks.yaml ──► run-benchmarks.sh ────►
          └──► _pack.yaml ────────► pack.s ───────────────►
```

- **validate-commits** — Validates commit messages against Conventional Commits spec via `validate-commits.sh`. This is a CI
  gate to enforce commit message quality and ensure reliable version calculation from commits
- **validate-input** — Normalizes and validates all inputs through `validate-input.sh`
- **build** — Compiles via `_build.yaml`. Matrices over `runners-os × build-projects`. Skipped when `build-projects` is empty.
- **test** — Runs via `_test.yaml`. Matrices over `runners-os`. Skipped when `test-projects` is empty
- **benchmarks** — Runs via `_benchmarks.yaml`. Matrices over `runners-os × benchmark-projects`. Skipped when `benchmark-projects`
  is empty or the push commits contain `[skip bm]`
- **pack** — Validates NuGet packaging via `_pack.yaml`. Matrices over `runners-os × package-projects`. Skipped when
  `package-projects` is empty.

Concurrency group `ci-${{ github.workflow_ref }}` cancels in-progress runs on new pushes.

##### Build (`_build.yaml`)

1. Checks out repository with full history (`fetch-depth: 0`) for MinVer version calculation.
1. Restores NuGet packages (dual-layer cache — see [Caching Strategy](#caching-strategy)).
1. Calls `build.sh` to compile the project.
1. Uploads the build outputs as a workflow artifact named `built-artifacts-{runner.os}-{run_id}-{job-index}`
   (`retention-days: 1`) for the downstream jobs of the same run.

##### Test (`_test.yaml`)

1. Restores build artifacts from the build cache.
1. Iterates test projects (parsed from the JSON array via `jq`).
1. Calls `run-tests.sh` for each project.
1. Generates coverage reports with ReportGenerator.
1. Uploads coverage to Codecov.
1. Posts a PR comment with test results and coverage details.
1. Publishes GitHub Check annotations via `dorny/test-reporter`.

##### Benchmarks (`_benchmarks.yaml`)

1. Restores build artifacts from the build cache.
1. Caches the Bencher CLI binary.
1. Calls `run-benchmarks.sh` (BenchmarkDotNet).
1. Tracks results via `bencher run` using a percentage threshold test (`max-regression-pct`, default 20%).
1. Posts a PR comment with benchmark results.

##### Pack (`_pack.yaml`)

1. Restores build artifacts from the build cache.
1. Calls `pack.sh` to validate NuGet packaging succeeds.

##### Gate Job Pattern (`postrun-ci`)

With reusable workflows and matrix strategies, GitHub Actions produces check names that include the workflow prefix, matrix
parameters, inner job names, and event suffixes — making them impossible to predict for branch-protection required checks. For
example, a single test matrix job might appear as `Run CI: Build, Test, Benchmark, Pack / Run tests (ubuntu-latest)
(pull_request)`.

To solve this, each consumer `CI.yaml` includes a final lightweight **gate job** that depends on (waits for) all other jobs and
reports a single, stable check name:

```text
prerun-ci ──► run-ci (calls _ci.yaml) ──► postrun-ci
```

```yaml
postrun-ci:
  name: Postrun-CI        # ← this is the only required check in the branch ruleset
  needs: [prerun-ci, run-ci]
  if: always()            # ← must run even if dependencies fail or are cancelled
  runs-on: ubuntu-latest
  steps:
    - name: Evaluate CI result
      run: |
        if [[ "${{ needs.prerun-ci.result }}" == "failure" || ... ]]; then exit 1; fi
        if [[ "${{ needs.run-ci.result }}" == "failure" || ... ]]; then exit 1; fi
        echo "✅ CI completed"
```

**Key design points**:

- `if: always()` is mandatory — without it, if a dependency fails, the gate job is silently skipped and the branch-protection
  check stays in "Waiting" state forever.
- `needs` covers all upstream jobs so any failure is caught
- Branch rulesets match against the bare check-run name (Postrun-CI), not the UI-decorated form
  (CI: Build, Test, Benchmark, Pack / Postrun-CI (pull_request))
- The gate job name is extracted by `setup-repo.sh` → `list_required_checks()` which parses the consumer's CI.yaml for the
  gate job's name: property and registers it in the branch ruleset. A repo with no gate job yet is a silent
  no-op — `required_checks` stays empty rather than reporting an error.
- vm2.DevOps has no .NET projects, so its own `CI.yaml` does not call `_ci.yaml`. The jobs validate the commit messages,
  lint the scripts and the workflows (`lint-vm2.sh`, `actionlint`), and run the Bats suites; the gate job has the same
  name, `Postrun-CI`.

#### Prerelease (`_prerelease.yaml`)

Triggered automatically when CI succeeds after a PR merge to main (a workflow_run on the CI workflow, gated to push events on
main with conclusion == 'success'). Can also be triggered manually via workflow_dispatch. `_prerelease.yaml` owns everything
up to (but not including) the actual NuGet push:

1. **prepare-prerelease** — Calls `compute-prerelease-version.sh` to determine the next prerelease version from conventional
   commits, then `changelog-and-tag.sh` to update `CHANGELOG.md` (via `cliff.prerelease.toml`) and create the prerelease tag.
1. **package-and-publish** — Matrix over `package-projects`. Checks out the prerelease tag, calls `pack.sh --build true` to
   build and pack each project into its own resolved `ArtifactsPath` (never a hardcoded default — see
   [CONVENTIONS.md](../.github/CONVENTIONS.md)), and uploads the `.nupkg`/`.snupkg` as a workflow artifact.
1. **collect-artifacts** — Gathers the uploaded artifacts' IDs via `gh api` and exposes them as this reusable workflow's own
   `artifact-ids` output.

The actual `dotnet nuget push` happens back in the *consumer's own* `Prerelease.yaml` (its `publish-release`-style job):
it downloads the artifacts by ID, authenticates with NuGet.org trusted publishing (or uses `NUGET_API_KEY` for GitHub
Packages/a custom server), and pushes. See [NuGet Authentication](#nuget-authentication) for why the login can't happen
inside `_prerelease.yaml` itself.

#### Release (`_release.yaml`)

> [!IMPORTANT] Manual dispatch.

Same shape as `_prerelease.yaml`, for a stable release:

1. **compute-version** — Calls `compute-release-version.sh` to determine the stable version from conventional commits.
1. **changelog-and-tag** — Calls `changelog-and-tag.sh` to update the changelog using `cliff.release-header.toml` and create the
   release Git tag.
1. **package-and-publish** — Matrix over `package-projects`. Checks out the release tag, calls `pack.sh --build true` to
   build and pack each project, and uploads the `.nupkg`/`.snupkg` as a workflow artifact.
1. **collect-artifacts** — Gathers the uploaded artifacts' IDs and exposes them as this workflow's `artifact-ids` output.

As with Prerelease, the actual push happens in the consumer's own `Release.yaml`.

##### Example Walkthrough

Given latest stable tag `v1.2.3` and these commits since then:

  > - fix: correct boundary check
  > - feat(parser): add alternation support
  > - docs: update README

- No `!:` → not major
- `feat(parser):` matches → **minor bump**
- Result: `v1.3.0`

If there were also a `refactor(core)!: rewrite engine`:

- `!:` detected → **major bump**
- Result: `v2.0.0`

##### Prerelease Guard

If the latest prerelease tag is `v1.5.0-preview.3` but the commit-based calculation yields `v1.3.0`, the script adopts `1.5.0`
from the prerelease instead. This prevents publishing a stable version with a lower number than an already-published prerelease.

#### Clear Cache (`_clear_cache.yaml`)

Emergency cleanup. Deletes caches matching an allowlisted prefix (`nuget-`, `built-artifacts-`, or `bencher-cli-`).

### Layer 3: Bash Scripts

#### CI Scripts (`/.github/actions/scripts/`)

Each CI script follows a **three-file pattern** for consistency and separation of concerns the files may be even more
than three if the script has more complex logical separation needs:

| File              | Purpose                         |
| :---------------- | :------------------------------ |
| `script.sh`       | Entry point — sources lib, runs |
| `script.usage.sh` | `--help` text                   |
| `script.args.sh`  | Argument parsing and validation |

The CI scripts:

| Script                          | Called by                          | Purpose                                                          |
| :------------------------------ | :--------------------------------- | :--------------------------------------------------------------- |
| `validate-commits.sh`           | `_ci`                              | Validate commit messages Conventional Commits                    |
| `validate-input.sh`             | `_ci`                              | Validate and normalize workflow inputs                           |
| `build.sh`                      | `_build`                           | Compile .NET projects                                            |
| `run-tests.sh`                  | `_test`                            | Run tests and collect coverage                                   |
| `run-benchmarks.sh`             | `_benchmarks`                      | Run BenchmarkDotNet benchmarks                                   |
| `pack.sh`                       | `_pack`, `_prerelease`, `_release` | Validate packaging (`_pack`); build+pack for publishing (others) |
| `compute-prerelease-version.sh` | `_prerelease`                      | Determine prerelease version from commits                        |
| `compute-release-version.sh`    | `_release`                         | Determine stable release version from commits                    |
| `changelog-and-tag.sh`          | `_prerelease`, `_release`          | Update changelog and create Git tag                              |
| `download-artifact.sh`          | (not used in CI)                   | Download and extract remote artifacts                            |

#### Composite Action (`action.yaml`)

The file `.github/actions/scripts/action.yaml` is a composite action that adds both the scripts directory and the bash library
directory to `$PATH`, and exports `$DEVOPS_SCRIPTS_DIR` and `$DEVOPS_LIB_DIR` for reference.

Every workflow checks out the vm2.DevOps repo (sparse-checkout of `scripts/bash/lib` and `.github/actions/scripts`) and then
invokes this action, making all scripts and library functions available for the rest of the job.

#### Bash Library (`/scripts/bash/lib/`)

A shared function library sourced by scripts at startup.

| Module                     | Role                                                                                                                                  |
|:---------------------------|:--------------------------------------------------------------------------------------------------------------------------------------|
| `core.sh`                  | General-purpose functions (logging, paths, variables) — sources every `_*.sh` module below directly                                   |
| `gh_core.sh`               | GitHub Actions helpers — sources only `core.sh`; overrides `tee_*` to write to the GitHub files; `gh_escape`, `args_to_github_output` |
| `core.args.sh`             | Argument parsing utilities                                                                                                            |
| `_constants.sh`            | Shared constants                                                                                                                      |
| `core.state.sh`            | Common state variables (quiet, verbose, dry-run, trace modes)                                                                         |
| `_diagnostics.sh`          | Output streams (`tee_*`, `to_summary`), the error/bug counters, and the `exit_if_has_*` gates                                         |
| `_diagnostics.messages.sh` | Logging: `error`, `with_error`, `bug`, `warning`, `info`, `trace`, and their `exit_*` forms                                           |
| `_dotnet.sh`               | .NET SDK helpers: clean, restore, build, pack, solution projects                                                                      |
| `_dotnet.constants.sh`     | `dotnet` exit codes, build-information keys, the configurations/TFMs/RIDs in use                                                      |
| `_dotnet.predicates.sh`    | Validation of the build configuration, TFM, RID, preprocessor symbols, percentages, MinVer prefix/prerelease identifier, NuGet server |
| `_dotnet.msbuild.sh`       | MSBuild properties, `dotnet` to `dotnet msbuild` argument conversion, build information                                               |
| `_dotnet.args.sh`          | Shared dotnet CLI argument parsing/defaults                                                                                           |
| `_dotnet.ver.sh`           | .NET SDK versions and channels: of a repo and the SoT, the active channels in the release index, the SDKs/runtimes installed locally  |
| `_dump_vars.sh`            | Variable dump for debugging                                                                                                           |
| `_error_codes.sh`          | Standardized error codes for CI scripts                                                                                               |
| `_git.vm2.sh`              | Git repository helpers specific to vm2 repos                                                                                          |
| `_git.sh`                  | Git repository helpers (plain git, no hosting service)                                                                                |
| `_git.gh.sh`               | GitHub helpers: naming rules, the repo state (`get_repo_state`), the `gh` transient-failure predicate                                 |
| `_predicates.sh`           | Boolean test functions                                                                                                                |
| `_predicates.tools.sh`     | Tool presence and version checks (`is_tool_present`, `verify_git`, `verify_gh`, ...)                                                  |
| `_predicates.json.sh`      | JSON checks via `jq` and `check-jsonschema`                                                                                           |
| `_sanitize.sh`             | Input sanitization                                                                                                                    |
| `_semver.sh`               | Semantic versioning utilities                                                                                                         |
| `_user.sh`                 | User/identity helpers                                                                                                                 |
| `_xml.sh`                  | Generic XML value reading via `yq` (knows nothing about dotnet/MSBuild)                                                               |

Scripts source `gh_core.sh` for the GitHub Actions environment, or `core.sh` directly for standalone scripts; either
one pulls in every `_*.sh` module, so there is no need to source additional modules individually.

#### Testing the Bash Library and Scripts

Tests live in `scripts/bash/tests/` (`lib/` for the library, `src/` for dev utilities, `github-scripts/` for the
`.github/scripts/` action scripts), run with [Bats-core](https://github.com/bats-core/bats-core). `bats-support`,
`bats-assert`, and `bats-file` are Git submodules under `scripts/bash/tests/libs/` — a plain clone leaves them empty;
`setup-repo.sh` runs `git submodule update --init --recursive` to populate them (in CI, the
`test` job of vm2.DevOps's own `CI.yaml` sets `submodules: true` on its `actions/checkout` step).

Two conventions worth calling out, both learned from real, previously-passing-for-the-wrong-reason tests:

- **A test double must replicate the real script's actual default-resolution behavior, not a simplified contract it
  never implements.** `test_rebuild_bench_history_run.bats`'s fake `run-benchmarks.sh` waited for an `--artifacts`
  flag to know where to write its fake results — but the real `rebuild-bench-history-run.sh` never passes that flag;
  both scripts independently resolve the same `artifacts` default via `get_artifacts_path`, relying on sharing a CWD
  rather than an explicit hand-off. The fake had no access to that shared resolution, so the flag it waited for never
  arrived, and it silently never wrote a result — hidden until the underlying resolution logic changed for an
  unrelated reason and the failure finally surfaced. Fix the fake to reproduce the same default, not to invent an
  easier contract.
- **Any sandbox exercising `get_artifacts_path` (directly, or transitively via `sanitize_common_dotnet_args`, which
  every script using the common dotnet arguments calls) must be a real Git working tree.** A bats scratch directory
  is not one by default; `git init -q` it first. See the doc comment on `get_artifacts_path` in `_git.vm2.sh` for the
  exact failure this produces otherwise.

This connects to the `ArtifactsPath`/`TargetFramework`/RID governance rule in
[CONVENTIONS.md](../.github/CONVENTIONS.md#build-configuration-tfms-rids-and-preprocessor-symbols): the common
dotnet-argument surface (`--configuration`, `--framework`, `--runtime`, `--artifacts-path` and their env-var
counterparts) exists as a deliberate, narrow escape valve, not a general override mechanism. Two concrete violations
of that rule were found and fixed in the same pass that produced the testing lessons above: `_rebuild_bench_history.yaml`
was still passing a `--artifacts` flag the parser no longer accepted, and `_pack.yaml`/`_refresh_lockfiles.yaml`/`_test.yaml`
each carried a `target-framework` input that no step ever consumed. Both had silently drifted from what the workflow
actually did; both are the shape of thing the CONVENTIONS.md rule exists to catch before it ships.

#### Design of the Library Outputs

The diagnostic outputs are designed to be human-readable in the logs, but also machine-readable for automated testing. The
library provides functions to dump variables, print stack traces, and log messages with different severity levels (`trace`,
`info`, `warning`, `error`).

##### Logging Functions

The four logging functions (`trace`, `info`, `warning`, `error`) are designed to be used in scripts to log messages with
different severity levels. Each function takes its message from its arguments (never from `stdin`) and writes to the
appropriate output stream (`stdout` or `stderr`). For better comprehension and maintainability, they add log level visual
emojis, dump of the call stack, etc.

```text
❌  ERROR: /home/valo/repos/vm2/vm2.DevOps/scripts/bash/lib/_predicates.sh (104): 5: An argument has an invalid nameref (e.g., expected a valid variable name reference but got an invalid one).
           is_defined_array() requires argument 1 to be a valid indexed-array variable name (provided 'tests/Ulid/Ulid.Tests.csproj').
    - get_target_path      (/home/valo/repos/vm2/vm2.DevOps/scripts/bash/lib/_dotnet.sh: 799)
    - main                 (/home/valo/repos/vm2/vm2.DevOps/.github/scripts/run-tests.sh: 169)
```

Three of the four central logging functions (`info`, `warning`, `error`) write to `stdout`/`stderr`, and -- in GitHub
Actions -- also to the step summary file, implementing a `tee`-like behavior. `trace` is the deliberate exception: it
always writes straight to `stderr` only, in both contexts, and never to the step summary (see below for why). The goal of the
three tee-ing functions is to abstract the logging mechanism so that scripts can log messages without worrying about the
underlying output streams and at the same time satisfy the logging requirements.

When the scripts are executing locally, the requirements are standard: log to the familiar `stdout` and `stderr` streams. But
when the scripts are executing in GitHub Actions, the requirements are different: log to the GitHub Actions step summary file
and to the actions logs. Yes, the logs are interleaved with GH step summary outputs, which improves the maintainability. The
library logging functions handle this automatically, so that scripts can log messages without worrying about the underlying
output streams. To achieve this goal, the library uses streaming helper functions, `tee_stdout` and `tee_stderr`, that implement
their interface contracts differently depending on the execution context (local vs GitHub Actions).

On the local machine, the consuming script simply sources the core `source "lib/core.sh"` and the logging functions are
implemented in `_diagnostics.sh` rather trivially:

```bash
function tee_stdout() {
    local _line
    while IFS= read -r _line; do echo "$_line"; done
}
```

`info`/`warning`/`error` write to the appropriate helper and in turn to the appropriate output stream; `trace` writes directly
to `stderr`, bypassing the helpers entirely:

```text
info()    ─────► tee_stdout()  ─────► stdout
warning() ─────► tee_stderr()  ─────► stderr
error()   ─────► tee_stderr()  ─────► stderr
trace()   ─────────────────────────► stderr   (always direct -- see below)
```

A script that runs both locally and in GitHub Actions sources a different core file: `gh_core.sh`, which in turn sources
`core.sh` and `_diagnostics.sh`. It keeps the same interface contract but overrides the `tee_*` functions: when `$ci_system` is
`github`, they write each line to the GitHub step summary AND to the standard streams (which GitHub maps to the step's log),
like `tee`. In GitHub Actions the mapping of the logging functions is:

```text
info()    ─────► tee_stdout()  ──┬──► stdout (log)
                                 └──► GITHUB_STEP_SUMMARY

warning() ─────► tee_stderr()  ──┬──► stderr (log)
                                 └──► GITHUB_STEP_SUMMARY

error()   ─────► tee_stderr()  ──┬──► stderr (log)
                                 └──► GITHUB_STEP_SUMMARY

trace()   ─────────────────────────► stderr (log only -- never GITHUB_STEP_SUMMARY)
```

The overriding code is:

```bash
function tee_stdout() {
    local _line
    while IFS= read -r _line; do
        echo "$_line"
        if [[ $ci_system == "github" ]]; then
            echo "$_line" >> "$GITHUB_STEP_SUMMARY"
        fi
    done
}
```

It turned out that having traces in the summary was not that helpful in the long run -- too much noise for a document meant to
be read quickly. Earlier revisions of this library had a `to_traceout()` helper with a `$trace_to_summary` toggle to make this
optional; that was eventually simplified to the current, simpler rule instead: `trace()` always writes a plain `>&2` and never
touches the step summary at all, in either context, with no toggle to configure. If you need a trace line to also show up in
the summary, use `info`/`warning` instead, or `to_summary` directly (see below).

The library never sets or defaults the `GITHUB_*` variables: GitHub Actions exports `$GITHUB_STEP_SUMMARY` and
`$GITHUB_OUTPUT` for every step, and the `tee_*` functions read them only when `$ci_system` is `github`. `$ci_system` and `$ci`
are computed once, in `core.state.sh`, from the variables the CI system defines (`GITHUB_ACTIONS`, `TF_BUILD`, `CI`). This way
the logging functions can be used in both contexts without any changes, and no made-up `GITHUB_*` value leaks into the child
processes of a local run.

##### Free Form Output to the GitHub Step Summary

In the same spirit the library provides a function `to_summary` that writes free-form Markdown text (e.g. tables) under a
`## Summary` heading. In a local run with `glow` installed, it renders the Markdown to the console with `glow`; otherwise it
writes through `tee_stdout`, so in GitHub Actions the text also lands in the step summary.

##### Communicating Key-Value Pairs to Downstream Jobs via GitHub Actions Output

The requirements are:

1. In the GitHub Actions environment the jobs MUST be able to send key-value pairs to the downstream jobs via the GitHub Actions
   output stream `$GITHUB_OUTPUT`.
1. The key-value pairs need to be logged also in the action's logs or to `stdout` in the standalone case for better maintainability.
1. If the values are stored in bash variables, the names of the variables and the keys of the corresponding key-value pairs can
   be different only by naming conventions: the bash variables MUST be in `snake_case`; and the keys - in `kebab-case` (see
   [Naming Conventions](#naming-conventions)). E.g. the var `build_projects` should be written as `build-projects` key. The
   mechanism MUST be able to take a list of variable names (namerefs) and write them as `<key>=<value>` to `$GITHUB_OUTPUT`.

These requirements are implemented in the function `args_to_github_output` which takes a list of variable names, transforms the
names to keys, and writes the &lt;key&gt;=&lt;variable value&gt; strings to `$GITHUB_OUTPUT`. The function also logs the
key-value pairs to `stdout` for better maintainability. Both of these outputs are done via the function `tee_output`, which is
similar to the logging `tee_*` functions: it writes to `stdout`, and in GitHub Actions also to `$GITHUB_OUTPUT`.

```bash
source $DEVOPS_LIB_DIR/gh_core.sh

build_projects='["vm2.Ulid.slnx"]'
test_projects='["tests/Ulid/Ulid.Tests.csproj", "tests/UlidTool/UlidTool.Tests.csproj"]'
runners_os='["ubuntu-latest"]'

args_to_github_output build_projects test_projects runners_os
```

Outputs:

```text
build-projects=["vm2.Ulid.slnx"]
test-projects=["tests/Ulid/Ulid.Tests.csproj", "tests/UlidTool/UlidTool.Tests.csproj"]
runners-os=["ubuntu-latest"]
```

These kebab-case keys are then referenced in the workflow's `outputs:` map and passed to reusable workflows as `with: inputs`.

#### Utility Scripts (`/scripts/bash/src/`)

Development-time scripts not used in CI:

| Script                      | Purpose                                                                             |
| :-------------------------- | :---------------------------------------------------------------------------------- |
| `diff-shared.sh`            | Diff common files across vm2 repos                                                  |
| `move-commits-to-branch.sh` | Move commits from one branch to another                                             |
| `rename-branch.sh`          | Rename a branch locally and in the remote origin                                    |
| `setup-repo.sh`             | Bootstrap and configure a new GitHub repo                                           |
| `add-spdx.sh`               | Add SPDX license headers to source files                                            |
| `re-tag.sh`                 | Recreate a Git tag at a different commit                                            |
| `update-packages.sh`        | Upgrade NuGet package versions in `Directory.Packages.props` across vm2 repos       |
| `create-pr.sh`              | `gh` alias (`gh create-pr`) — PR with commits auto-populated                        |
| `show-pr-comments.sh`       | Print a PR's reviews and inline comments (e.g. Copilot's); `--watch` waits for them |

These also follow the three-file pattern where applicable.

## Caching Strategy

The build pipeline uses a dual-layer NuGet cache and a build artifact cache.

### NuGet Package Cache (dual-layer)

1. **`setup-dotnet` built-in cache** — Keyed on `packages.lock.json` and `*.csproj` hashes.
1. **Explicit `actions/cache`** — Weekly rotation via a `YYYY-WVV` calendar-week key, with
   progressive fallback:

    ```text
    nuget-{os}-{week}-{lockfile-hash}    (exact)
    nuget-{os}-{week}-                   (same week, different deps)
    nuget-{os}-                          (any week)
    ```

### Build Artifact Handoff (workflow artifacts, not cache)

The build job archives the compiled outputs (`bin/` and `obj/` under the resolved `ArtifactsPath`) into a single
`built-artifacts.tar.gz` and uploads it as a **workflow artifact** named
`built-artifacts-{runner.os}-{run_id}-{job-index}` with `retention-days: 1`. Downstream jobs (test, benchmarks, pack)
download all matching artifacts by pattern (`built-artifacts-{runner.os}-{run_id}-*`) and extract each tar archive to
avoid rebuilding.

This intra-run handoff deliberately does **not** use the Actions cache: the cache service is designed for cross-run reuse and
gives no read-after-write guarantee — a freshly saved entry may not be visible to a lookup seconds later (observed   2026-06-11:
4/4 deterministic restore misses ~25s after a verified save, while the same key restored fine hours later). Workflow artifacts
are synchronous and scoped to the run.

### Cache Cleanup

The `_clear_cache.yaml` workflow provides emergency cleanup. It restricts deletions to three allowlisted prefixes: `nuget-`,
`built-artifacts-`, and `bencher-cli-`. (The `built-artifacts-` *cache* prefix is legacy — these caches are no longer created;
the prefix remains allowlisted only to purge leftover entries until they age out. The current build-handoff mechanism uses this
same string as a workflow *artifact* name, not a cache entry — see [Build Artifact Handoff](#build-artifact-handoff-workflow-artifacts-not-cache)
above — so the two are unrelated despite sharing a prefix.)

## Benchmark Threshold Management

Bencher.dev tracks benchmark results over time and alerts on regressions by comparing a run's numbers against
**thresholds it computes from previously recorded history** (percentage thresholds from the recorded variance;
static thresholds, like GC-collection caps, from a fixed number). Two independent mechanisms exist for managing
those thresholds, at very different scales — a lightweight per-run escape valve, and a heavier deliberate rebuild.

### Per-run threshold reset (`reset-benchmark-thresholds`)

A boolean that threads through the whole CI call chain for a single dispatch:

```text
CI.yaml (workflow_dispatch input)
  → _ci.yaml (workflow_call input, sanitized by validate-input.sh)
    → _benchmarks.yaml (workflow_call input, per benchmark-project × runner-os matrix leg)
      → upload-bencher-results.sh --reset-thresholds true|false
        → adds --thresholds-reset to the `bencher run` invocation
```

Normal CI runs test the new benchmark numbers *against* Bencher's already-stored thresholds and fail/alert on
regression. When a change legitimately shifts performance (a new safety check, a different allocation pattern) and
that one run should not alert, flip this to `true` for that dispatch. Bencher then takes this run's own numbers as
the new baseline going forward, instead of comparing against the old one. It is a single data point, immediate,
opt-in, and scoped only to the run it is set on — routine housekeeping, not a structural operation.

### Rebuilding benchmark history

Bencher's percentage/static thresholds need **recorded variance across multiple runs** to mean anything — a single
`--thresholds-reset` point gives it no spread to learn "normal" from. A full history rebuild is needed whenever the
entire baseline goes stale: a runner-image upgrade, new hardware, or a benchmark restructure. The chain, bottom-up:

- **`rebuild-bench-history-run.sh`** (the actual work) — discovers every `*.csproj` under `benchmarks/` (or takes
  one explicitly via `--benchmark-project`), and for each, loops `--repeat` times (default 10). Each iteration is
  an independent process run of `run-benchmarks.sh` (a fresh build the first time, since this workflow restores no
  build-artifact cache), then uploads the JSON result via a **bare** `bencher run` — deliberately no
  `--threshold-*`, no `--err`, so one noisy iteration never aborts the loop. Record-only.
- **`_rebuild_bench_history.yaml`** (reusable workflow, lives in vm2.DevOps) — installs the Bencher CLI, checks
  out, sets up .NET, then calls the script above with the right `--bencher-project`/`--bencher-testbed`/
  `--bencher-branch`.
- **`RebuildBenchHistory.yaml`** (per-repo entry point, e.g. in vm2.Ulid) — the actual `workflow_dispatch` trigger
  a human clicks (UI or phone), with a `repeat` input. Identical copy in every package repo; a repo with no
  `benchmarks/` simply has nothing to do.
- **`rebuild-bench-history.sh`** (fan-out convenience, vm2.DevOps-only, invoked by
  `RebuildBenchHistory-AllRepos.yaml`) — loops the hardcoded `vm2_repositories` list (`_constants.sh`), probes each
  repo's GitHub API for a `benchmarks/` directory, and for each hit, dispatches *that* repo's own
  `RebuildBenchHistory.yaml` via `gh workflow run ... -f repeat=N`. Fire-and-forget: it does not wait, and every
  repo's rebuild proceeds independently in its own Actions.

### When to use which

| Situation                                                                    | Mechanism                    |
| :--------------------------------------------------------------------------- | :--------------------------- |
| One PR/run has an expected, understood regression                            | `reset-benchmark-thresholds` |
| The whole baseline is stale (runner change, new hardware, benchmark rewrite) | Rebuild benchmark history    |

### Rebuild Benchmark History — Quick Reference

The scope of "Rebuild benchmark history" depends entirely on **which repo you dispatch it from** -- the two
workflows look similar (same display name family) but do very different things, and must never be confused:

| Action                             | Where                                                                                   | Scope                                                                                 |
| :--------------------------------- | :-------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------ |
| Rebuild **one repo's own** history | That repo -> Actions -> "Rebuild Benchmark History" -> Run workflow                     | Only that repo.                                                                       |
| Rebuild **every** repo's history   | **vm2.DevOps only** -> Actions -> "Rebuild Benchmark History (fan-out)" -> Run workflow | Every repo in `vm2_repositories` with a top-level `benchmarks/` dir. Fire-and-forget. |

Both take the same single input, `repeat` (default `10`): how many independent runs to record per benchmark.

**This distinction is load-bearing, not cosmetic**: the per-repo workflow (`RebuildBenchHistory.yaml` in every
package repo, scaffolded from `vm2.Templates`) MUST stay a thin dispatcher that calls `_rebuild_bench_history.yaml`
directly for that repo alone. The fan-out coordinator (`RebuildBenchHistory-AllRepos.yaml`, a different, larger
workflow that loops every repo and dispatches each one's own copy of the per-repo file) exists **only** in
vm2.DevOps's own `.github/workflows/` — and is deliberately named differently from the per-repo file precisely so
`diff-shared.sh`'s exact-basename matching can never confuse or overwrite one with the other (a real incident:
`RebuildBenchHistory.yaml` used to be vm2.DevOps's own fan-out coordinator under the *same* name as the per-repo
file, and a `diff-shared.sh` run once silently clobbered it with the generic per-repo content). If you're ever
unsure which shape a given repo's file has, check for `uses:
vmelamed/vm2.DevOps/.github/workflows/_rebuild_bench_history.yaml@main` in its `jobs:` block -- that line is only
ever present in the correct, thin per-repo version.

## Script Distribution

When a consumer repo (e.g., vm2.Glob) runs a workflow:

1. The workflow checks out the consumer repo.
1. A second checkout sparse-clones `vm2.DevOps` — fetching only `scripts/bash/lib/` and `.github/actions/scripts/`.
1. The composite `action.yaml` adds these directories to `$PATH` and sets `$DEVOPS_LIB_DIR`.
1. For workflows running inside vm2.DevOps itself, the local checkout is used instead
   (`if: github.repository == 'vmelamed/vm2.DevOps'`).

## NuGet Authentication

> [!IMPORTANT]
> As of vm2.DevOps version 5.0.0 pushing packages to nuget.org requires Trusted Publishing, while other repositories (e.g., GitHub
> Packages) use standard authentication via `NUGET_API_KEY`.

All workflows that restore NuGet packages authenticate with GitHub Packages:

```bash
dotnet nuget update source github.vm2 \
    --username ${{ github.actor }} \
    --password ${{ github.token }} \
    --store-password-in-clear-text
```

The `github.vm2` source is configured in each repo's `NuGet.config`.

## Actions Secrets

| Secret                    | Used by                    | Purpose                                                                           |
| :------------------------ | :------------------------- | :-------------------------------------------------------------------------------- |
| `REPORTGENERATOR_LICENSE` | `_ci` → `_test`            | ReportGenerator license key                                                       |
| `CODECOV_TOKEN`           | `_ci` → `_test`            | Codecov upload token                                                              |
| `BENCHER_API_TOKEN`       | `_ci` → `_benchmarks`      | Bencher.dev tracking token                                                        |
| `BENCH_DISPATCH_PAT`      | `rebuild_bench_history.sh` | PAT for dispatching benchmark history rebuilds (`repo` scope)                     |
| `NUGET_API_KEY`           | `_prerelease`, `_release`  | NuGet API key for the selected NuGet server (except nuget.org)                    |
| `GH_PACKAGES_TOKEN`       | `_refresh_lockfiles.sh`    | The GitHub Packages token used to update GitHub Packages                          |
| `RELEASE_PAT`             | `_prerelease`, `_release`  | Fine-grained PAT (`contents: write`) for pushing to `main` past branch protection |

## Dependabot Secrets

| Secret | Used by | Purpose |
| :----- | :------ | :------ |

## Naming Conventions

Consistent naming transforms flow across the layers:

| Layer             | Convention           | Example                |
| :---------------- | :------------------- | :--------------------- |
| GitHub repo vars  | `UPPER_SNAKE_CASE`   | `MAX_REGRESSION_PCT`   |
| Workflow inputs   | `lower-kebab-case`   | `max-regression-pct`   |
| Script parameters | `--lower-kebab-case` | `--max-regression-pct` |
| Script variables  | `lower_snake_case`   | `max_regression_pct`   |

---
