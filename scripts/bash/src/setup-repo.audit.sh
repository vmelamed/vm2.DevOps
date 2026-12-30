# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This script is intended to be sourced, not executed directly.

declare -x script_name
declare -x lib_dir

# vm2 core lib exit codes
declare -x success
declare -x failure
declare -x err_invalid_arguments
declare -x err_argument_value
declare -x err_argument_type
declare -x err_invalid_nameref
declare -x err_tool_error

# vm2 core lib constants
declare -x error_em
declare -x ok_em
declare -x check_em
declare -x question_em
declare -x info_em
declare -x warn_em
declare -x not_eq_em

declare -x vm2_repositories
declare -x secret_str
declare -x secret_placeholder

# vm2 core lib variables
declare -x noise_sink

# this scripts
declare -x repo_path
declare -x repo_name
declare -x repo
declare -x default_branch
declare -x required_checks

declare -x default_repo_settings
declare -x default_repo_settings_order
declare -x default_repo_permissions
declare -x default_dependabot_alerts
declare -x default_dependabot_security_updates
declare -x default_ruleset
declare -x default_ruleset_order

declare -x gh_apps_with_vars
declare -x gh_apps_with_secrets
declare -x default_local_git_settings
declare -x default_local_git_settings_order

declare -x branch_protection_rs_name

# this script constants for operating gh
declare -x path_repo
declare -x path_permissions
declare -x path_vars
declare -x path_branch_protection_ruleset

declare -x jq_entries
declare -x jq_secrets
declare -x jq_vars
declare -x jq_ruleset_id
declare -x jq_ruleset_rules
declare -x jq_status_checks

# local constants
declare -xr missing_state='<none>'
declare -xr present_state=$secret_str
declare -xr undefined_default='<undefined>'

declare -r key_matches="matches"
declare -r key_diffs="diffs"
declare -r key_missing="missing"
declare -r key_unknowns="unknowns"

