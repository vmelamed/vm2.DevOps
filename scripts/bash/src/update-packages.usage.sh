# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# shellcheck disable=SC2148 # This file is intended to be sourced, not executed directly.

declare -x script_name

# vm2 core constants
declare -x common_args_usage
declare -x default_vm2_repos_path

#-----------------------------------------------------------------------------------------------
# @description Prints the usage text of 'update-packages.sh'.
#
# @arg $1 bool When `true`, print the long text, including the shared switches and environment variables.
#
# @exitcode success=0: Always.
# @stdout The usage text.
#-----------------------------------------------------------------------------------------------
function usage_text()
{
    assert_usage_text_args "$@"

    local _common_args=''
    $1 && _common_args=$common_args_usage

    cat << EOF
Usage:
  $script_name [<repository>]* [ --<long switch> | -<short switch> ]*

  Updates the NuGet package versions in 'Directory.Packages.props' to the newest stable version found in the
  configured NuGet sources, without downgrading, and within the current major version (for a 0.x package, the current
  minor version): a new major version may break the API, so it is held back unless '--allow-major' is given. The summary
  shows the latest version of each package, so what was held back is visible. The shared block is updated in the SoT
  (vm2.Templates) first and then copied to the repositories with 'diff-shared.sh'; each repository's own section is
  updated afterwards.

  A repository is changed in one of three ways:
    publish  on 'main', clean, and identical to 'origin/main': a branch 'deps/update-packages-<yyyy-mm-dd-hh-mm-ss>' is created,
             the changes are committed there, and the branch is pushed (not 'main').
    inplace  anything else: the files are edited in the current branch and nothing is committed. A warning says so.
    skip     uncommitted changes exist: the repository is left untouched, with a warning.

  The shared block is updated and copied only when 'vm2.Templates' is in 'publish' mode: its copies in the other
  repositories must match a committed SoT. Otherwise the shared phase is skipped, with a warning.

Parameters:
  <repository>                  One or more repository names. Including 'vm2.Templates' also updates the shared block in the
                                SoT and copies it to the repositories (in 'publish' mode only, see above). If omitted, the
                                repository of the current directory is used. The list of repositories can be replaced by
                                the switch '--all-repositories', or '--all-repos', or just '-all'.

Options:
  -r, --vm2-repos <dir>         The parent directory where all vm2 repositories are cloned. Initial value from \$VM2_REPOS or
                                '$default_vm2_repos_path'.
  -sf, --summary-file <file>    Write the run summary to <file> in Markdown format. If not specified, a temporary file is
                                created, displayed at the end, and then deleted.
Switches:
  -all, --all-repos, --all-repositories
                                Update all pre-defined vm2 repositories under \$VM2_REPOS with the SoT, one by one. The set is
                                defined in 'lib/_constants.sh'.
  -am, --allow-major            Also take a new major version (for a 0.x package, a new minor version). Restore checks
                                that the new version still supports the projects' target frameworks.

Examples:
  $script_name
  $script_name --dry-run vm2.Ulid
  $script_name --dry-run --allow-major vm2.Templates
  $script_name --all-repositories --summary-file last-update-packages.md
  $script_name vm2.Ulid vm2.Glob
$_common_args
EOF
}
