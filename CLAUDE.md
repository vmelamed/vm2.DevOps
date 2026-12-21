# CLAUDE.md

@~/.claude/CLAUDE.md
@~/repos/vm2/CLAUDE.md
@.github/CONVENTIONS.md

Additional references:

@docs/ARCHITECTURE.md
@docs/WORKFLOWS_REFERENCE.md
@docs/RELEASE_PROCESS.md
@docs/GIT_PLAYBOOK.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

<!-- TOC tocDepth:2..6 chapterDepth:2..6 -->

- [CLAUDE.md](#claudemd)
  - [Project Context](#project-context)
  - [What This Repository Is](#what-this-repository-is)
  - [Architecture](#architecture)
  - [Key Directories](#key-directories)
  - [Common Local Commands](#common-local-commands)
  - [Script Base Filenames Convention: `<action>-<target>`](#script-base-filenames-convention-action-target)
  - [Three-File Script Convention](#three-file-script-convention)
    - [The `get_arguments` Pipeline](#the-get_arguments-pipeline)
  - [Bash Library](#bash-library)
    - [Input parameters](#input-parameters)
    - [Parameter Conventions](#parameter-conventions)
    - [Parameter and Precondition Validation Patterns](#parameter-and-precondition-validation-patterns)
      - [Start Every Function with a **Formal** Parameter Validation Checks](#start-every-function-with-a-formal-parameter-validation-checks)
      - [Follow the Formal Checks with **Runtime** Checks](#follow-the-formal-checks-with-runtime-checks)
        - [Chaining Fallible Steps with `with_error`](#chaining-fallible-steps-with-with_error)
    - [Returning Values from Functions](#returning-values-from-functions)
    - [Function Types](#function-types)
      - [Predicates](#predicates)
      - [Validation Functions](#validation-functions)
      - [Functions Forwarding `stdin`](#functions-forwarding-stdin)
      - [Functions Returning Values in `stdout`](#functions-returning-values-in-stdout)
      - [Functions Modifying Variables](#functions-modifying-variables)
  - [Shared File Sync](#shared-file-sync)
  - [Documentation Reference](#documentation-reference)
  - [Bash Conventions](#bash-conventions)
    - [Variables and Dynamic Scope](#variables-and-dynamic-scope)
    - [Function Parameter Validation](#function-parameter-validation)
    - [Argument-Dispatcher Precondition Ordering](#argument-dispatcher-precondition-ordering)
    - [Long-Form Options in Script Bodies](#long-form-options-in-script-bodies)
    - [End of Options: `--` Before Variable Operands](#end-of-options----before-variable-operands)
    - [Message Templates](#message-templates)
    - [Side Effects and Dry-Run](#side-effects-and-dry-run)

<!-- /TOC -->

## Project Context

Val is currently the only developer on this project. There is no team. This affects prioritization (correctness still matters;
urgency and process overhead do not).

## What This Repository Is

vm2.DevOps is the shared CI/CD automation framework for all vm2 .NET packages. It provides:

- **Reusable GitHub Actions workflows** — consumed by every vm2 package repo
- **Bash script library** — shared functions in `scripts/bash/lib/` (see `scripts/bash/lib/FUNCTIONS_REFERENCE.md`),
  sourced by CI scripts and local utilities
- **CI/CD action scripts** — in `.github/scripts/`, each following the three-file convention

Consumer repos use workflow templates from `vm2.Templates`. The reusable workflows and the scripts they call live here.

## Architecture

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

See `docs/ARCHITECTURE.md` for the full design and `docs/WORKFLOWS_REFERENCE.md` for workflow inputs/outputs.

## Key Directories

| Path                   | Contents                                                                  |
|------------------------|---------------------------------------------------------------------------|
| `.github/workflows/`   | Reusable workflows (`_ci.yaml`, `_build.yaml`, `_test.yaml`, etc.)        |
| `.github/scripts/`     | CI/CD action scripts (three-file convention — see below)                  |
| `.github/actions/`     | Custom composite actions (`setup-env`, `cache-dependencies`, etc.)        |
| `scripts/bash/lib/`    | Shared bash library (`_diagnostics.sh`, `_git.sh`, `core.args.sh`, etc.)  |
| `scripts/bash/src/`    | Local dev utility scripts (`diff-shared.sh`, `setup-repo.sh`, etc.)       |
| `docs/`                | Reference documentation (15 `.md` files)                                  |

## Common Local Commands

```bash
# Sync shared files from vm2.Templates canonical source
./scripts/bash/src/diff-shared.sh

# Audit and initialize repository configuration
./scripts/bash/src/setup-repo.sh

# Create a PR with vm2 conventions
./scripts/bash/src/create-pr.sh

# Show a PR's reviews and inline comments (e.g. Copilot's), waiting for the review of the latest push
./scripts/bash/src/show-pr-comments.sh --watch
```

ShellCheck runs live in VSCode via the ShellCheck extension — do not run it from the CLI.

## Script Base Filenames Convention: `<action>-<target>`

The first part of the script (`script`) should follow the convention &lt;action&gt;-&lt;target&gt; (or &lt;verb&gt;-&lt;noun&gt;),
where `<action>` is the main action the script performs and `<target>` describes the subject or context of the action. For example,
`setup-repo*.sh` for a script that sets up the repository; or `diff-shared*.sh` for the script that compares files with shared
content between the canonical source and the local repository.

## Three-File Script Convention

For minimizing the visual clutter and improve maintainability, the top-level, executable scripts SHOULD consist of at least three
files:

- `action-target.args.sh`: argument parser — defines the script's calling syntax and turns the command line into final,
  frozen script variables, through the [`get_arguments` pipeline](#the-get_arguments-pipeline) below:
  - parse the script specific command-line options and arguments
  - parse common CLI options like `--verbose` and `--quiet`
  - parse common CI arguments like `--configuration` and `--artifacts-path`
  - implement `--help` functionality
  - verify the environment, then resolve the arguments: validate, canonicalize, and derive them
  - implement input dump functionality for debugging and verification purposes
- `action-target.usage.sh`: here you define:
  - script-specific help text
  - reuse the common help and common CI texts
  - implement usage display functionality, including short and long forms
- `action-target.sh`: the main executable:
  - calls `get_arguments "$@"`
  - implements the business logic and calls script's or library business functions

New scripts should follow the pattern: `*.usage.sh` and `*.args.sh` and SHOULD implement the boilerplate code for input and help
text. If scripts will run in CI, as well as standalone, source `gh_core.sh` instead of `core.sh` at the top for GitHub Actions integration.

### The `get_arguments` Pipeline

`get_arguments` only orchestrates. Each stage is its own function, so each can be tested on its own (see
`scripts/bash/tests/src/test_diff_shared_args.bats`, the reference implementation):

```bash
function get_arguments()
{
    parse_arguments "$@"       # CLI tokens -> variables; a malformed command line exits through usage
    usage_if_requested         # -h/--help: show the help and exit 0, before any check or side effect
    verify_environment         # argument-independent preconditions: tools, environment variables
    resolve_arguments          # validate + canonicalize + derive, then freeze (readonly)
    exit_if_has_errors         # the single gate for both stages above: all errors, then the usage
    dump_args
}
```

- **`parse_arguments` is pure**: it maps tokens to variables and touches no files, no git, no network. Its only errors
  are malformed command lines (unknown option, missing value), reported through `usage`.
- **`verify_environment` vs. `resolve_arguments`**: *verify* confirms facts about the machine (`git` is installed);
  *validate* checks the values the user gave. `verify_environment` runs first, because resolution may need the tools it
  checks. A check that depends on a resolved value (e.g. "vm2.DevOps is on `main`", known only once `vm2_repos` is
  resolved) belongs in `resolve_arguments`, at the point where the value becomes known.
- **Both stages report and return; they do not exit.** They record failures with `error`/`with_error`, and
  `exit_if_has_errors` in `get_arguments` ends the run, so the user sees every problem at once. The exception is a
  **circuit breaker**: a value everything after it depends on (e.g. `vm2_repos`, the SoT) may stop the run when it
  cannot be resolved, because nothing after it can be checked meaningfully.
- **Side effects come last, and only on a clean run**: e.g. a temporary file is created only when `has_errors` is false.

## Bash Library

All core library files live in `scripts/bash/lib/` and are sourced by scripts that need them:

| File                       | Purpose                                                           |
|----------------------------|-------------------------------------------------------------------|
| `gh_core.sh`               | GitHub Actions environment integration (sources core.sh)          |
| `core.sh`                  | Initialization, trap handlers                                     |
| `_constants.sh`            | ANSI color codes and a few other constants                        |
| `core.state.sh`            | Common state variables (quiet, verbose, dry-run, trace modes)     |
| `_error_codes.sh`          | Error code constants                                              |
| `_predicates.sh`           | Boolean checks (`is_array`, `is_positive`, etc.)                  |
| `_predicates.tools.sh`     | Tool presence checks (`is_tool_present`, `verify_git`, etc.)      |
| `_predicates.json.sh`      | JSON checks (`is_json`, `validate_json_array`, etc.)              |
| `_diagnostics.sh`          | Output streams (`tee_stdout`, `to_summary`), error/bug counters   |
| `_diagnostics.messages.sh` | Logging (`error`, `with_error`, `bug`, `warning`, `trace`, etc.)  |
| `core.args.sh`             | Common argument parsing to initialize core state                  |
| `_semver.sh`               | Semantic versioning utilities                                     |
| `_sanitize.sh`             | Input validation (`is_safe_path`, `is_valid_gh_reason`, etc.)     |
| `_dump_vars.sh`            | Dumps the values of bash variables in a tabular format            |
| `_user.sh`                 | User interface primitives                                         |
| `_git.sh`                  | Git operations (plain git, no hosting service)                    |
| `_git.gh.sh`               | GitHub: naming rules, repo state, `gh` transient predicate        |
| `_git.vm2.sh`              | Git operations with focus on vm2 repos                            |
| `_xml.sh`                  | Generic XML value reading via `yq`                                |
| `_dotnet.constants.sh`     | `dotnet` exit codes, build-information keys, values in use        |
| `_dotnet.predicates.sh`    | Validation of configuration, TFM, RID, MinVer, NuGet server, etc. |
| `_dotnet.args.sh`          | Common `dotnet` argument parsing and validation                   |
| `_dotnet.msbuild.sh`       | MSBuild properties, argument conversion, build information        |
| `_dotnet.ver.sh`           | .NET SDKs and channels: repo, SoT, release index, installed       |
| `_dotnet.sh`               | Clean, restore, build, pack, and solution helpers                 |

See `scripts/bash/lib/FUNCTIONS_REFERENCE.md` for the full function inventory.

### Input parameters

Bash has a limited mechanism for passing input parameters to functions. Parameters are passed by position and are accessible
within the function using the special variables `$1`, `$2`, ..., `$N` for the first, second, ..., N-th argument, and `$#` for
the total number of arguments. This is not enough especially when it comes to sensitive areas like CI/CD pipelines, where more
robust and secure handling of input parameters is often required. Also, for a general purpose library like the one provided by
vm2.DevOps, it is important to have a consistent and reliable way to handle input parameters across all functions.

### Parameter Conventions

Functions that accept variadic input (variable-length parameter lists) MUST place the variadic input at the end of the
parameter list. It is acceptable the variadic input to include option flags as ordinary arguments, e.g., `"-h"` or
`"--header"`, to signal the presence of a specific behavior, mode, special treatment of the following parameter(s) - turning
them into "named arguments", etc.

Nameref **output** parameters SHOULD be placed after all input parameters. If the function accepts variadic input, place the
output nameref parameters immediately before the variable-length list. Exceptions would be OK for the sake of readability and
maintainability.

Input nameref parameters (for indexed or associative arrays) can be placed anywhere among the input parameters, but they SHOULD
precede any output nameref parameters.

Typed optional positional parameters in the middle are acceptable for small, internal Bash APIs when the type boundary is
genuinely unambiguous, e.g. optional boolean parameter before integer (all digits) parameter. Use named options when the
interface is public, complex, or expected to grow.

### Parameter and Precondition Validation Patterns

For **maintainability**'s sake, Bash functions that validate their own call arguments (`$#`, `$1`, `$2`, etc.) SHOULD follow an
**accumulate-then-exit** shape, not an exit-on-first-failure pattern. This way, as many as possible argument validation errors
are collected and reported together, providing a comprehensive view of all programming issues at once in this part of the
calling script. Validation errors are not considered runtime errors; they indicate problems in the calling code that need to be
fixed, therefore the function should exit after reporting all validation errors. This also separates programming code errors
(bugs) from runtime errors and helps maintain clear boundaries between argument validation and the actual function logic.

```bash
function foo()
{
    (( $# == <N> )) ||
        bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires <N> arguments (provided $#):" \
                                     "  - <arg1 role>" \
                                     "  - <arg2 role>" \
                                     "  - ... "

    # if $1 is missing it is already reported by the argument count check, otherwise we validate its value
    [[ ! -v 1 || $1 =~ <regex> ]] ||
        bug "$err_specific_code_1" "${FUNCNAME[0]}() requires argument 1, <role>, to <constraint> (provided '${1-<missing>}')."
    # if $1 is missing it is already reported by the argument count check, otherwise we validate its value
    [[ ! -v 2 ]] || is_boolean $2 ||
        bug "$err_specific_code_2" "${FUNCNAME[0]}() requires argument 2, <role>, to <constraint> (provided '${2-<missing>}')."

    exit_if_has_bugs

    # business logic follows
    local -i _rc="$success"
}
```

#### Start Every Function with a **Formal** Parameter Validation Checks

These types of errors are not recoverable and indicate a programming mistake. Accumulate all validation errors and exit the
script immediately with `exit_if_has_bugs`.

- Use the `bug` function to report the calling script programming errors, e.g. the caller passed an invalid number of arguments,
  or invalid argument types (e.g. "not boolean" or "not integer" or "bad syntax")
  - `bug` should be used consistently for all argument validation failures, that clearly indicate violations of the calling
    contract. In other words `bug` MUST indicate that the calling script was written incorrectly
  - Every invocation of `bug` is recorded in a global counter that contributes to the final decision made by
    `exit_if_has_bugs`
- The first validity test MUST be for a valid number of arguments (using `(( $# == <N> ))`)
- Each subsequent test MUST probe the existence of the respective argument with `[[ ! -v N ]] || is_... $<N>`, because
  a positional parameter may not be present and that fact was already reported in the first test (do not compound the
  reporting)
- Perform as many formal tests as possible and finish with `exit_if_has_bugs`: this will report to the caller all script
  errors. Avoid compounding of bugs, e.g. checking for the existence of an argument after already reporting it as missing

#### Follow the Formal Checks with **Runtime** Checks

These types of errors are typically caused by user input or environmental conditions rather than programming mistakes. They may
be recoverable or according to the function contract, indicate conditions that need to be handled differently.

- Follow the formal parameter validation block with runtime checks that use `error` to report issues that are not programming
  mistakes but rather user input or environmental problems
- Report and accumulate all runtime errors using the `error` function
- `error` has its own global counter and contributes to the final decision made by `exit_if_has_errors`
- Since some runtime errors can be recovered from or a non-zero error code may not be reporting a failure but a condition that
  should be treated differently, depending on the context. In those cases, use the other global error count functions:
  `has_errors`, `get_errors`, `set_errors`, and `reset_errors` to control the error handling flow.
- **`exit_if_has_errors` MUST NOT be called from `scripts/bash/lib/*.sh` library functions — only from top-level
  scripts.** `exit_if_has_errors` hard-exits the process, which takes the decision to terminate away from whoever
  is calling the library function — possibly another library function several layers up, not the top-level script
  at all. A library function that accumulates `error`s MUST instead `return` a non-zero error code and let its own
  caller decide whether to propagate, retry, or exit. This mirrors the `bug`/`error` (exception/`Result<T>`)
  distinction exactly: `exit_if_has_bugs` staying in library code is correct even so, because a `bug` is a caller
  contract violation with no possible recovery at any layer — same as an exception, it is fine, in fact necessary,
  for it to abort immediately regardless of call depth. An `error`, like a `Result`, is a legitimate outcome the
  caller is expected to branch on, and only a top-level script is in a position to decide "branch on it by exiting
  the process."

Because of the difference in the targeted audience for `bug` and `error` messages, `exit_if_has_bugs` just displays a summary
message, whereas `exit_if_has_errors` displays a summary message *and* a short usage text. The usage text can be suppressed with
an optional parameter: `exit_if_has_errors false`

If possible and safe, use the value of the failed argument in the error message for easier debugging, e.g.:

  ```bash
  error "$err_specific_code" "${FUNCNAME[0]}() requires argument <N>, <role>, to <constraint> (provided '${N-<missing>}')."
  ```

Functions that interleave positional-argument parsing with validation (`shift`-based, e.g. `execute_with_retry` in
`core.sh`, `enter_value` in `_user.sh`) may need **multiple** accumulate-then-gate blocks in sequence — one per
"phase" of argument consumption — since a later check's meaning can depend on an earlier `shift` having already
happened.

##### Chaining Fallible Steps with `with_error`

A sequence of steps where each one runs only if all previous ones succeeded is railway-oriented programming (ROP) done by
hand: a failure switches to the error track, and every later step stays on it. `with_error` (`_diagnostics.messages.sh`) is the
"switch tracks" operation. It records a vm2 `$err_*` code in the caller's variable, reports the failure with `error`, and
returns `$success`, so `cmd || with_error …` never trips `errexit`:

```bash
declare -i rc=$success
declare results_text=''
declare -a results=()

results_text=$(get_results)                                   || with_error rc "$err_tool_error" "Failed to get the results."
((rc!=success)) || [[ -z $results_text ]] || readarray -t results <<< "$results_text"
((rc!=success)) || some_tool --input "$input_file"            || with_error rc "$err_tool_error" "some_tool failed."
((rc!=success)) || chmod --reference="$file" "$new_file"      || with_error rc "$err_io_failure" "Failed to set the mode."
((rc==success))                                               || return "$rc"   # top-level script: exit_if_has_errors
```

- **Every step after the first starts with the guard `((rc!=success)) ||`.** That is the ROP `Bind` short-circuit,
  inlined by hand. In C#, the short-circuit lives once in the combinators (see CONVENTIONS.md); bash cannot do that: a
  combinator would take the step as `"$@"`, and an assignment (`x=$(…)`) or a redirection (`> file`, `< file`) cannot be
  passed as arguments. The inlined guard is the only form that works for every kind of step, so do not "fix" it.
- `with_error` adds the failed command's own exit status (`Exit code: N`) to the message: `$rc` carries the logical vm2
  code, the message carries the tool's code. It leaves the line out when the status adds nothing: `0`, `1` (the generic
  failure, e.g. a failed `[[ … ]]`), or the vm2 code itself (one of our own functions failed). The stack dump and the
  `@ file (line)` location start at the caller.
- The vm2 code MUST be non-zero: a `0` would leave `rc` at `$success`, and the chain would continue as if nothing had
  failed.
- Capture a command's output with `x=$(cmd) || with_error …`, which keeps `cmd`'s exit status. A temporary file is needed
  only when the step really writes one (a tool's `--output` file), or when `stdout` and `stderr` must be captured
  separately. Never `local x=$(cmd)`: `local` masks it with its own.
- **Process substitution (`readarray … < <(cmd)`, `done < <(cmd)`) loses `cmd`'s exit status: use it only for in-memory
  transforms** -- `jq`, `sed`, `awk`, `printf … | sort` over a variable that is already in memory, which fail only on a
  bug upstream. Anything that reads a remote (`gh`, `git ls-remote`), a git ref (`git log "$base..HEAD"`), a file of user
  input (a JSON config), or one of our own functions is captured first, then read from the variable:
  `x=$(cmd) || with_error …`, then `readarray -t arr <<< "$x"`. Otherwise a failure reads as a valid empty answer: no
  commits to validate, no settings configured, no files to compare. Our own functions lose more than the exit status:
  the `error`s they record increment `__errors` in the subshell, and the count is lost. (`find` and `grep` over a local
  tree are acceptable: a failure shows on `stderr` and leaves at most a partial list, and `grep`'s "no match" is a
  correct empty answer.)
- A library function ends the chain with `return "$rc"`; only a top-level script may end it with `exit_if_has_errors` (see
  above).

### Returning Values from Functions

Bash functions have **only one** formal return channel: the exit status. They can communicate additional results through:
`stdout`, caller's variables modified through namerefs, or shared global state. These mechanisms have different scoping,
buffering, and error-propagation behavior, especially when command substitution and other piping mechanisms are involved.

- **Exit status**: All functions return an integer exit status using explicitly the `return` command or implicitly return the
  status of the last executed command. By convention, `0` indicates success, and any non-zero value indicates an error. This is
  a good choice for:
  - functions that perform an action (have side effects) and need to only signal success or failure to the caller
  - predicate functions that answer yes/no to some question, e.g., `is_integer`, `is_defined_associative_array`, etc. The
    predicates should return `$positive=0` for **"yes"** or `$negative=1` for **"no"**.

- **Output**: A function can print a value to the standard output `stdout`, which can then be captured by the caller using some
  piping mechanism like command substitution, e.g., `output_value="$(my_function)"`. Use this method when your function does
  not have side effects that modify the state of the calling script, like global variables.

  For example, the function `error` in `_diagnostics.messages.sh` increments the global error counter `__errors`, which is
  tested by `exit_if_has_errors`. However, `$(...)` is executed in a subshell, so **no** changes to global variables within the
  command substitution will affect the caller's environment, e.g., in this case the global counter `__errors` would not be
  updated at all. Therefore, this code will **not** have the desired effect:

  ```bash
  # (( __errors == 0 )) == true
  output_value="$(my_function)"
  # my_function runs in a subshell with environment copied from the parent shell.
  # Suppose my_function fails and reports the failure by calling the function error().
  # error increments the global counter __errors (in the subshell).
  # exit the subshell BUT in the calling shell the global counter __errors remains unchanged:
  # (( __errors == 0 )) == true
  exit_if_has_errors # will never exit
  ```

  Command substitution can preserve two separate results:
  - the function's standard output - `stdout` - can be captured as data, and
  - the exit status can be captured in the calling script

  However, variable mutations made inside the command substitution, including changes to the global error counter, are lost and
  only the exit code is captured: `output_value="$(my_function)" || _rc=$?`. This corrects the previous script example by
  capturing both the output and the exit status explicitly:

  ```bash
  output_value="$(my_function)" || {
      _command_rc=$?;
      error "Failed to run 'my_function' (exit code $_command_rc)."
  }
  exit_if_has_errors
  ```

  Pipelines are often preferable for transforming or capturing output from **external** commands because those commands
  communicate only through their streams rather than through shared shell variables. The command substitution still runs in a
  subshell, so shell-variable side effects remain unavailable to the caller. Also, without `set -o pipefail`, the pipeline
  status is normally the status of its last command.

  ```bash
  _remote_stable_tag=$(
      git -C "$_dir" ls-remote --tags --refs origin 2>"$noise_sink" |
      awk '{print $2}' |
      sed 's#refs/tags/##' |
      grep -E "$semverTagReleaseRegex" |
      sort -V |
      tail -n1
  ) || _rc=$?

  ```

- **Nameref**(s): A function can use *nameref*s (name references) to indirectly set a variable in the caller's scope. This
  allows the function to effectively return a value by modifying the variable whose name is passed as an argument. Use a
  syntax like this: `declare -n __var="$1"`, or  `local -n __var="$1"`, to create a nameref - an alias for another shell
  variable. This method is preferable over the previous "output via stdout" method, because it:
  - does not hide the side effects
  - avoids the need for command substitution (or other piping mechanisms)
  - is generally more efficient and reliable

  Here is the previous example rewritten to use a nameref, instead of command substitution. The function's contract is to pass
  the name of a variable as the argument. On return from the function, that variable will contain the result:

  ```bash
  my_function() {
      (( $# == 1 )) ||
            bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 argument (provided $#): the name of a variable to receive the result."
      # properly validate the parameter as a defined variable within a param validation pattern - see above
      [[ ! -v "$1" ]] ||
            is_defined_variable "$1" ||
            bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 1 to be the name of a defined variable (provided '${1-<missing>}')."

      exit_if_has_bugs

      local -n __output="$1"

      # perform some operations
      if ! some_command; then
          error "Failed to run 'some_command'."
          return $failure
      fi

      __output="result"
  }

  output_value=''
  my_function output_value
  exit_if_has_errors
  ```

- **Global variables**: A function can modify global variables that can be accessed by the caller. This is less preferred due to
  the implicit side effects and reduced clarity, but it is sometimes used for modifying global script settings (e.g.
  `set_verbose` or `set_errors`) or for returning complex data structures and/or multiple values.

### Function Types

#### Predicates

Predicate functions are named `is_xyz` or `has_xyz`, e.g. `is_defined_array`, `is_positive`, and `has_errors`. They are pure:
they return `$positive` (0) for **true** or `$negative` (1) for **false**, print no messages, and have no side effects. The
only thing they report is a `bug`: a call that violates their contract (e.g. the wrong number of arguments). This makes them
the right tool for the formal argument checks: `is_xyz "$1" || bug "$err_…" "…"`.

A nameref parameter of a predicate is read-only, and is used only to pass an array.

#### Validation Functions

Validation functions check a value and **report what is wrong** with `error`. They return `$success` or the specific `$err_*`
code of the failure, so the caller writes `is_valid_xyz "$x" || _rc=$?` instead of `is_xyz "$x" || with_error _rc …`
(the latter reports twice if `is_valid_xyz` is used). The prefix says what kind of check it is:

| Prefix         | Checks                                                                          | Example                         |
|----------------|---------------------------------------------------------------------------------|---------------------------------|
| `is_valid_xyz` | the value is well formed; usually calls `is_xyz`                                | `is_valid_branch_name`          |
| `is_safe_xyz`  | a refinement of *valid*: also safe to use, for a subject that can be valid but  | `is_safe_path`                  |
|                | unsafe (`/usr/bin/apt` is a valid path, not a safe one); MUST be used on        |                                 |
|                | untrusted input, e.g. in GitHub Actions                                         |                                 |
| `validate_xyz` | validates **and** produces a value: canonicalizes the subject in place, or      | `validate_preprocessor_symbols` |
|                | derives values from it, through a nameref                                       |                                 |
| `verify_xyz`   | a fact about the machine: a tool is installed, recent enough, authenticated;    | `verify_gh`                     |
|                | may cache the result, and may only warn for an optional tool                    |                                 |
| `assert_xyz`   | a caller's contract only: reports `bug`s and exits, never returns an error      | `assert_classifier_args`        |

- Report every independent failure, then return the code of the last one (`with_error` does that). Skip a check whose
  input an earlier check has already rejected, with the guard `((_rc!=success)) ||`: a missing file is reported
  once, as missing, not again as "not a file" or "not valid JSON".
- A validator that only answers yes or no is an `is_valid_xyz` or an `is_safe_xyz`, not a `validate_xyz`.
- A pure presence check stays a predicate: `is_tool_present`, not `verify_tool`.
- A subject does not need every form. If `is_xyz` would be called only by `is_valid_xyz`, fold it in.
- A family lives with its data, in the file of its subject (`_git.gh.sh`, `_dotnet.predicates.sh`, `_predicates.json.sh`);
  `_predicates.sh` and `_sanitize.sh` keep the general-purpose ones.
- These rules cover `scripts/bash/lib`. A script's own helpers may be named for their step.
- `scripts/bash/src/lint-vm2.sh` (check 9) reports a predicate or an `assert_xyz` that calls `error`, `with_error`,
  `warning`, or `info`, and a validator that calls none of them.

#### Functions Forwarding `stdin`

These functions read `stdin` and write it to one or more destinations, depending on the environment: `tee_stdout`,
`tee_stderr`, `tee_output`, and `to_summary`. The `tee_*` functions always write to their standard stream (`tee_output` to
`stdout`); when `$ci_system` is `github`, they also append each line to the file that GitHub Actions names in
`$GITHUB_STEP_SUMMARY` (`tee_stdout`, `tee_stderr`) or `$GITHUB_OUTPUT` (`tee_output`). Outside GitHub Actions those variables
are never read. `to_summary` renders Markdown with `glow` in a local run where `glow` is installed, and goes through
`tee_stdout` otherwise. `trace()` is the one logging function that does NOT go through a `tee_*` helper -- it always
writes a plain `stderr`-only line, in every context, and never touches the step summary. For more information see the
[ARCHITECTURE document](docs/ARCHITECTURE.md).

#### Functions Returning Values in `stdout`

These functions return their non-boolean results through `stdout` rather than using the `$positive`/`$negative` convention.
Examples include `trim`, `get_table_format`, `get_directory_build_props`. These functions are typically used when the primary
purpose is to compute and return a value rather than to indicate success or failure. The return value SHOULD be captured by the
caller using command substitution or other `stdout` redirection mechanisms. In these cases **the functions run in a subshell and
any side effects within the function will not affect the calling context.**

#### Functions Modifying Variables

These functions modify the values of input variables passed by name reference. They typically do not return a value through
`stdout` and may instead use exit codes to indicate success or failure. Examples include `warning_var`, `trim_var`, and
`resolve_repo_root`. The caller should be aware that these functions can have **side effects that persist beyond the function's
scope**. There is no naming convention for such functions but they should be clearly documented to indicate their side effects.
In many cases the functions modifying variables are more efficient and reliable than functions that return values through
`stdout`.

## Shared File Sync

Files that are canonical in `vm2.Templates` (`.editorconfig`, `.github/CONVENTIONS.md`, `Directory.Build.props`, etc.) are
synced here via `diff-shared.sh`. The mapping is in `scripts/bash/diff-shared.config.json`.

**Do not edit synced files directly** without also updating the canonical source in `vm2.Templates`.

## Documentation Reference

| File                                                            | Covers                                                                             |
|-----------------------------------------------------------------|------------------------------------------------------------------------------------|
| `docs/CONSUMER_GUIDE.md`                                        | Integrating vm2.DevOps into a consumer repo                                        |
| `docs/ARCHITECTURE.md`                                          | Detailed workflow and script design                                                |
| `docs/WORKFLOWS_REFERENCE.md`                                   | All reusable workflows: inputs, outputs, secrets                                   |
| `docs/SCRIPTS_REFERENCE.md`                                     | CI/CD scripts: args and behavior                                                   |
| `docs/CONFIGURATION.md`                                         | Required repository variables and secrets                                          |
| `docs/RELEASE_PROCESS.md`                                       | MinVer versioning, prerelease and stable flows                                     |
| `docs/DEVELOPER_WORKFLOW.md`                                    | Conventional Commits, PR process                                                   |
| `docs/GIT_PLAYBOOK.md`                                          | Rebase-first workflow and git operations                                           |
| `docs/ERROR_RECOVERY.md`                                        | Failure scenarios and recovery runbooks                                            |
| `docs/diff-shared.md`                                           | Documents the features and file formats of the shared file contents sync mechanism |
| `docs/cheat-sheets/GITHUB_ACTIONS_CHEAT_SHEET.md`               | Short reference for GitHub Actions usage and best practices                        |
| `docs/cheat-sheets/SUBSHELL_CHEAT_SHEET.md`                     | Short reference for bash subshell usage and best practices                         |
| `docs/cheat-sheets/BASH_PARAMETER_EXPANSION_CHEAT_SHEET.md`     | Short reference for the bash `${…}` parameter expansion forms                      |
| `docs/cheat-sheets/BASH_CONDITIONAL_EXPRESSIONS_CHEAT_SHEET.md` | Short reference for the bash `[[ … ]]` tests (strings, numbers, variables, files)  |
| `docs/cheat-sheets/BASH_ERREXIT_CHEAT_SHEET.md`                 | Short reference for when `set -e` stops a bash script, and when it does not        |
| `docs/cheat-sheets/DOTNET_VERSIONS_CHEAT_SHEET.md`              | Short reference for .NET channel/release/runtime/SDK versions, their selection     |
| `docs/HARDENING.md`                                             | Security hardening guidelines for the repository                                   |
| `docs/TOOLS.md`                                                 | Reference for tools used in the repository/CI-CD pipelines                         |

## Bash Conventions

> [!NOTE]
> Moved here from the shared `.github/CONVENTIONS.md` (synced to every vm2 repo) because this content only matters
> where bash is actually written and maintained — this repo. Canonical source of the move: `vm2.Templates/templates/AddNewPackage/content/.github/CONVENTIONS.md`.

**In POSIX shell, `&&` and `||` have equal precedence and are left-associative — `&&` does NOT bind tighter than `||`
the way it does in C-family languages, so `A || B && C` parses as `(A || B) && C`, not `A || (B && C)`.** A bare
assignment (`_rc=value`) as the middle operand always "succeeds," so `cond || _rc=value && error ...` silently runs
`error` unconditionally, regardless of `cond`. Use `cond || { _rc=value; error ...; }` instead whenever more than one
statement must run on failure. See also
[GitHub Actions Expressions: `&&`/`||` Is Not If/Then/Else](.github/CONVENTIONS.md#github-actions-expressions--is-not-ifthenelse)
for the same trap in workflow YAML.

### Variables and Dynamic Scope

- Function-local variable names MUST begin with `_`. Bash uses dynamic scope: a called function can read and modify the
  caller's locals unless it declares a local variable with the same name. The prefix reduces accidental collisions with
  globals and environment variables; it does not eliminate collisions between functions.
- A nameref (`local -n`) MUST have a name distinct from the target name and from locals in callers that may be visible
  through dynamic scope. In particular, a function receiving a target variable name MUST NOT give its nameref the same
  name commonly used by callers; that can create a circular nameref.
- Validate a variable name before creating a nameref to it. Create the nameref only after the parameter-validation gate.
- When iterating over variable names, use indirect expansion (`${!_name}`) rather than assigning successive targets to a
  nameref in the loop body. Assigning to a nameref writes through to its current target; it does not re-target the
  reference.
- Remember that the left side of a pipeline executes in a subshell. A function that mutates a variable through a nameref
  MUST run in the current shell; pass input through redirection or process substitution instead of piping into it.
- To pass an output variable on to another function, pass the name your caller gave you: `"$1"`, or `"${!__out}"` when
  you hold it in a nameref. For a nameref, `${!__out}` expands to the name of its target, not to the value of the
  variable named by its value. Never pass the nameref itself: `is_mutable` and the array predicates reject a nameref,
  so the callee would report a bug.

### Function Parameter Validation

Reusable functions MUST accumulate all useful parameter errors and pass one validation gate before business logic:

```bash
function example()
{
    local -i _rc="$success"

    (( $# == 1 || $# == 2 )) ||
        with_error _rc "$err_invalid_arguments" "${FUNCNAME[0]}() requires 1 or 2 arguments (provided $#)."

    [[ ! -v 1 || -n $1 ]] ||
        with_error _rc "$err_argument_value" "${FUNCNAME[0]}() requires argument 1, the input name, to be non-empty (provided '${1-<missing>}')."

    [[ ! -v 2 || $2 =~ ^(true|false)$ ]] ||
        with_error _rc "$err_argument_type" "${FUNCNAME[0]}() requires optional argument 2 to be 'true' or 'false' (provided '${2-<missing>}')."

    ((_rc==success)) || return "$err_invalid_arguments"

    local _input=$1
    local _flag=${2:-false}
    # business logic
}
```

- Check overall arity separately with `$#`. Do not return immediately after the arity check: report independently useful
  errors for invalid arguments as well.
- After the arity check, test every positional parameter, required or optional, with `[[ ! -v N || predicate ]]`. The arity
  check has already reported a missing argument: reporting it again would only compound the output and, since the last
  bug's code becomes the exit code, hide `$err_invalid_arguments`. The existence check MUST precede expansion of `$N`, so
  validation remains safe under `set -u`.
- Commands cannot be invoked inside `[[ ... ]]`. Guard command predicates explicitly, for example:
  `[[ ! -v 1 ]] || is_defined_array "$1" || { ...; }`.
- Each failed check MUST log the specific applicable error code (`$err_argument_type`, `$err_argument_value`,
  `$err_invalid_nameref`, and so on). After all checks, the validation gate MUST return the generic
  `$err_invalid_arguments`, so callers need only one sentinel for a bad call.
- Error messages MUST identify the argument number, its role, and the expected constraint. Render a possibly absent
  value with `${N-<missing>}`; never expand an unguarded positional parameter merely to report an error.
- Do not assign required positional parameters to locals, create namerefs, or perform business logic before the gate.
- Validation of global or environment state is a precondition check, not argument validation. It MAY use the same
  accumulate-then-gate shape, but MUST return the code that describes the failed precondition, commonly
  `$err_logic_error`, rather than `$err_invalid_arguments`.
- A parser that consumes arguments with `shift` MAY use multiple validation gates, one before each dependent phase.
- Top-level CLI parsers and configuration functions that intentionally terminate through `usage()` or
  `exit_if_has_errors()` MUST retain that process-exit behavior. They SHOULD accumulate errors with `error` calls and
  invoke the exit gate once; do not convert them into reusable return-based functions.

### Argument-Dispatcher Precondition Ordering

Bash argument parsers commonly chain several optional handlers, each claiming the tokens it recognizes and returning
failure for the rest, so the caller can fall through to the next one (e.g. a script's own `case` block trying
`get_common_arg`, then a shared `get_common_*_arg`, then its own options). In this shape:

- **Determine applicability before validating shape.** A handler MUST decide whether an option belongs to it (a
  `case`/pattern match on the option's *name*) before it inspects or requires anything about the option's *value*.
  Checking a value's presence or format ahead of that membership check makes the handler misfire on inputs that were
  never meant for it — for example, an ordinary positional argument that happens to be the last token on the command
  line gets treated as "my option, and its value is missing," when it is not this handler's option at all.
- A handler in this chain has exactly one legitimate way to say "not mine": return failure without touching the
  value or any option-specific state. It has exactly one legitimate way to say "mine, but malformed": having matched
  the option name, *then* validate the value and report a specific, actionable error.
- **Reservation arms.** The shared handlers run *before* a script's own `case` (`get_common_arg "$_option" &&
  continue`, likewise `get_common_dotnet_arg`), so their options never reach it. Each `case` still carries one
  reservation arm per shared handler, listing exactly the options that handler consumes. The arm never runs; it is
  there so ShellCheck (SC2221/SC2222) flags any script-specific arm that reuses one of those options. Its body is
  `exit_with_bug "$err_logic_error" …`, so if a stale list ever lets a token through, the run fails loudly
  instead of swallowing the token. When a shared handler gains or loses an option, update its reservation arm in **every**
  parser: a missing name loses the ShellCheck protection, and an extra one turns a now-unknown option into a bug
  report instead of `-*)`'s "Unknown option".
- **Reject unknown options explicitly; never let them fall through to the positional catch-all.** A parser that
  accepts positional arguments MUST reject every token that starts with `-` and matched none of its options.
  Otherwise a typo (`--all-repo`) or a removed option (`--repo-name`) is silently taken as a positional value, and
  either fails later with a misleading message or, worse, succeeds. In a `case`-based parser, use a dedicated `-*)`
  arm, placed **after** every specific option arm and immediately before `*)`: `case` takes the first matching arm, so
  placed any higher, `-*)` would shadow real options. The arm keeps the two rules apart (unknown option vs. positional
  argument) and is easy to add or remove. A positional value that genuinely starts with `-` must then be written as
  `./-name`, the usual Unix convention.

```bash
            --summary-file|-sf )
                (( $# >= 1 )) || usage "$err_missing_argument" "Missing value for $_option"
                summary_file="$1"; shift
                ;;

            -* ) usage "$err_unknown_argument" "Unknown option: $_option"
                ;;

            * ) # positional arguments only -- every token starting with '-' was handled above
                ...
                ;;
```

A parser that is not a `case` (e.g. `build.args.sh`: a chain of `get_common_*_arg … && continue` and `[[ ]] ||`
tests) puts the same check inline, before its positional handling:
`[[ "$_option" != -* ]] || usage "$err_unknown_argument" "Unknown option: $_option"`.

### Long-Form Options in Script Bodies

When a script or function invokes another vm2.DevOps script or library function that itself accepts an option, use
the option's **long form** (`--verbose`, `--header`, `--configuration`) in the checked-in call, not its short alias
(`-v`, `-h`, `-c`). A long-form flag is self-documenting at the call site — a reader does not need to look up what
`-md` means the way they might need to for `--markdown`. Short forms exist for fast, interactive, one-off terminal
use, where brevity outweighs at-a-glance clarity; that tradeoff does not hold for a call site that is read far more
often than it is typed.

```bash
# Preferred: long-form options make the call self-explanatory
dump_vars --force --quiet --header "Arguments for $script_name:" package_project reason

# Avoid: short forms make the reader go look up what -f/-q/-h mean
dump_vars -f -q -h "Arguments for $script_name:" package_project reason
```

**Exception: the `__message()`-family functions** (`error`, `warning`, `info`, `trace`, `bug`, `usage`,
`exit_with_error`, `exit_with_bug`). Their own options — `--error-code`/`-ec`, `--stack-depth`/`-sd`, `--no-stack`/`-ns`,
`--stack-skip`/`-ss` — are used in **short** form throughout the codebase, by established convention: these calls appear at
essentially every validation and error-reporting site in every script, and the short forms keep them visually compact, so the
part that actually matters at each call site — the message text — stays the most prominent thing on the line.

**Put `-ec` after the message parts** (and `--dotnet-error-code`/`-dc` too). These flags are positional: the code's message
is printed exactly where the flag appears, so `error "$err_argument_value" "Bad commit message: $subject"` prints the
specific message first and the generic text of the code below it.

**Put the primary error code first.** `bug`, `error`, and all functions that call them, e.g. `usage`, `exit_with_error`,
`exit_with_bug` accept as a first parameter a "primary error code". This is equivalent to `-ec` at the end of the call. For
readability, put the primary error code first, instead of using -ec at the end of the call.

```bash
# Exception: message()-family functions keep their short forms
error "$err_argument_value" "Bad commit message: $subject"
usage "$_rc" "Invalid argument value for the option <option_name>"
```

### End of Options: `--` Before Variable Operands

A command reads an operand that starts with `-` as an option: `rm -rf "$dir"` with `dir='-f'` runs `rm -rf -f`. The
argument parsers already reject such values from the command line, and most paths are absolute (`realpath`, `mktemp`,
`$BASH_SOURCE`), so this is insurance, not a known hole. It costs two characters, and it matters most on `rm -rf`.

- **`rm`, `cp`, `mv`, `mkdir`, `ln`, `cd`, `pushd`, `basename`, `dirname`, and `realpath` with a variable operand: always
  `--`**, right before the first operand. The builtins `cd` and `pushd` accept it too. `--` does not change a lone `-`:
  `cd -- -` still goes to `$OLDPWD`.
- **`find` has no `--`.** A start path that begins with `-` is read as part of the expression, so make it absolute or
  give it a `./` prefix:

    ```bash
    local _dir=$1
    [[ $_dir == /* ]] || _dir=./$_dir     # find has no '--': a path starting with '-' would be read as an expression
    readarray -t _files < <(find "$_dir" -type f -name '*.csproj')
    ```

    Not `realpath`: it also resolves symlinks and makes a relative path absolute, so `find` prints different paths.
- **Git: never a blanket `--`.** In Git, `--` separates revisions from paths (`git checkout -- main` restores a file
  named `main`). Validate the value instead (branch and tag names cannot start with `-`), and pass full refs
  (`$git_heads_ns…`, `$git_tags_ns…`).
- **Not needed:** a value that cannot start with `-` (`mktemp` output, a `realpath` result, `$BASH_SOURCE`, a literal),
  and an option's own value (`git -C "$dir"`, `--head "$x"`): the option consumes it.

```bash
# Preferred
execute rm -rf -- "$artifacts"
test_name=$(basename -- "$test_project" .csproj)

# Avoid: a value starting with '-' becomes an option
execute rm -rf "$artifacts"
```

### Message Templates

Every message follows the template for its kind, so the same situation always reads the same way. `scripts/bash/src/lint-vm2.sh`
reports the most common departures (see its check 8).

| Kind                        | Reader    | Template                                                                                         |
|-----------------------------|-----------|--------------------------------------------------------------------------------------------------|
| `bug`: argument count       | developer | `foo() requires <count> (provided $#):`, then one line per argument: `"  - <role>"`              |
|                             |           | or, for one argument, inline: `foo() requires 1 argument (provided $#): <role>.`                 |
| `bug`: one argument         | developer | `foo() requires [optional ]argument <N>[, <role>,] to <constraint> (provided '${N-<missing>}').` |
| `bug`: global precondition  | developer | `foo() requires <the state> to <constraint>.`, e.g. `requires the variable 'repo' to be set.`    |
| `error`: a step failed      | user      | `Failed to <verb> <object> '<subject>'.` (`with_error` adds the tool's exit code)                |
| `error`: invalid user input | user      | `Invalid <thing> '<value>': <rule>.`                                                             |
| fix hint (a separate part)  | user      | imperative, without "Please": `Use '--visibility public\|private'.`                              |
| URL                         | both      | in angle brackets (RFC 3986, Appendix C), the sentence ends as usual: `See <https://…>.`         |
| code text                   | both      | one generic statement, present tense, no examples, no fix: `An argument is not a directory.`     |

- The code texts live in `_error_codes.sh` and `_dotnet.constants.sh`.
- `<count>` uses digits: `1 argument`, `2 arguments`, `1 or 2 arguments`, `2 to 5 arguments`, `at least 1 argument`,
  `at most 2 arguments`, `no arguments`. The verb is always `requires`: not `expects`, `takes`, or `accepts`.
- Quote every value with single quotes, and end every sentence with a period.
- `(provided …)` comes last, right before the final period. Never print a secret, not even as the provided value.
- A runtime `error` from a library function does not start with `${FUNCNAME[0]}()`: the `@ file (line)` location and
  the stack already name the function, and the user needs to know what failed, not where.
- The specific message adds information to the code text that `-ec` prints below it; it does not repeat it.

### Side Effects and Dry-Run

`--dry-run` (`-y`) answers one question: **"what would this run, with these arguments, change?"** It is a diagnostic
for the user, nothing more and nothing less. It is **not** an audit: an audit reports the state of things (including
what is already up to date); a dry run reports the intended changes of one particular invocation.

- **`execute` (`core.sh`) is the side-effect boundary.** Every command that changes anything (files, directories, git
  state, remote resources) MUST run through `execute`, or through a library wrapper that does (e.g. `dotnet_restore`).
  In dry-run mode `execute` prints `dry-run$ <command>` (arguments quoted with `%q`) instead of running it, so a dry run
  walks the real code path and shows the exact commands a real run would execute.
- **Read-only commands MUST NOT go through `execute`.** In a dry run `execute` runs nothing and returns success, so a
  query behind it always "succeeds": `if execute dotnet tool list …` concludes the tool is installed, and the dry run
  never reports the install a real run would do. Run queries (`dotnet tool list`, `git show-ref`, `gh pr list`) directly.
- **A `git fetch` that only refreshes remote-tracking refs counts as a query: run it directly.** It updates Git's local
  cache of the remote (`origin/*`, `FETCH_HEAD`, new tags), but no file, local branch, or commit. Behind `execute`, the dry run
  would compare with a stale `origin/main` and misreport what a real run would do. A fetch that changes anything else
  (e.g. `--force`, or a refspec that writes to a local branch) is a side effect.
- **The dry-run line goes to `stderr`,** so a caller capturing `stdout` (`x=$(execute …)`, `execute … > file`) never
  receives it as data. In a dry run the capture is empty; code that depends on it is an `is_dry_run` case (below).
- **To hide a command's noise, use `execute --quiet`**: it discards the command's `stdout` and `stderr` unless verbose
  mode is on, and never the dry-run line. Do not redirect `execute` itself (`execute … > "$noise_sink" 2>&1`): that also
  swallows the dry-run line. Do not use `--quiet` when the caller captures the output either: it discards exactly what
  the caller wants (e.g. the PR URL that `gh pr create` prints).
- **Extend a wrapper instead of bypassing it.** If a library wrapper lacks an option a script needs, extend the wrapper
  (e.g. the `dotnet_*` wrappers pass extra arguments through: `dotnet_restore "$project" --force-evaluate`) rather than
  calling the tool directly. A direct call silently opts out of dry-run, verbosity, and error handling.
- **`is_dry_run` is for exactly two cases:**
  1. code that **depends on a side effect the dry run suppressed** -- a branch that was not created, a package that was
     not packed, changes that were not staged: skip what cannot work, and *report* what would have happened;
  1. the **wording** of messages and summaries (e.g. "would commit, push, and open a pull request").

  It MUST NOT switch whole blocks of logic on or off: a dry run that skips logic exercises a different, untested path,
  and can misreport what a real run would do.
- **Pass `--dry-run` through to child scripts** instead of skipping the call, so the child reports its own intended
  changes.

```bash
# Preferred: side effects through execute (--quiet for noise); queries direct; is_dry_run only for a dependent step
if ! git -C "$repo" show-ref --verify --quiet "$git_heads_ns$branch"; then      # a query: runs directly
    execute --quiet git -C "$repo" switch -c "$branch"                        # a side effect: dry run prints it
fi
is_dry_run || [[ -s $package ]] || error "$err_tool_error" "Package '$package' not found or empty."

# Avoid: a query behind execute, a redirected execute, and is_dry_run as an on/off switch for a whole block
if ! execute dotnet tool list "$tool" --global; then ...; fi                 # always "installed" in a dry run
execute git -C "$repo" switch -c "$branch" > "$noise_sink" 2>&1              # the dry-run line is swallowed too
if ! is_dry_run; then
    (cd "$repo" && dotnet restore --force-evaluate)                          # bypasses the wrapper, untested path
fi
```
