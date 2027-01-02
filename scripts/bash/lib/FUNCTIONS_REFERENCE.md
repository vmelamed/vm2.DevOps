# Bash Library Functions Reference

<!-- TOC tocDepth:2..3 chapterDepth:2..6 -->

- [Bash Library Functions Reference](#bash-library-functions-reference)
  - [\_constants.sh](#_constantssh)
  - [core.sh](#coresh)
    - [on\_exit()](#on_exit)
    - [on\_err()](#on_err)
    - [add\_trap()](#add_trap)
    - [execute()](#execute)
    - [execute\_with\_retry()](#execute_with_retry)
    - [assert\_classifier\_args()](#assert_classifier_args)
    - [list\_of\_files()](#list_of_files)
    - [find\_files\_by\_precedence()](#find_files_by_precedence)
  - [core.state.sh](#corestatesh)
    - [is\_verbose()](#is_verbose)
    - [set\_verbose() / unset\_verbose()](#set_verbose--unset_verbose)
    - [is\_quiet()](#is_quiet)
    - [set\_quiet() / unset\_quiet()](#set_quiet--unset_quiet)
    - [is\_dry\_run()](#is_dry_run)
    - [set\_dry\_run() / unset\_dry\_run()](#set_dry_run--unset_dry_run)
    - [show\_noise\_sink()](#show_noise_sink)
    - [hide\_noise\_sink()](#hide_noise_sink)
    - [set\_trace\_enabled()](#set_trace_enabled)
    - [unset\_trace\_enabled()](#unset_trace_enabled)
    - [is\_trace\_enabled()](#is_trace_enabled)
    - [get\_table\_format()](#get_table_format)
    - [set\_table\_format()](#set_table_format)
    - [save\_state()](#save_state)
    - [restore\_state()](#restore_state)
    - [begin\_scope()](#begin_scope)
    - [end\_scope()](#end_scope)
    - [report\_open\_scopes()](#report_open_scopes)
    - [set\_glob\_star()](#set_glob_star)
    - [set\_null\_glob()](#set_null_glob)
  - [\_error\_codes.sh](#_error_codessh)
    - [error\_message()](#error_message)
    - [error\_name()](#error_name)
    - [http\_status\_to\_error\_code()](#http_status_to_error_code)
  - [\_predicates.sh](#_predicatessh)
    - [is\_case\_sensitive()](#is_case_sensitive)
    - [set\_case\_insensitive() / set\_case\_sensitive()](#set_case_insensitive--set_case_sensitive)
    - [is\_variable\_name()](#is_variable_name)
    - [is\_variable()](#is_variable)
    - [is\_nameref()](#is_nameref)
    - [is\_mutable()](#is_mutable)
    - [is\_indexed\_array() / is\_associative\_array() / is\_array()](#is_indexed_array--is_associative_array--is_array)
    - [is\_empty\_array()](#is_empty_array)
    - [is\_function()](#is_function)
    - [\_\_test\_with\_regex()](#__test_with_regex)
    - [is\_boolean()](#is_boolean)
    - [is\_natural()](#is_natural)
    - [is\_non\_negative()](#is_non_negative)
    - [is\_exit\_code()](#is_exit_code)
    - [is\_positive()](#is_positive)
    - [is\_non\_positive()](#is_non_positive)
    - [is\_negative()](#is_negative)
    - [is\_integer()](#is_integer)
    - [is\_decimal()](#is_decimal)
    - [is\_base64()](#is_base64)
    - [is\_in()](#is_in)
    - [is\_in\_i()](#is_in_i)
    - [is\_windows()](#is_windows)
    - [is\_filename()](#is_filename)
    - [is\_path()](#is_path)
    - [is\_secret()](#is_secret)
    - [is\_percentage()](#is_percentage)
  - [\_predicates.tools.sh](#_predicatestoolssh)
    - [is\_tool\_present()](#is_tool_present)
    - [verify\_git() / verify\_gh() / verify\_jq() / verify\_yq()](#verify_git--verify_gh--verify_jq--verify_yq)
    - [verify\_check\_jsonschema()](#verify_check_jsonschema)
    - [verify\_dotnet()](#verify_dotnet)
  - [\_predicates.json.sh](#_predicatesjsonsh)
    - [is\_json()](#is_json)
    - [is\_json\_file()](#is_json_file)
    - [is\_valid\_json\_with\_schema()](#is_valid_json_with_schema)
    - [validate\_json\_array()](#validate_json_array)
  - [\_diagnostics.sh](#_diagnosticssh)
    - [tee\_stdout() / tee\_stderr() / tee\_output()](#tee_stdout--tee_stderr--tee_output)
    - [has\_errors()](#has_errors)
    - [get\_errors()](#get_errors)
    - [get\_last\_error()](#get_last_error)
    - [set\_errors()](#set_errors)
    - [reset\_errors()](#reset_errors)
    - [has\_bugs()](#has_bugs)
    - [exit\_if\_has\_bugs()](#exit_if_has_bugs)
    - [usage()](#usage)
    - [exit\_if\_has\_errors()](#exit_if_has_errors)
    - [show\_stack()](#show_stack)
    - [to\_summary()](#to_summary)
    - [now\_us()](#now_us)
  - [\_diagnostics.messages.sh](#_diagnosticsmessagessh)
    - [\_\_message()](#__message)
    - [error()](#error)
    - [exit\_with\_error()](#exit_with_error)
    - [with\_error()](#with_error)
    - [bug()](#bug)
    - [exit\_with\_bug()](#exit_with_bug)
    - [warning()](#warning)
    - [info()](#info)
    - [trace()](#trace)
    - [warning\_var()](#warning_var)
  - [core.args.sh](#coreargssh)
    - [get\_common\_arg()](#get_common_arg)
    - [usage\_if\_requested()](#usage_if_requested)
    - [usage()](#usage-1)
    - [usage\_text()](#usage_text)
    - [assert\_usage\_text\_args()](#assert_usage_text_args)
  - [\_semver.sh](#_semversh)
    - [print\_semver\_regexes()](#print_semver_regexes)
    - [is\_valid\_minver\_settings()](#is_valid_minver_settings)
    - [deconstruct\_semver()](#deconstruct_semver)
    - [compare\_semver()](#compare_semver)
    - [semver\_eq() / semver\_gt() / semver\_gte() / semver\_lt() / semver\_lte()](#semver_eq--semver_gt--semver_gte--semver_lt--semver_lte)
    - [is\_semver\_compatible()](#is_semver_compatible)
    - [is\_semver()](#is_semver)
    - [is\_semver\_tag()](#is_semver_tag)
    - [is\_semver\_prerelease()](#is_semver_prerelease)
    - [is\_semver\_prerelease\_tag()](#is_semver_prerelease_tag)
    - [is\_semver\_release()](#is_semver_release)
    - [is\_semver\_release\_tag()](#is_semver_release_tag)
  - [\_sanitize.sh](#_sanitizesh)
    - [ltrim() / rtrim() / trim()](#ltrim--rtrim--trim)
    - [ltrim\_var() / rtrim\_var() / trim\_var()](#ltrim_var--rtrim_var--trim_var)
    - [is\_safe\_input()](#is_safe_input)
    - [is\_valid\_boolean()](#is_valid_boolean)
    - [is\_valid\_integer()](#is_valid_integer)
    - [is\_valid\_path()](#is_valid_path)
    - [is\_safe\_path()](#is_safe_path)
    - [is\_safe\_existing\_path()](#is_safe_existing_path)
    - [is\_safe\_existing\_directory() / is\_safe\_existing\_file()](#is_safe_existing_directory--is_safe_existing_file)
    - [escape\_ere()](#escape_ere)
  - [\_dump\_vars.sh](#_dump_varssh)
    - [\_write\_title()](#_write_title)
    - [\_write\_line()](#_write_line)
    - [dump\_vars()](#dump_vars)
  - [\_user.sh](#_usersh)
    - [press\_any\_key()](#press_any_key)
    - [confirm()](#confirm)
    - [enter\_value()](#enter_value)
    - [choose()](#choose)
    - [print\_sequence()](#print_sequence)
  - [\_git.sh](#_gitsh)
    - [is\_branch\_name()](#is_branch_name)
    - [is\_valid\_branch\_name()](#is_valid_branch_name)
    - [is\_tag\_name()](#is_tag_name)
    - [is\_valid\_tag\_name()](#is_valid_tag_name)
    - [is\_valid\_commit\_sha()](#is_valid_commit_sha)
    - [is\_inside\_work\_tree()](#is_inside_work_tree)
    - [root\_working\_tree()](#root_working_tree)
    - [should\_fetch\_for\_latest\_stable\_tag()](#should_fetch_for_latest_stable_tag)
    - [ensure\_fresh\_git\_state()](#ensure_fresh_git_state)
    - [get\_latest\_stable\_tag\_hash()](#get_latest_stable_tag_hash)
    - [verify\_after\_latest\_stable\_tag() / verify\_on\_or\_after\_latest\_stable\_tag()](#verify_after_latest_stable_tag--verify_on_or_after_latest_stable_tag)
    - [switch\_or\_create\_branch()](#switch_or_create_branch)
    - [commit\_paths()](#commit_paths)
  - [\_git.gh.sh](#_gitghsh)
    - [is\_gh\_repo\_owner() / is\_gh\_repo\_name() / is\_gh\_repo\_full\_name() / is\_gh\_repo\_description()](#is_gh_repo_owner--is_gh_repo_name--is_gh_repo_full_name--is_gh_repo_description)
    - [is\_valid\_gh\_repo\_owner() / is\_valid\_gh\_repo\_name() / is\_valid\_gh\_repo\_description()](#is_valid_gh_repo_owner--is_valid_gh_repo_name--is_valid_gh_repo_description)
    - [is\_valid\_gh\_visibility()](#is_valid_gh_visibility)
    - [is\_valid\_gh\_runner\_os()](#is_valid_gh_runner_os)
    - [is\_valid\_gh\_reason()](#is_valid_gh_reason)
    - [is\_safe\_gh\_reason()](#is_safe_gh_reason)
    - [is\_valid\_gh\_secret\_name()](#is_valid_gh_secret_name)
    - [gh\_failure()](#gh_failure)
    - [get\_gh\_repo\_property()](#get_gh_repo_property)
    - [open\_pull\_request()](#open_pull_request)
  - [\_git.state.sh](#_gitstatesh)
    - [is\_repo\_state\_initialized()](#is_repo_state_initialized)
    - [initialize\_repo\_state()](#initialize_repo_state)
    - [get\_gh\_repo\_state()](#get_gh_repo_state)
    - [get\_repo\_state()](#get_repo_state)
    - [has\_local\_repo() / has\_remote\_repo() / has\_github\_remote()](#has_local_repo--has_remote_repo--has_github_remote)
    - [read\_repo\_state()](#read_repo_state)
    - [print\_repo\_state()](#print_repo_state)
  - [\_git.vm2.sh](#_gitvm2sh)
    - [get\_devops\_parent()](#get_devops_parent)
    - [\_\_validate\_repo\_root()](#__validate_repo_root)
    - [resolve\_vm2\_repos()](#resolve_vm2_repos)
    - [\_\_search\_repo\_dir()](#__search_repo_dir)
    - [resolve\_repo\_root()](#resolve_repo_root)
    - [get\_vm2\_sot\_path()](#get_vm2_sot_path)
    - [classify\_repo()](#classify_repo)
  - [\_xml.sh](#_xmlsh)
    - [get\_xml\_value()](#get_xml_value)
  - [\_dotnet.constants.sh](#_dotnetconstantssh)
    - [dotnet\_error\_message()](#dotnet_error_message)
  - [\_dotnet.predicates.sh](#_dotnetpredicatessh)
    - [print\_dotnet\_regexes()](#print_dotnet_regexes)
    - [is\_channel\_version()](#is_channel_version)
    - [is\_tfm()](#is_tfm)
    - [is\_release\_version() / is\_runtime\_version()](#is_release_version--is_runtime_version)
    - [is\_sdk\_version()](#is_sdk_version)
    - [is\_valid\_build\_configuration()](#is_valid_build_configuration)
    - [is\_valid\_tfm()](#is_valid_tfm)
    - [is\_valid\_rid()](#is_valid_rid)
    - [is\_preprocessor\_symbol()](#is_preprocessor_symbol)
    - [is\_valid\_preprocessor\_symbol()](#is_valid_preprocessor_symbol)
    - [validate\_preprocessor\_symbols()](#validate_preprocessor_symbols)
    - [is\_valid\_min\_coverage\_pct() / is\_valid\_max\_regression\_pct()](#is_valid_min_coverage_pct--is_valid_max_regression_pct)
    - [is\_minverTagPrefix()](#is_minvertagprefix)
    - [is\_minverPrereleaseId()](#is_minverprereleaseid)
    - [is\_nuget\_server()](#is_nuget_server)
  - [\_dotnet.args.sh](#_dotnetargssh)
    - [get\_common\_dotnet\_arg()](#get_common_dotnet_arg)
    - [sanitize\_common\_dotnet\_args()](#sanitize_common_dotnet_args)
  - [\_dotnet.msbuild.sh](#_dotnetmsbuildsh)
    - [get\_msbuild\_property()](#get_msbuild_property)
    - [get\_msbuild\_properties()](#get_msbuild_properties)
    - [get\_target\_path()](#get_target_path)
    - [get\_artifacts\_path()](#get_artifacts_path)
    - [convert\_dotnet\_args\_to\_msbuild\_args()](#convert_dotnet_args_to_msbuild_args)
    - [extract\_dotnet\_build\_info()](#extract_dotnet_build_info)
    - [display\_dotnet\_build\_summary()](#display_dotnet_build_summary)
  - [\_dotnet.ver.sh](#_dotnetversh)
    - [tfm\_to\_channel\_version()](#tfm_to_channel_version)
    - [get\_repo\_sdk\_version()](#get_repo_sdk_version)
    - [get\_repo\_tfm()](#get_repo_tfm)
    - [get\_sot\_sdk\_version() / get\_sot\_tfm()](#get_sot_sdk_version--get_sot_tfm)
    - [\_\_get\_dotnet\_releases\_index()](#__get_dotnet_releases_index)
    - [get\_active\_channels\_field()](#get_active_channels_field)
    - [get\_dotnet\_installed()](#get_dotnet_installed)
  - [\_dotnet.sh](#_dotnetsh)
    - [update\_nuget\_sources\_with\_github\_vm2()](#update_nuget_sources_with_github_vm2)
    - [dotnet\_clean()](#dotnet_clean)
    - [dotnet\_restore()](#dotnet_restore)
    - [refresh\_repo\_lock\_files()](#refresh_repo_lock_files)
    - [dotnet\_build()](#dotnet_build)
    - [dotnet\_pack()](#dotnet_pack)
    - [list\_solution\_projects()](#list_solution_projects)
    - [expand\_solution\_projects()](#expand_solution_projects)
  - [gh\_core.sh](#gh_coresh)
    - [tee\_stdout() / tee\_stderr() (overrides)](#tee_stdout--tee_stderr-overrides)
    - [tee\_output() (override)](#tee_output-override)
    - [gh\_escape()](#gh_escape)
    - [args\_to\_github\_output()](#args_to_github_output)
  - [Summary](#summary)
    - [Total Functions: 241](#total-functions-241)
    - [Usage Pattern](#usage-pattern)
    - [Key Design Principles](#key-design-principles)

<!-- /TOC -->

This document provides a quick reference to all functions in the bash library, organized by file in the order they are sourced
by `core.sh`.

For detailed information about parameters, return values, and usage examples, refer to the function documentation (shdoc-style
comment blocks) directly above each function in its source file.

---

## _constants.sh

Defines ANSI escape codes, emojis/glyphs, and vm2-wide constants (vm2 repository list, allowed conventional-commit types,
etc.). Contains no functions, only constant declarations.

---

## core.sh

General-purpose functions sourced by every script. Also wires up the `on_exit`/`on_err` traps.

### on_exit()

EXIT trap handler: reports a non-zero, non-explicit exit, restores `$initial_cwd`, and disables trace mode.

### on_err()

ERR trap handler: reports the failing command, its exit code, and a stack trace.

### add_trap()

Appends a command to the current trap of one or more signals, instead of replacing it as a plain `trap` does (e.g.
adds a cleanup step after `on_exit`). The script's exit code is preserved. On EXIT, it inserts the command before
`report_open_scopes`, which stays last.

### execute()

Executes a command, or (in dry-run mode) prints what would have been executed without running it.

### execute_with_retry()

Executes a command, retrying on failure until it succeeds or a maximum attempt count is reached, with a fixed delay between
attempts. A prefix of the real command, written on its own line:

    execute_with_retry --query --classify gh_failure \
        gh api "repos/$repo" --jq .id

`--attempts` (default 3) and `--delay` (default 2 seconds) shape the retry. `--query` marks a read-only command, which runs
in a dry run too; any other command is only printed. `--quiet` discards its stdout. `--classify <function>` classifies a
failure from the exit code, stdout, and stderr: `0` transient (retry), `1` persistent (`$err_tool_error`), or another vm2
code to return, e.g. `$err_not_found` (default: every failure is transient). A failure is not reported as an error: the
caller decides.

### assert_classifier_args()

Validates the arguments of a `--classify` function (exit code, stdout file, stderr file); bug-exits when invalid.

### list_of_files()

Expands a glob pattern (with globstar/nullglob enabled) and returns the matching files as a space-separated list.

### find_files_by_precedence()

Searches a directory for the first of several file name patterns that matches anything (e.g. `*.slnx`, then `*.sln`, then
`*.csproj`) and stores the matching files in the caller's array; skips `.git`, `obj`, `bin`, and `templates`.

---

## core.state.sh

Common state variables (`$ci`, `$ci_system`, `$debugger`, quiet/verbose/dry-run/trace modes, `$noise_sink`, table format)
and the functions that read, set, and save/restore them.

### is_verbose()

Tests whether the script is in verbose mode.

### set_verbose() / unset_verbose()

Enables / disables verbose mode.

### is_quiet()

Tests whether the script is in quiet mode.

### set_quiet() / unset_quiet()

Enables / disables quiet mode (suppresses user prompts).

### is_dry_run()

Tests whether the script is in dry-run mode.

### set_dry_run() / unset_dry_run()

Enables / disables dry-run mode.

### show_noise_sink()

Redirects `$noise_sink` (normally `/dev/null`) to a given file, default `/dev/stderr`, for debugging.

### hide_noise_sink()

Restores `$noise_sink` to `/dev/null`.

### set_trace_enabled()

Enables trace mode: turns on verbose mode, redirects `$noise_sink` to stderr, and enables `set -x`.

### unset_trace_enabled()

Disables trace mode: the inverse of `set_trace_enabled`.

### is_trace_enabled()

Tests whether trace mode (verbose + `$noise_sink` redirected + `set -x`) is currently enabled.

### get_table_format()

Returns (via nameref) the current `dump_vars` table format ("graphical" or "markdown").

### set_table_format()

Sets the `dump_vars` table format to "graphical" or "markdown".

### save_state()

Saves quiet/verbose/dry-run/`$noise_sink`/table-format/tracing state into an associative array, for later `restore_state`. For the
shell options, use `begin_scope`/`end_scope`.

### restore_state()

Restores global flag state previously saved by `save_state`, validating it was saved in the same shell/subshell.

### begin_scope()

Opens a shell-option scope: saves the shopt options in `$scope_shell_options` on the scope stack, recording the caller's
call depth, name, location, and process.

### end_scope()

Closes the innermost shell-option scope and restores the saved options; bug-exits when the innermost open scope was opened
by another function, at another call depth, or in another process (a missing `end_scope` or `begin_scope`).

### report_open_scopes()

Reports a bug for every scope the current process left open, and exits with the bug's code; core.sh registers it on EXIT,
and `add_trap` keeps it the last EXIT command, so the scripts' cleanups still run.

### set_glob_star()

Enables or disables the `globstar` shell option.

### set_null_glob()

Enables or disables the `nullglob` shell option.

---

## _error_codes.sh

Standard error code constants (`$success`, `$err_invalid_arguments`, `$err_tool_error`, etc.) and lookup functions.

### error_message()

Looks up an error code and prints `"<code>: <message>"`. Exits the process directly (not via `bug`) to avoid recursion.

### error_name()

Looks up an error code and prints its symbolic name (e.g. `$err_not_found`). Exits the process directly, for the same reason as
`error_message`.

### http_status_to_error_code()

Translates an HTTP status code into a vm2 code through a small table: `0` for a transient status (`425`, `429`, `500`,
`502`-`504`), `$err_tool_unauthenticated` (`401`), `$err_access_denied` (`403`), `$err_not_found` (`404`); any other
status is `$err_tool_error`. The mechanism under the `--classify` functions of `execute_with_retry()`.

---

## _predicates.sh

Pure boolean tests (`is_*`) for variable existence and type, numeric formats, OS detection, and paths.

### is_case_sensitive()

Tests whether shell pattern matching is currently case-sensitive.

### set_case_insensitive() / set_case_sensitive()

Sets the shell's `nocasematch` option off/on.

### is_variable_name()

Tests if a string is a syntactically valid variable name.

### is_variable()

Tests if a variable is defined and is not a nameref. A nameref without a target (`declare -n x`) counts as a variable.

### is_nameref()

Tests if a variable is a nameref (`declare -n`) with a target, with `[[ -R ]]`.

### is_mutable()

Tests if a variable is defined, writable, and not a nameref: the check for an output argument, so that a readonly target
is a bug report at the call site, not a "readonly variable" failure inside the function.

### is_indexed_array() / is_associative_array() / is_array()

Test if a variable is defined, is not a nameref, and is an indexed array / an associative array / either kind of array.

### is_empty_array()

Tests if an array (indexed or associative) has zero elements.

### is_function()

Tests if a function is defined.

### __test_with_regex()

Internal helper: tests if a string matches a given regular expression.

### is_boolean()

Tests if a string is `true` or `false`.

### is_natural()

Tests if a string is a natural number (1, 2, 3, ...).

### is_non_negative()

Tests if a string is a non-negative integer (0, 1, 2, ...).

### is_exit_code()

Tests if a string is a valid exit code (0-255).

### is_positive()

Tests if a string is a positive integer, optional leading `+`.

### is_non_positive()

Tests if a string is a non-positive integer (0, -1, -2, ...).

### is_negative()

Tests if a string is a negative integer.

### is_integer()

Tests if a string is an integer, optional leading sign.

### is_decimal()

Tests if a string is a decimal number (integer or floating-point).

### is_base64()

Tests if a string is validly Base64-encoded.

### is_in()

Tests if the first argument equals any of the subsequent arguments.

### is_in_i()

Tests if the first argument equals one of the following arguments, case-insensitively.

### is_windows()

Detects if the current OS is Windows (Windows_NT, MINGW, or MSYS).

### is_filename()

Tests if a string is a valid, simple filename (non-empty, no slashes, not `.`/`..`).

### is_path()

Tests if a string is a syntactically valid path: non-empty and passing `pathchk`.

### is_secret()

Tests if a string is non-empty and free of control characters.

### is_percentage()

Tests if a string is an integer between 0 and 100.

---

## _predicates.tools.sh

Tool presence checks: whether a tool is on `$PATH` and, for `git`, `gh`, `jq`, and `yq`, whether it is the right
version (and, for `gh`, authenticated). The `is_<tool>_present` results are cached, so the errors are reported once.

### is_tool_present()

Tests if a named tool is available on `$PATH`.

### verify_git() / verify_gh() / verify_jq() / verify_yq()

Test if `git` / `gh` / `jq` / `yq` is on `$PATH` and is the required version (`gh`: also authenticated; `yq`: Mike
Farah's). Report what is missing, with an install or upgrade hint, the first time only; the result is cached.

### verify_check_jsonschema()

Tests if `check-jsonschema` is on `$PATH`; warns the first time when it is not. The result is cached.

### verify_dotnet()

Tests if `dotnet` is on `$PATH` and an SDK that the current directory's `global.json` accepts is installed. Not
cached: the answer depends on the current directory.

---

## _predicates.json.sh

JSON checks and normalization, via `jq` and (optionally) `check-jsonschema`.

### is_json()

Tests if a string is valid JSON, via `jq`.

### is_json_file()

Tests if the file at a given path contains valid JSON.

### is_valid_json_with_schema()

Validates a JSON file against a JSON Schema file via `check-jsonschema`, if installed (warns and skips otherwise).

### validate_json_array()

Validates and normalizes a JSON array of strings (or a single string) into a deduplicated, trimmed JSON array, optionally
validating each item with a caller-supplied function.

---

## _diagnostics.sh

The output streams (`tee_*`, `to_summary`), the global error/bug counters, the `exit_if_has_errors`/`exit_if_has_bugs`
gates, and the `usage` placeholder. The logging functions themselves are in
[`_diagnostics.messages.sh`](#_diagnosticsmessagessh).

### tee_stdout() / tee_stderr() / tee_output()

Read lines from stdin and echo them to stdout / stderr / stdout, respectively — overridable abstractions (`gh_core.sh` overrides
them to also write to GitHub Actions step summary/output files).

### has_errors()

Tests whether the global error counter has recorded any errors.

### get_errors()

Prints the current value of the global error counter.

### get_last_error()

Stores the most recent error code recorded by `error` in the named variable.

### set_errors()

Sets the global error counter to a specific value.

### reset_errors()

Resets the global error counter to zero.

### has_bugs()

Tests if any bugs were recorded (by `bug`).

### exit_if_has_bugs()

Exits the script (via `exit_with_error`) if any bugs were recorded by this function's own call depth or deeper; defers to an
ancestor's still-open validation block otherwise.

### usage()

Forward-declaration placeholder for `usage()`, meant to be overridden by sourcing `core.args.sh`; always bug-exits if not
overridden.

### exit_if_has_errors()

Exits the script (via `usage`, or directly) if any errors were recorded.

### show_stack()

Prints the current call stack, one line per frame.

### to_summary()

Logs one or more lines under a `## Summary` markdown heading, via `$__summary_output` (glow, if available and not in CI;
otherwise `tee_stdout`).

### now_us()

Prints the current time in microseconds since the epoch (from `$EPOCHREALTIME`; Bash 5.0+), for measuring elapsed time.

---

## _diagnostics.messages.sh

The logging functions (`error`, `with_error`, `bug`, `warning`, `info`, `trace`), and their `exit_*` forms are all built on the
internal `__message`.

### __message()

Internal helper that formats and prints one or more message lines with a severity prefix, optional error-code translation, and
an optional stack dump. Used by `error`/`warning`/`info`/`trace`/`bug`.

### error()

Logs an error message to stderr and increments the global error counter.

### exit_with_error()

Logs an error message and exits immediately with the last recorded error code (or `$failure`).

### with_error()

Records a vm2 error code in the caller's variable and reports the failure with `error`, adding the failed command's exit
status; always returns `$success`. Used as `cmd || with_error rc "$err_…" "…"` in a chain of `((rc!=success)) ||`-guarded
steps.

### bug()

Logs a bug message (caller-contract violation) to stderr and increments the global bug counter.

### exit_with_bug()

Logs a bug message (like `bug`) and exits immediately with the recorded error code (or `$err_has_bugs`).

### warning()

Logs a warning message to stderr.

### info()

Logs an informational message to stdout.

### trace()

Logs a trace message to stderr, only when verbose mode is enabled.

### warning_var()

Displays a warning about a variable's value and sets that variable to a given default.

---

## core.args.sh

Common command-line argument parsing (`--verbose`, `--quiet`, `--trace`, `--dry-run`, `--graphical`, `--markdown`,
`--help`/`-h`/`-?`) and the default `usage`/`usage_text` implementation.

### get_common_arg()

Processes one common command-line argument/switch; returns `$negative` if the argument is not one of the common ones.

### usage_if_requested()

Exits (via `usage`) if a usage request was previously recorded by `get_common_arg`.

### usage()

Displays an optional error message, the usage text, and exits. Overrides the forward-declaration in `_diagnostics.sh`.

### usage_text()

Default placeholder usage text; meant to be overridden by each top-level script.

### assert_usage_text_args()

Verifies the arguments of the function `usage_text()` usually defined in the `*.usage.sh` file of every top-level script.

---

## _semver.sh

Semantic Versioning (SemVer 2.0.0) and MinVer tag regular expressions, comparison, and validation functions.

### print_semver_regexes()

Dumps the SemVer/MinVer regex constants to stdout, grouped by category, via `dump_vars`.

### is_valid_minver_settings()

Validates a MinVer tag prefix and (optionally) a MinVer prerelease identifier template against their regular expressions.

### deconstruct_semver()

Writes the components of a SemVer 2.0.0 string to the caller's variables, through namerefs: the major component, then
optionally the minor, patch, prerelease, and build components, in that order. The prerelease and build components come
without their leading `-`/`+` separator, and are empty when the version has none. Runs in the current shell, with no
subshell per call. An invalid version, or an output variable that is undefined or readonly, is a bug.

### compare_semver()

Compares two semantic versions per SemVer 2.0.0, returning `$rc_equal`/`$rc_greater_than`/`$rc_less_than`.

### semver_eq() / semver_gt() / semver_gte() / semver_lt() / semver_lte()

Boolean comparison wrappers around `compare_semver`.

### is_semver_compatible()

Tests whether a candidate version is compatible with a base version: the caret range `^<base>` of npm and Cargo. The
candidate is not lower than the base and keeps its leftmost non-zero component (`^1.2.3` := `>=1.2.3 <2.0.0`, `^0.2.3`
:= `>=0.2.3 <0.3.0`, `^0.0.3` := `>=0.0.3 <0.0.4`). An invalid version is a bug.

### is_semver()

Tests if a string is a valid SemVer 2.0.0 version.

### is_semver_tag()

Tests if a string is a valid semver tag (with the configured MinVer prefix).

### is_semver_prerelease()

Tests if a string is a valid semver prerelease version.

### is_semver_prerelease_tag()

Tests if a string is a valid semver prerelease tag (with the configured MinVer prefix).

### is_semver_release()

Tests if a string is a valid semver release version (no prerelease identifier).

### is_semver_release_tag()

Tests if a string is a valid semver release tag (with the configured MinVer prefix, no prerelease).

---

## _sanitize.sh

Input trimming, and the validation functions (`is_valid_*`, `is_safe_*`) for the general-purpose subjects: input,
booleans, integers, paths, the runner OS, the free-text reason, and secrets.

### ltrim() / rtrim() / trim()

Trim leading / trailing / both leading-and-trailing whitespace from a string, printed to stdout.

### ltrim_var() / rtrim_var() / trim_var()

In-place variants of the above, operating on a referenced variable.

### is_safe_input()

Tests that a string contains no shell-metacharacters that could enable command injection.

### is_valid_boolean()

Validates that a string is `true` or `false`.

### is_valid_integer()

Validates that a string is an integer.

### is_valid_path()

Validates that a string is a syntactically valid path, via `is_path`. The path does not have to exist.

### is_safe_path()

Validates that a string is a valid path (`is_valid_path`) and is safe: relative, no traversal sequences, no dangerous
characters. An empty string is not a valid path.

### is_safe_existing_path()

Combines `is_safe_path` with an existence check.

### is_safe_existing_directory() / is_safe_existing_file()

Combine `is_safe_existing_path` with a directory / non-empty-file type check.

### escape_ere()

Escapes a string's special characters for safe use in an extended regular expression (ERE).

---

## _dump_vars.sh

Formats and prints variable names/values as a graphical or markdown table.

### _write_title()

Internal helper: writes a header title line in the current table format.

### _write_line()

Internal helper: writes a "name: value" line, handling scalars, arrays, associative arrays, functions, and unbound/invalid names.

### dump_vars()

If verbose (or `--force`), dumps a table of named variables with optional headers, secrets masking, and blank/dividing lines;
optionally prompts "press any key" afterward.

---

## _user.sh

User interaction primitives: prompts, confirmations, and choices.

### press_any_key()

Displays a prompt and waits for a keypress, unless in quiet mode.

### confirm()

Asks the user a yes/no question, defaulting (and skipping the prompt) in quiet mode.

### enter_value()

Prompts the user to enter a value, with support for a default, secret masking, and a validation function; in quiet mode,
stores the default without prompting.

### choose()

Displays a numbered list of options and asks the user to pick one, defaulting to the first in quiet mode.

### print_sequence()

Prints a sequence of values with a customizable quote character, separator, and enclosing parentheses.

---

## _git.sh

Plain Git: branch, tag, and commit-SHA name validation, the working tree, and latest-stable-tag helpers. Knows nothing
about GitHub (see `_git.gh.sh`).

### is_branch_name()

Tests if a string is a valid Git branch name (with or without `refs/heads/`), via `git check-ref-format`.

### is_valid_branch_name()

Validates a Git branch name, via `is_branch_name`.

### is_tag_name()

Tests if a string is a valid Git tag name (with or without `refs/tags/`), via `git check-ref-format`; also rejects a
leading `-`, which `git tag` refuses.

### is_valid_tag_name()

Validates a Git tag name, like `is_tag_name`, and reports an error when it is invalid.

### is_valid_commit_sha()

Validates that a string has the format of a commit SHA or an abbreviation of one (4 to 64 hexadecimal digits), and reports an
error when it does not; it does not check that the commit exists.

### is_inside_work_tree()

Tests if a directory is inside a Git working tree.

### root_working_tree()

Resolves the root directory of the Git working tree containing a given directory.

### should_fetch_for_latest_stable_tag()

Tests whether local Git metadata looks stale enough to justify a fetch before evaluating latest-stable-tag predicates.

### ensure_fresh_git_state()

Fetches from the remote if `should_fetch_for_latest_stable_tag` recommends it.

### get_latest_stable_tag_hash()

Gets the commit hash of the latest stable tag in a repository.

### verify_after_latest_stable_tag() / verify_on_or_after_latest_stable_tag()

Verifies that the current commit is strictly after / on-or-after the latest stable tag.

### switch_or_create_branch()

Switches a repository to a branch: the existing local one, else the one on `origin` (tracking it), else a new one from `HEAD`.

### commit_paths()

Commits the given paths or patterns of a repository, skipping the ones that match no change. Returns `$negative` when there is
nothing to commit.

---

## _git.gh.sh

GitHub: repository naming rules, the validators of GitHub inputs, repository properties from the GitHub API, and the
transient-failure predicate for `gh`.

### is_gh_repo_owner() / is_gh_repo_name() / is_gh_repo_full_name() / is_gh_repo_description()

Test a GitHub repository owner / name / full name (`<owner>/<name>`) / description against GitHub's rules.

### is_valid_gh_repo_owner() / is_valid_gh_repo_name() / is_valid_gh_repo_description()

Validate a GitHub repository owner / name / description, and report what is wrong with `error`. Return
`$err_argument_value`, or `$err_invalid_repo_name` for the name.

### is_valid_gh_visibility()

Validates that a string is one of `$repo_visibilities` (case-sensitive). Callers lowercase a value typed by a person first.

### is_valid_gh_runner_os()

Validates that a string is one of `$gh_runners_os_in_use`, the GitHub Actions runner labels in use.

### is_valid_gh_reason()

Validates the length of a free-text "reason" input (at most 200 characters).

### is_safe_gh_reason()

Validates a free-text "reason" input for length (`is_valid_gh_reason`) and shell-safety.

### is_valid_gh_secret_name()

Validates a GitHub secret name: letters, digits, and underscores only, not starting with a digit or with `GITHUB_`
(in any case).

### gh_failure()

The `--classify` function of `execute_with_retry()` for every `gh` command, `gh api` included: the HTTP status (from a
`gh api` JSON error body, or an `HTTP <status>` in the message) decides through `http_status_to_error_code()`; failing
that, the message (a rate limit, a timeout, the connection, the network, ...) marks a transient failure.

### get_gh_repo_property()

Prints the value of one property of a GitHub repository (e.g. `default_branch`), from the GitHub API.

### open_pull_request()

Opens a pull request for an already pushed branch, or finds the one that is open for it, and returns its URL in a nameref.
Requests no review.

---

## _git.state.sh

The repository state: an associative array that collects what the local Git working tree and the GitHub repository
report about a repository (URL, owner, name, ID, default branch, etc.), and the predicates and readers over it.

### is_repo_state_initialized()

Tests if a repo-state associative array contains every predefined key.

### initialize_repo_state()

Initializes a repo-state associative array: every predefined key, with an empty value.

### get_gh_repo_state()

Fills an initialized repo state with a repository's owner, name, full name, ID, and default branch, from the GitHub API.

### get_repo_state()

Retrieves the repository state for a directory: the working-tree root and the `origin` URL from Git, the owner and name
parsed from a GitHub URL, and optionally the GitHub fields, cross-checked against the full name GitHub reports. Starts
from an empty state, so a reused array keeps nothing from a previous call.

### has_local_repo() / has_remote_repo() / has_github_remote()

Test if a repo-state array has a local Git repo / a remote URL / a remote GitHub repo (repo ID) recorded.

### read_repo_state()

Deserializes a repo state from `key=value` lines on stdin.

### print_repo_state()

Prints a repo state to stdout, one line per predefined key.

---

## _git.vm2.sh

vm2-specific repository resolution: locating `$VM2_REPOS` and individual vm2 repositories.

### get_devops_parent()

Returns (and caches) the parent directory of the vm2.DevOps repository.

### __validate_repo_root()

Internal helper: validates that a named/pathed repository exists, is a Git root with CI configuration, is on the expected branch,
and is at or ahead of its latest stable tag.

### resolve_vm2_repos()

Resolves `$VM2_REPOS` (CLI arg > `$VM2_REPOS` env > vm2.DevOps's own parent > hardcoded default), validating vm2.DevOps and
vm2.Templates under it.

### __search_repo_dir()

Internal helper used by `resolve_repo_root`: searches for a directory by name/relative path under a parent, skipping noise
directories (`.git`, `node_modules`, `bin`, `obj`, etc.).

### resolve_repo_root()

Finds the root of a Git repository (or nearest ancestor with CI configuration) by searching under `$vm2_repos`, falling back to
`$HOME`.

### get_vm2_sot_path()

Resolves the path to the Source-of-Truth shared-content directory inside vm2.Templates.

### classify_repo()

Decides how a repository may be changed, after a fetch: `publish` (clean, on `main`, identical to `origin/main`), `inplace`
(clean, but on another branch or not in sync), or `skip` (uncommitted changes), with a human-readable reason.

---

## _xml.sh

Generic XML value reading via `yq`'s XML support. Knows nothing about dotnet, MSBuild, or any other specific XML dialect.

### get_xml_value()

Reads a single element or attribute value out of an XML file by yq path expression (e.g. `.Project.PropertyGroup.IncludeSymbols`,
or `.Project.ItemGroup.PackageReference.+@Version` for an attribute). A literal, single-file read -- does not resolve inherited
values (e.g. from a project's `Directory.Build.props`) the way `get_msbuild_property()` does.

---

## _dotnet.constants.sh

The `dotnet` exit codes with their messages and names, and the keys of the build, build-result, version, and package information
arrays.

### dotnet_error_message()

Prints `Dotnet <name> (<code>): <message>` for a `dotnet` process exit code, falling back to the unknown-code message. `error`'s
`--dotnet-error-code`/`-dc` option uses it.

---

## _dotnet.predicates.sh

Validation of the `dotnet`-related inputs: build configuration, Target Framework Moniker (TFM), Runtime Identifier (RID),
preprocessor symbols, coverage and regression percentages, MinVer tag prefix and prerelease identifier, and NuGet server.

### print_dotnet_regexes()

Dumps the .NET regular-expression constants (channel, TFM, release, runtime, SDK) to `stdout`, via `dump_vars`.

### is_channel_version()

Tests if a string is a .NET channel version (`10.0`).

### is_tfm()

Tests if a string is a Target Framework Moniker (TFM) by its syntax (`net10.0`); `is_valid_tfm` also checks that it is in use.

### is_release_version() / is_runtime_version()

Test if a string is a .NET release or runtime version (`10.0.15`).

### is_sdk_version()

Tests if a string is a .NET SDK version (`10.0.404`): `major.minor.` and a three-digit patch, whose first digit is the
feature band (`4`) and the last two are the patch within the band (`04`). The capture groups are indexed by `$sdk_ver_major`,
`$sdk_ver_minor`, `$sdk_ver_patch`, `$sdk_ver_feature_band`, and `$sdk_ver_feature_band_patch`.

### is_valid_build_configuration()

Validates that a string is one of `$configurations_in_use` (case-sensitive).

### is_valid_tfm()

Validates that a string is one of `$tfms_in_use`, the Target Framework Monikers (TFM) in use (empty included).

### is_valid_rid()

Validates that a string is one of `$rids_in_use`, the Runtime Identifiers (RID) in use (empty included).

### is_preprocessor_symbol()

Tests if a string is a C# preprocessor symbol: a letter or `_`, then letters, digits, and `_`.

### is_valid_preprocessor_symbol()

Validates a C# preprocessor symbol, via `is_preprocessor_symbol`.

### validate_preprocessor_symbols()

Validates and reformats a space/comma/colon/semicolon-separated preprocessor-symbol list into a semicolon-separated list,
in place.

### is_valid_min_coverage_pct() / is_valid_max_regression_pct()

Validate a minimum-coverage / maximum-regression percentage input, via `is_percentage`.

### is_minverTagPrefix()

Tests if a string is a valid MinVer Git tag prefix.

### is_minverPrereleaseId()

Tests if a string is a valid MinVer prerelease identifier.

### is_nuget_server()

Tests if a string is `nuget`, `github`, or a valid http(s) URL.

---

## _dotnet.args.sh

Common dotnet-CLI argument variables (`$configuration`, `$framework`, `$runtime`, `$artifacts`, MinVer settings, NuGet
credentials) and their parsing/sanitization.

### get_common_dotnet_arg()

Processes one common dotnet-related command-line option and its value.

### sanitize_common_dotnet_args()

Validates and freezes (via `readonly`) the common dotnet arguments after parsing; resolves `$artifacts` to a concrete path.

---

## _dotnet.msbuild.sh

MSBuild property helpers, conversion of `dotnet` arguments to `dotnet msbuild` arguments, and extraction and display of build
information.

### get_msbuild_property()

Gets the value of a single MSBuild property for a project, via `dotnet msbuild -getProperty`, without building.

### get_msbuild_properties()

Gets the values of two or more MSBuild properties in one call (JSON-shaped result).

### get_target_path()

Gets the full path to the assembly that was/would be produced by `dotnet build` (wraps `get_msbuild_property` for `TargetPath`).

### get_artifacts_path()

Gets the full path to the `ArtifactsPath` directory for a project or solution.

### convert_dotnet_args_to_msbuild_args()

Converts `dotnet <command>` arguments (e.g. `--configuration Release`) to the equivalent `dotnet msbuild` arguments/properties.

### extract_dotnet_build_info()

Parses the output of a `dotnet build` command from stdin and populates an associative array with build/version/result information.

### display_dotnet_build_summary()

Displays a formatted summary table (via `dump_vars`) of build information previously extracted by `extract_dotnet_build_info`.

---

## _dotnet.ver.sh

The .NET versions: the SDK and the channel of a repository and of the SoT, the active channels in Microsoft's release index
(`$dotnet_releases_index_url`), and the SDKs and runtimes installed locally. A *channel* is `major.minor` (`10.0`), the unit
Microsoft releases and supports, and the `channel-version` of the release index. The functions cache their results for the
rest of the process.

### tfm_to_channel_version()

Converts a TFM (`net10.0`) into its channel version (`10.0`), in a variable.

### get_repo_sdk_version()

Reads the exact SDK version (`10.0.404`) from a repository's `global.json` (`.sdk.version`) into a variable.

### get_repo_tfm()

Reads the `<TargetFramework>` (`net10.0`) from a repository's `Directory.Build.props`, in any `<PropertyGroup>`, into a
variable. Use `tfm_to_channel_version` for its channel.

### get_sot_sdk_version() / get_sot_tfm()

The same, for the SoT shared content (`vm2.Templates/templates/AddNewPackage/content`), read once and cached.

### __get_dotnet_releases_index()

Downloads the .NET release index once per process, and returns its `releases-index` array (all channels) as JSON.
Internal: use `get_active_channels_field`.

### get_active_channels_field()

Returns one field (`$dotnet_releases_index_fields`) of every active channel (`support-phase` is `active`) in an indexed
array, in the order of the index, newest channel first: e.g. `channel-version` (`11.0 10.0`) or `latest-sdk`
(`11.0.100 10.0.404`). An optional field and value select the channels: `latest-sdk` with `channel-version` `10.0` returns
only `10.0.404`. No active channel, or no match, returns an empty array.

### get_dotnet_installed()

Returns the installed `sdk` or `runtime` versions (from `dotnet --list-sdks` / `--list-runtimes`) in an indexed array,
newest first.

---

## _dotnet.sh

.NET build/restore/pack/clean orchestration and solution helpers.

### update_nuget_sources_with_github_vm2()

Updates the `github.vm2` NuGet source with credentials (CLI args, or `$GH_ACTOR`/`$GH_TOKEN` in CI).

### dotnet_clean()

Cleans a .NET project or solution using the common dotnet arguments.

### dotnet_restore()

Restores a .NET project's dependencies (`--locked-mode`) using the common dotnet arguments.

### refresh_repo_lock_files()

Regenerates every `packages.lock.json` in a repository (`dotnet restore --force-evaluate` on each project), running from the
repository's directory, so that its own `global.json` selects the SDK.

### dotnet_build()

Builds a .NET project or solution (no restore) and captures build output information.

### dotnet_pack()

Packs an already-built .NET project (`--no-build`), resolving `Configuration` from the project if not pinned, and returns the
produced package/symbols paths.

### list_solution_projects()

Lists the constituent project paths of a solution file, via `dotnet sln list`.

### expand_solution_projects()

Expands any solution-file entries in a JSON array of project/solution paths into their constituent project paths.

---

## gh_core.sh

GitHub Actions environment integration. Sources `core.sh` and overrides its `tee_*` functions to also write to the step-summary/
output files.

### tee_stdout() / tee_stderr() (overrides)

Send input to stdout/stderr, and (when `$ci_system` is `github`) also append to `$GITHUB_STEP_SUMMARY`.

### tee_output() (override)

Sends input to stdout, and (when `$ci_system` is `github`) also appends to `$GITHUB_OUTPUT`.

### gh_escape()

Escapes a value for safe inclusion in a GitHub Actions workflow command (`::notice::`, etc.), per GitHub's own `%`/CR/LF
escaping rules.

### args_to_github_output()

Outputs a `key=value` pair (kebab-case key) for each named variable to `$GITHUB_OUTPUT`, via `tee_output`.

---

---

## Summary

### Total Functions: 241

| File                     | Functions |
|--------------------------|----------:|
| core.sh                  |         8 |
| core.state.sh            |        23 |
| _error_codes.sh          |         3 |
| _predicates.sh           |        30 |
| _predicates.tools.sh     |         7 |
| _predicates.json.sh      |         4 |
| _diagnostics.sh          |        15 |
| _diagnostics.messages.sh |        10 |
| core.args.sh             |         5 |
| _semver.sh               |        19 |
| _sanitize.sh             |        15 |
| _dump_vars.sh            |         3 |
| _user.sh                 |         5 |
| _git.sh                  |        14 |
| _git.gh.sh               |        15 |
| _git.state.sh            |         9 |
| _git.vm2.sh              |         7 |
| _xml.sh                  |         1 |
| _dotnet.constants.sh     |         1 |
| _dotnet.predicates.sh    |        17 |
| _dotnet.args.sh          |         2 |
| _dotnet.msbuild.sh       |         7 |
| _dotnet.ver.sh           |         8 |
| _dotnet.sh               |         8 |
| gh_core.sh               |         5 |

Counts include internal (`__`-prefixed) helper functions that are not part of the public library surface but are still documented
in their source files. The `gh_core.sh` overrides of `tee_stdout`/`tee_stderr`/`tee_output` and the `core.args.sh` override of
`usage` are counted in both files.

### Usage Pattern

1. Source `core.sh` in your scripts to get all base functionality (it sources every other component file in turn).
2. Source `gh_core.sh` instead of `core.sh` when the script runs in GitHub Actions, to get step-summary/output integration.
3. Individual component files (`_predicates.sh`, `_sanitize.sh`, etc.) can be sourced directly if only a narrow slice of
   functionality is needed.

### Key Design Principles

- Functions read from stdin and write to stdout/stderr where appropriate, for pipeline composition (`tee_stdout`, `tee_stderr`,
  `tee_output`, `to_summary`, `error`, `warning`, `info`, `trace`).
- Global state is saved/restored cooperatively via `save_state`/`restore_state`, never mutated ad hoc.
- Predicate functions (`is_*`, `has_*`) return `$positive`/`$negative` (0/1) and report nothing; they answer a yes/no question,
  and "no" is a legitimate answer, not a failure.
- Validation functions (`is_valid_*`, `is_safe_*`, `validate_*`) report what is wrong with `error`, and return `$success` or a
  specific named error code (`$err_argument_value`, etc.). `validate_*` also canonicalizes its subject in place.
- Caller-contract violations (`bug`) hard-exit via `exit_if_has_bugs`; runtime/environmental failures (`error`) accumulate and
  are surfaced via `exit_if_has_errors` at the top-level script only.
