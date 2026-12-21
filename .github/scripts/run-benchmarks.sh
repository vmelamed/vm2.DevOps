#!/usr/bin/env bash

# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

set -euo pipefail

script_name=$(basename "${BASH_SOURCE[0]}")
script_dir=$(dirname "$(realpath -e "${BASH_SOURCE[0]}")")
lib_dir=$(realpath -e "$script_dir/../../scripts/bash/lib")

declare -x script_name
declare -x script_dir
declare -x lib_dir

# vm2 core lib
source "$lib_dir/gh_core.sh"

# vm2 core lib exit codes
declare -x success
declare -x err_tool_error
declare -x err_io_failure
declare -x err_unknown

# vm2 core lib constants
declare -x check_em

# vm2 core lib variables - dotnet
declare -x artifacts

# this script's components
source "$script_dir/run-benchmarks.usage.sh"
source "$script_dir/run-benchmarks.args.sh"

# this script's arguments
get_arguments "$@"
declare -x benchmark_project

declare -r artifacts_benchmarks="$artifacts/benchmarks"
declare -r results_dir="$artifacts_benchmarks/results"

dump_vars --force --quiet \
    --header "Benchmarks output directories and files:" \
    artifacts \
    artifacts_benchmarks \
    results_dir

exit_if_has_errors

renamed_artifacts_dir="$artifacts_benchmarks-$(date -u +"%Y%m%dT%H%M%S")"

# Freeze variables
declare -x benchmark_project
declare -x results_dir
declare -x renamed_artifacts_dir

declare -i rc=$success

if [[ -d "$artifacts_benchmarks" && -n "$(ls -A "$artifacts_benchmarks")" ]]; then
    if [[ -n "${CI:-}" ]]; then
        # Auto-delete in CI
        echo "Deleting existing artifacts directory (running in CI)..."
        execute rm -rf -- "$artifacts_benchmarks"
    else
        declare choice
        choose "The benchmark results directory '$artifacts_benchmarks' already exists. What do you want to do?" \
               choice \
                   "Delete the directory and continue" \
                   "Rename the directory to '$renamed_artifacts_dir' and continue" \
                   "Exit the script"

        trace "User selected option: $choice"
        case $choice in
            1)  warning "Deleting the directory '$artifacts_benchmarks'..."
                execute rm -rf -- "$artifacts_benchmarks"
                ;;
            2)  info "Renaming the directory '$artifacts_benchmarks' to '$renamed_artifacts_dir'..."
                execute mv -- "$artifacts_benchmarks" "$renamed_artifacts_dir"                  || error "$err_io_failure" "Failed to move '$artifacts_benchmarks' to '$renamed_artifacts_dir'."
                ;;
            3)  trace "Exiting the script."
                exit 0
                ;;
            *)                                                                                  error "$err_unknown" "Invalid option $choice. Exiting." -ns
                exit 2
                ;;
        esac
    fi
fi
exit_if_has_errors

trace "Creating artifacts directory(s)..."
execute mkdir -p -- "$results_dir"                                                              || error "$err_io_failure" "Failed to create the results directory '$results_dir'."

declare -x benchmark_exec_path
get_target_path "$benchmark_project" benchmark_exec_path
declare -x benchmark_exec_path
trace "Expecting test executable: $benchmark_exec_path"
                                                                                                exit_if_has_errors

# Verify build artifacts exist, if not - rebuild the project (mostly for local runs)
if [[ ! -s $benchmark_exec_path ]]; then
    if ! is_dry_run; then
        warning "Test executable '$benchmark_exec_path' was not found in the artifacts directory. Rebuilding the benchmarks project..."
                           update_nuget_sources_with_github_vm2                                 || with_error rc "$err_tool_error" "Updating the NuGet sources with GitHub packages from vm2 failed."
        ((rc!=success)) || dotnet_clean "$benchmark_project"                                    || with_error rc "$err_tool_error" "Cleaning the benchmark project failed."
        ((rc!=success)) || dotnet_restore "$benchmark_project"                                  || with_error rc "$err_tool_error" "Restoring the benchmark project failed."
        ((rc!=success)) || dotnet_build "$benchmark_project"                                    || with_error rc "$err_tool_error" "Building the test project failed."
        ((rc!=success)) || [[ -s $benchmark_exec_path ]]                                        || with_error rc "$err_tool_error" "After rebuilding the project, the benchmarks executable '$benchmark_exec_path' was still NOT FOUND."
    fi
fi
                                                                                                exit_if_has_errors

# Run benchmark with JSON export for Bencher
trace "Running benchmark tests from project '$benchmark_project'..."

benchmark_args=(
    --filter '*'
    --join
    --exporters json markdown
    --memory
    --artifacts "$artifacts_benchmarks"
)

##########################################
### Run the benchmarks with JSON/markdown export
##########################################
rc=$success
if [[ "$benchmark_exec_path" == *.dll ]]; then
    trace "Executing benchmark tests: dotnet $benchmark_exec_path ${benchmark_args[*]}"
    dotnet "$benchmark_exec_path" "${benchmark_args[@]}" || rc=$?
else
    # *.exe or *. (Linux)
    trace "Executing benchmark tests: $benchmark_exec_path ${benchmark_args[*]}"
    "$benchmark_exec_path" "${benchmark_args[@]}" || rc=$?
fi

(( rc == 0 ))                                                                                   || exit_with_error "$err_tool_error" "Tests failed in project '$benchmark_project' with exit code $rc."

# Verify JSON results were created
json_files=("$results_dir"/*-report-full-compressed.json)
[[ -f "${json_files[0]}" ]]                                                                     || exit_with_error "$err_tool_error" "Failed to find JSON benchmark reports in '$results_dir'."

trace "Benchmark tests completed successfully. Found JSON benchmark results."
{
    echo "$check_em Benchmark tests completed successfully. Generated benchmark results:"
    for file in "${json_files[@]}"; do
        echo "   - $(basename "$file")"
    done
} | to_summary

trace "Processing benchmark results for Bencher.dev upload and GitHub summary report generation..."
# Append markdown benchmark tables to the step summary
md_files=("$results_dir"/*-report-github.md)
if [[ -f "${md_files[0]}" ]]; then
    {
        for file in "${md_files[@]}"; do
            echo ""
            cat "$file"
            echo ""
        done
    } | to_summary
fi

args_to_github_output \
    results_dir
