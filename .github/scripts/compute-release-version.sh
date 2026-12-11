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
declare -x err_logic_error

# vm2 core lib constants
declare -x semverReleaseRegex
declare -x semverPrereleaseRegex
declare -x semverTagReleaseRegex
declare -x semverTagPrereleaseRegex

# vm2 core lib defaults

# vm2 core lib variables
declare -x noise_sink

# this script's components
source "$script_dir/compute-release-version.usage.sh"
source "$script_dir/compute-release-version.args.sh"

# this script's arguments
get_arguments "$@"
declare -x minver_tag_prefix
declare -x reason

declare -i rc=$success

# detect if the head is already tagged
head_tag=$(git tag --points-at HEAD)
needs_empty_commit=false

if [[ -n $head_tag ]]; then
                       ! is_semver_release_tag "$head_tag"                                      || with_error rc "$err_logic_error" "The HEAD is already tagged with stable tag '$head_tag'. Possible remedy: branch 'main' again, do a new PR, and release with a new, higher version number."
    ((rc!=success)) || is_semver_prerelease_tag "$head_tag"                                     || with_error rc "$err_logic_error" "The HEAD is already tagged with '$head_tag' (not a recognized semver tag). Possible remedy: delete the tag, or branch 'main' again, do a new PR, and release with a new, higher version number."
    ((rc!=success)) || trace "HEAD is tagged with prerelease tag '$head_tag'; will promote to stable release."
    ((rc!=success)) || needs_empty_commit=true
fi
                                                                                                exit_if_has_errors

# Find latest stable like v1.2.3
latest_stable_tag=$(git tag --list "$minver_tag_prefix*" | grep -E "$semverTagReleaseRegex" | sort -V | tail -n1 || echo "")
latest_prerelease_tag=$(git tag --list "$minver_tag_prefix*" | grep -E "$semverTagPrereleaseRegex" | sort -V | tail -n1 || echo "")

latest_stable_ver="${latest_stable_tag#"$minver_tag_prefix"}"
latest_prerelease_ver="${latest_prerelease_tag#"$minver_tag_prefix"}"

declare -i major=0
declare -i minor=0
declare -i patch=0

if is_semver_release "$latest_stable_ver"; then
    major=${BASH_REMATCH[$semver_major]}
    minor=${BASH_REMATCH[$semver_minor]}
    patch=${BASH_REMATCH[$semver_patch]}
    ((major > 0 && minor >= 0 && patch >= 0))                                                   || exit_with_error "$err_logic_error" "Invalid version numbers in latest stable tag '$latest_stable_tag': $major.$minor.$patch. Major must be > 0, minor and patch must be >= 0."
    trace "Latest stable release: $latest_stable_tag ($major.$minor.$patch)"
else
    trace "No previous stable release found; starting at 0.0.0"
fi

# Auto-detect next stable version from conventional commits
last_tag="${latest_stable_tag:-$(git rev-list --max-parents=0 HEAD)}"
commits=$(git log "$last_tag"..HEAD --pretty=format:"%s" 2>"$noise_sink" || echo "")

# KEEP IN SYNC WITH vm2.DevOps/scripts/bash/lib/_constants.sh AND vm2.Templates/templates/AddNewPackage/content/.gitmessage!
if grep -qiE '^[a-z]+(\(.+\))?!:' <<< "$commits"; then
    # Major bump
    major=$((major + 1))
    minor=0
    patch=0
    bump_type="major (breaking changes detected)"
elif grep -qiE '^feat(\(.+\))?:' <<< "$commits"; then
    # Minor bump
    minor=$((minor + 1))
    patch=0
    bump_type="minor (new features detected)"
else
    # Patch bump (default)
    patch=$((patch + 1))
    bump_type="patch (fixes or other changes)"
fi
if ((major == 0)); then
    # SemVer 2.0.0 requires major version to be at least 1 for releases
    major=1
    minor=0
    patch=0
    bump_type="adjusted to 1.0.0 for SemVer compliance"
fi

release_version="$major.$minor.$patch"
trace "Calculated release version from commit messages: $release_version [$bump_type]"

# make sure the computed version is not lower than the latest prerelease

if [[ -n "$latest_prerelease_tag" ]]; then
    if semver_lt "$release_version" "$latest_prerelease_ver"; then
        # the computed release version is less than the latest prerelease version,
        # so adopt the major, minor, and patch from the latest prerelease version and make it a release version
        trace "Latest prerelease tag '$latest_prerelease_tag' is greater than computed release version '$release_version'; adjusting release version."
        [[ "$latest_prerelease_ver" =~ $semverPrereleaseRegex ]]
        major=${BASH_REMATCH[$semver_major]}
        minor=${BASH_REMATCH[$semver_minor]}
        patch=${BASH_REMATCH[$semver_patch]}
        release_version="$major.$minor.$patch"
        bump_type="adjusted to be > latest prerelease version"
    fi
fi

info "Finalized new release version: $release_version [$bump_type]"

release_tag="$minver_tag_prefix$release_version"

if [[ "$needs_empty_commit" == true && -n "$head_tag" ]]; then
    head_ver=${head_tag#"$minver_tag_prefix"}
    semver_gt "$release_version" "$head_ver"                                                    || error "$err_logic_error" "Computed stable version '$release_version' is not greater than the prerelease tag '$head_tag' on HEAD. Possible remedy: branch 'main' again, do a new PR with commits that bump the version higher, then release."
fi

declare -x release_version
declare -x release_tag
declare -x needs_empty_commit

# Check if tag already exists
! git rev-parse "$release_tag" >"$noise_sink" 2>&1                                              || error "$err_logic_error" "Tag '$release_tag' already exists. Possible remedy: branch 'main' again, and do a new PR and release with a higher version number."
                                                                                                exit_if_has_errors

# Output for GitHub Actions
args_to_github_output \
  release_version \
  release_tag \
  reason \
  needs_empty_commit

gh_reason=$(gh_escape "$reason")

# Summary
{
    echo "## 🎯 Release Version: **$release_version**"
    echo "- Git Tag: \`$release_tag\`"
    echo "- Reason: $gh_reason"
    if [[ "$needs_empty_commit" == true ]]; then
        echo "- Promoting prerelease \`$head_tag\` → stable (empty commit will advance HEAD)"
    fi
} | to_summary