#-----------------------------------------------------------------------------------------------
# @description Fetches the current settings from the GitHub API and compares them to the
# expected settings, reporting matches, differences, and missing values (errors) to stdout in
# a formatted list.
#
# For each key, the expected value is looked up in the `expected` associative array. If the
# expected value is the secret placeholder (`$secret_placeholder`), the comparison degrades to
# presence-only: the actual value is reported as either present or missing, never compared for
# equality (this is how secrets, whose real values this script never reads back, are audited).
# Otherwise the actual and expected values are compared for equality.
#
# Notes:
#   - Will exit the script if an invalid argument(s) is/are provided with exit codes
#
# @arg $1 string GitHub API endpoint path to fetch the settings from, e.g. `repos/$repo` or
#   `repos/$repo/actions/permissions/workflow`.
# @arg $2 string jq query used to transform the JSON response into `key=value` lines.
# @arg $3 bool when `true`, in the associative array argument $5, changes the displayed keys
#   to sentence-capitalized, space-separated instead of underscores, e.g.,
#   `allow_squash_merge` => `Allow squash merge` (for UI readability).
# @arg $4 boolean when `true`, indicates that the unknown or obsolete values should be
#   included in the comparison.
# @arg $5 nameref to an associative array variable containing the expected key-value pairs,
#   e.g., `default_repo_settings` or `default_repo_permissions`.
# @arg $6 nameref to an associative array variable to store the summary results in, keyed by:
#   $key_matches   - number of exact matches
#   $key_diffs     - number of differences
#   $key_missing   - number of errors (e.g., missing settings)
#   $key_unknowns  - number of unknown or obsolete values (strings or vars)
# @arg $7 nameref - the name of an indexed array variable containing the display order of the setting keys (optional, default:
#   sort alphabetically).
#
# @exitcode success=0: (including the case where `expected` is empty and the function returns immediately).
# @exitcode err_tool_error=66: Fetching settings from the GitHub API endpoint failed.
#
# @stdout One formatted line per compared key, prefixed with an emoji marker (match/present, difference, or
#   missing).
#-----------------------------------------------------------------------------------------------
function compare_settings()
{
    local -i _rc="$success"

    (( $# == 6 || $# == 7 ))                                                                    || bug "$err_invalid_arguments" "${FUNCNAME[0]}() requires 6 or 7 arguments (provided $#):" \
                                                                                                                                "  - the GitHub API endpoint path to fetch settings from" \
                                                                                                                                "  - jq transform JSON -> key=value lines" \
                                                                                                                                "  - display-format flag: if true, change expected-values array's keys to sentence-capitalized" \
                                                                                                                                "  - unknown-or-obsolete flag: if true, include unknown or obsolete values in the comparison" \
                                                                                                                                "  - name of an associative array variable to store the expected key-values" \
                                                                                                                                "  - name of an indexed array variable to store the summary results: [matches], [diffs], [errors], and [unknowns]" \
                                                                                                                                "  - optional name of an indexed array with the display order of the keys."
    [[ ! -v 1 || -n "$1" ]]                                                                     || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 1, the GitHub API path, to be non-empty (provided '${1-<missing>}'); for example, 'repos/\$repo'."
    [[ ! -v 2 || -n "$2" ]]                                                                     || bug "$err_argument_value" "${FUNCNAME[0]}() requires argument 2, the jq transformation query, to be non-empty (provided '${2-<missing>}')."
    [[ ! -v 3 ]] || is_boolean "$3"                                                             || bug "$err_argument_type" "${FUNCNAME[0]}() requires argument 3, the display-key formatting flag, to be 'true' or 'false' (provided '${3-<missing>}')."
    [[ ! -v 4 ]] || is_boolean "$4"                                                             || bug "$err_argument_type" "${FUNCNAME[0]}() requires argument 4, the display unknown key flag, to be 'true' or 'false' (provided '${4-<missing>}')."
    [[ ! -v 5 ]] || is_associative_array "$5"                                                   || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 5 to name an associative array that holds the expected key-value pairs (provided '${5-<missing>}')."
    [[ ! -v 6 ]] || { is_associative_array "$6" && is_mutable "$6"; }                           || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires argument 6 to name a writable associative array for the summary results: [matches], [diffs], [errors], and [unknowns] (provided '${6-<missing>}')."
    [[ ! -v 7 || -z "${7:-}" ]] || is_indexed_array "$7"                                        || bug "$err_invalid_nameref" "${FUNCNAME[0]}() requires optional argument 7 to name an indexed array that holds the display order (provided '${7-<missing>}')."
                                                                                                exit_if_has_bugs

    local -n __expected_key_values="$5"

    (( ${#__expected_key_values[@]} > 0 ))                                                      || return "$success"

    local _gh_endpoint="$1"
    local _jq_transform=$2
    local _modify_keys="$3"
    local _show_unknowns="$4"
    local -n __results="$6"
    local -a _keys

    if [[ -n "${7:-}" ]]; then
        # use the keys in the provided display order
        local -n __keys_in_order="$7"
        _keys=("${__keys_in_order[@]}")
        # make sure that all expected keys are included in the display order
        for _var in "${!__expected_key_values[@]}"; do
            is_in "$_var" "${_keys[@]}" || {
                                                warning "The variable '$_var' is not listed in the display order. Appending it at the end of the array."
                                                _keys+=("$_var")
                                           }
        done
    else
        # otherwise put the keys in the array in sorted order
        readarray -t _keys < <(printf '%s\n' "${!__expected_key_values[@]}" | sort)
    fi

    # query the GitHub API and transform the JSON response into key=value pairs using the provided jq query, then...
    local _key_values

    _key_values=$(execute_with_retry --query --classify gh_failure \
                    gh api --paginate "$_gh_endpoint" --jq "$_jq_transform" 2>"$noise_sink")    ||  {
                                                                                                        with_error _rc $? "Failed to get the data from the GitHub endpoint '$_gh_endpoint'."
                                                                                                        return "$_rc"
                                                                                                    }
    # read the key=value pairs into $actual_key_values
    local -A _known_key_values=()
    local -A _unknown_key_values=()

    local _key='' _value=''
    [[ -n $_key_values ]] &&
    while IFS='=' read -r _key _value; do
        [[ -v __expected_key_values[$_key] ]] &&
            _known_key_values["$_key"]="$_value" ||
            _unknown_key_values["$_key"]="$_value"
    done <<< "$_key_values"

    local _expected_value='' _actual_value=''

    for _key in "${_keys[@]}"; do
        if [[ $_key == --* ]]; then
            printf "    ➡️  %-38s %s\n" "${_key#--}" "────────────────────────────────────────────────────────────────────────"
            continue
        fi
        if [[ ! -v __expected_key_values[$_key] ]]; then
            trace "Skipping unknown key '$_key'."
            continue
        fi

        _expected_value="${__expected_key_values[$_key]}"
        if [[ $_expected_value == "$secret_placeholder" ]]; then
            _expected_value=$undefined_default # mask as undefined expected value (which it is)
            [[ -v _known_key_values[$_key] ]] &&
                _actual_value=$present_state || # if the key exists, mark it as present, otherwise mark it as missing
                _actual_value=$missing_state
        else
            _expected_value="${_expected_value:-$undefined_default}"
            _actual_value=${_known_key_values[$_key]:-$missing_state}
        fi

        [[ "$_modify_keys" == true ]] &&
            _key=${_key//_/ } && _key=${_key^} # Replace underscores with spaces and capitalize first letter for better display

        # At this point we have 3 things to display: the key, the actual value, and the expected value:
        if [[ $_actual_value == "$missing_state" ]]; then
            if [[ $_expected_value != "$undefined_default" ]]; then
                printf "      $error_em  %-36s => %s (default: '%s')\n" "$_key" "$_actual_value" "$_expected_value"
            else
                printf "      $error_em  %-36s => %s\n" "$_key" "$_actual_value"
            fi
            # not a good state - the actual value is missing and must be fixed by the user
            (( ++__results["$key_missing"] )) # missing

        elif [[ $_actual_value == "$_expected_value" ]]; then
            # good state, actual value matches the expected (default) value
            printf "      $check_em  %-36s => %s\n" "$_key" "$_actual_value"
            (( ++__results["$key_matches"] )) # matches

        elif [[ $_actual_value == "$present_state" ]]; then
            printf "      $ok_em  %-36s => %s\n" "$_key" "$_actual_value"
            # good state, everything is as expected: expected: <unknown>, actual: <present>, but we don't want to reveal the secret
            (( ++__results["$key_matches"] )) # matches

        elif [[ $_actual_value != "$_expected_value" ]]; then
            # OK state - the actual value differs from the expected value
            printf "      $question_em  %-36s => %s (default: '%s')\n" "$_key" "$_actual_value" "$_expected_value"
            (( ++__results["$key_diffs"] )) # diffs

        else
            # we should never be here, but just in case...
            printf "      $error_em  %-36s => %s (default: '%s')\n" "$_key" "$_actual_value" "$_expected_value"
            (( ++__results["$key_missing"] )) # missing

        fi
    done

    if $_show_unknowns; then
        for _key in "${!_unknown_key_values[@]}"; do
            # these are most likely unknown or unexpected key-value pairs:
            printf "      $not_eq_em  %-36s => %s\n" "$_key" "${_unknown_key_values[$_key]}"
            (( ++__results["$key_unknowns"] )) # others
        done
    fi

    return 0
}

declare -x path_rulesets

function get_default_branch_protection_ruleset()
{
    local -i _rc=$success
    local _ruleset_id

    _ruleset_id=$(execute_with_retry --query --classify gh_failure \
                    gh api --paginate "$path_rulesets" --jq "$jq_ruleset_id" 2>"$noise_sink")   || with_error _rc $? "$failure" "Ruleset '$branch_protection_rs_name' for branch '$default_branch' does not exist."
    return "$_rc"
}

function audit_branch_ruleset()
{
    local -i _rc=$success
    local _ruleset_id

    _ruleset_id=$(execute_with_retry --query --classify gh_failure \
                    gh api --paginate "$path_rulesets" --jq "$jq_ruleset_id" 2>"$noise_sink")   || with_error _rc "$failure" "Failed to get the rulesets."
    ((_rc!=success)) || [[ -n "$_ruleset_id" ]]                                                 || with_error _rc "$failure" "Ruleset '$branch_protection_rs_name' for branch '$default_branch' does not exist."
    ((_rc!=success)) || echo "  $info_em  Ruleset '$branch_protection_rs_name' for branch '$default_branch' (id: $_ruleset_id):"
    ((_rc!=success)) || compare_settings "$path_rulesets/$_ruleset_id" "$jq_ruleset_rules" true false default_ruleset _results default_ruleset_order \
                                                                                                || with_error _rc $? "Failed to compare branch protection ruleset settings."
    ((_rc==success))                                                                            || return "$_rc"
}

function audit_required_status_checks()
{
    local -i _rc=$success

    ! is_empty_array required_checks                                                            || return "$_rc"
    echo "      $info_em  Required status checks list:"

    local _checks
    _checks=$(execute_with_retry --query --classify gh_failure \
                gh api --paginate "$path_branch_protection_ruleset" --jq "$jq_status_checks" 2>"$noise_sink") \
                                                                                                ||  {
                                                                                                        with_error _rc $? "Failed to fetch data from GitHub API: $path_branch_protection_ruleset."
                                                                                                        return "$_rc"
                                                                                                    }

    local -a _present_checks=()
    local _check

    while read -r _check; do
        _present_checks+=("$_check")
    done <<< "$_checks"

    for _check in "${required_checks[@]}"; do
        if ! is_empty_array _present_checks && is_in "$_check" "${_present_checks[@]}"; then
            printf "          $check_em  %-32s => present\n" "$_check"
            (( ++_results["$key_matches"] ))
        else
            printf "          $error_em  %-32s => missing\n" "$_check"
            (( ++_results["$key_missing"] ))
        fi
    done

    return "$_rc"
}

#-----------------------------------------------------------------------------------------------
# @description Runs a full, read-only audit of the target GitHub repository against the vm2
#   conventions, comparing repository settings, Actions workflow permissions, per-app secrets,
#   Actions variables, the branch-protection ruleset (and its required status checks), and the
#   local Git config -- then prints a totals summary. Requires `initialize_gh_paths`,
#   `initialize_jq_queries`, and `resolve_github_app_ids` to have already run so the
#   `path_*`/`jq_*` variables and `required_checks` are populated.
#
# @exitcode success=0: Audit completed and printed.
# @exitcode failure=1: The branch-protection ruleset for the configured branch is missing or
#   could not be found. This terminates the whole script directly via a literal `exit 1`, not
#   a `return` -- it is not a code this function's caller ever observes.
# @exitcode 2: One of the internal `compare_settings` calls (settings, permissions, vars,
#   secrets, or the ruleset itself) failed and reported an error. This is a bare numeric
#   literal in the code, not a named `$err_*` constant -- it happens to coincide with the
#   value of `err_invalid_arguments`, which is not its intended meaning here.
#
# @stdout A multi-section, emoji-annotated audit report (repository settings, Actions
#   permissions, secrets per app, Actions variables, branch ruleset, required status checks,
#   local Git settings) followed by a totals summary.
#-----------------------------------------------------------------------------------------------
function audit_repo()
{
    local -i _rc=$success
    local -A _results=(
        [$key_matches]=0
        [$key_diffs]=0
        [$key_missing]=0
        [$key_unknowns]=0
    )

    echo "$info_em  Audit of <https://github.com/$repo>"

    # --- Repo settings ---
    echo "  $info_em  Repository settings:"
    compare_settings "$path_repo" "$jq_entries" true false default_repo_settings _results default_repo_settings_order \
                                                                                                || with_error _rc $? "Failed to compare repository settings."

    # --- Actions permissions ---
    echo "  $info_em  Actions permissions:"
    compare_settings "$path_permissions" "$jq_entries" true false default_repo_permissions _results \
                                                                                                || with_error _rc $? "Failed to compare repository permissions settings."

    # --- Dependabot security ---
    echo "  $info_em  Dependabot security:"
    local _alerts _updates _name _actual _expected
    if get_dependabot_security _alerts _updates; then
        local -A _dependabot_actual=([alerts]=$_alerts [security_updates]=$_updates)
        local -A _dependabot_expected=([alerts]=$default_dependabot_alerts [security_updates]=$default_dependabot_security_updates)
        for _name in alerts security_updates; do
            _actual=${_dependabot_actual[$_name]}
            _expected=${_dependabot_expected[$_name]}
            if [[ $_actual == "$_expected" ]]; then
                printf "      $check_em  %-36s => %s\n" "$_name" "$_actual"
                (( ++_results["$key_matches"] ))
            else
                printf "      $question_em  %-36s => %s (default: '%s')\n" "$_name" "$_actual" "$_expected"
                (( ++_results["$key_diffs"] ))
            fi
        done
    else
        _rc=$err_tool_error
    fi

    local _app

    # --- Variables ---
    local -A _vars_defaults
    local -a _vars_order

    for _app in "${gh_apps_with_vars[@]}"; do
        get_vars_defaults "${_app,,}" _vars_defaults _vars_order
        ! is_empty_array _vars_defaults                                                         || continue
        echo "  $info_em  ${_app^} Variables:"
        compare_settings "$path_vars" "$jq_vars" false true _vars_defaults _results _vars_order || with_error _rc $? "Failed to compare GitHub ${_app^} variables."
    done

    # --- Secrets ---
    local -A _secrets_defaults
    local -a _secrets_order

    for _app in "${gh_apps_with_secrets[@]}"; do
        get_secrets_defaults "${_app,,}" _secrets_defaults _secrets_order
        ! is_empty_array _secrets_defaults                                                      || continue
        echo "  $info_em  ${_app^} Secrets:"
        compare_settings "$path_repo/$_app/secrets" "$jq_secrets" false true _secrets_defaults _results _secrets_order \
                                                                                                || with_error _rc $? "Failed to compare $_app secrets."
    done

    # --- Branch ruleset ---
    audit_branch_ruleset                                                                        || true

    # --- Required status checks ---
    audit_required_status_checks                                                                || true

    # --- Local Git Settings ---
    echo "  $info_em  Local Git Settings:"

    local _key _expected _actual
    local -i _rc
    for _key in "${default_local_git_settings_order[@]}"; do
        _rc=$success
        _expected="${default_local_git_settings[$_key]}"
        _actual=$(git -C "$repo_path" config --local --get "$_key" 2>"$noise_sink") || _rc=$?
        if [[ $_rc -ne "$success" ]]; then
            printf "      $error_em  %-36s => %s (default: '%s')\n" "$_key" "$_actual" "$_expected"
            (( ++_results["$key_missing"] ))
        elif [[ "$_actual" != "$_expected" ]]; then
            printf "      $question_em  %-36s => %s (default: '%s')\n" "$_key" "$_actual" "$_expected"
            (( ++_results["$key_diffs"] ))
        else
            printf "      $check_em  %-36s => %s\n" "$_key" "$_actual"
            (( ++_results["$key_matches"] ))
        fi
    done

    # --- Summary ---
    printf "
──────────────────────
$info_em  Totals:
    $check_em  expected:  %3d
    $error_em  missing:   %3d
    $question_em  different: %3d
    $not_eq_em  unknown:   %3d\n\n" "${_results[$key_matches]}" "${_results[$key_missing]}" "${_results[$key_diffs]}" "${_results[$key_unknowns]}"
    (( _results[$key_missing]  > 0 )) && echo "$warn_em  TODO: To fix the above discrepancies run the script without '--audit'." || true
    (( _results[$key_unknowns] > 0 )) && echo "$warn_em  TODO: To purge the unknown/obsolete variables and secrets run the script without '--audit' and with '--purge-vars' and/or '--purge_secrets', optionally with '--interactive-vars' and/or '--interactive-secrets'." || true

    if ! is_in "$repo_name" "${vm2_repositories[@]}"; then
        warning "The repository '$repo_name' is not in the list 'vm2_repositories' (see \$VM2_REPOS/vm2.DevOps/scripts/bash/lib/_constants.sh)."  \
                "Any vm2 script that works on all vm2 repositories or uses the '--all-repositories' switch will ignore the '$repo_name' in their operations." \
                "If it SHOULD be included, ensure that '$repo_name' is added to the 'vm2_repositories' list."
    fi

    return "$success"
}
