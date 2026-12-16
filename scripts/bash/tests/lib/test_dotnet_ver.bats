#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Tests for scripts/bash/lib/_dotnet.ver.sh: the .NET SDK versions and channels of a repository and of the SoT, the active
# channels in Microsoft's release index, and the SDKs and runtimes installed locally.
#
# Every call runs in a fresh 'bash -c' that sources core.sh and sets 'set -euo pipefail', exactly like the top-level scripts
# do. Two reasons:
#   - the functions cache their results in globals, so each test needs a clean process;
#   - bats itself does not run with 'nounset', and an unset cache variable is a bug only a real script sees.
# Under 'errexit', a function that returns an error code ends the process with that code, so 'assert_failure <code>' checks
# the code the function returned.
#
# The network and the installed SDKs are faked: 'curl' and 'dotnet' are scripts in "$BATS_TEST_TMPDIR/bin", first on the PATH.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required (see feedback_bats_declare_g_readonly memory for the root cause).
declare -gx lib_dir
declare -gx err_invalid_arguments
declare -gx err_argument_value
declare -gx err_invalid_nameref
declare -gx err_invalid_path
declare -gx err_not_found
declare -gx err_not_file
declare -gx err_tool_error
declare -gx err_invalid_semver
declare -gx err_invalid_tfm

setup() {
    T=$BATS_TEST_TMPDIR
    mkdir -p "$T/bin" "$T/repo" "$T/vm2/vm2.Templates/templates/AddNewPackage/content"
}

# Runs the given bash code with the library loaded, the fakes first on the PATH, and $T set to the test's temporary directory.
_lib() {
    run env T="$T" PATH="$T/bin:$PATH" bash -c "source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1; set -euo pipefail; $1"
}

_global_json() {    # $1: directory, $2: the SDK version
    cat > "$1/global.json" <<EOF
{
    "sdk": {
        "version": "$2",
        "rollForward": "disable"
    }
}
EOF
}

_build_props() {    # $1: directory, $2: the TFM
    cat > "$1/Directory.Build.props" <<EOF
<Project>
  <PropertyGroup>
    <LangVersion>latest</LangVersion>
  </PropertyGroup>
  <PropertyGroup>
    <TargetFramework>$2</TargetFramework>
  </PropertyGroup>
</Project>
EOF
}

# A fake 'curl' that serves a trimmed copy of the real release index and counts its calls in "$T/curl.calls".
_fake_curl() {
    cat > "$T/releases-index.json" <<'EOF'
{
    "releases-index": [
        { "channel-version": "11.0", "latest-release": "11.0.0", "latest-runtime": "11.0.0", "latest-sdk": "11.0.100", "support-phase": "active", "release-type": "sts" },
        { "channel-version": "10.0", "latest-release": "10.0.4", "latest-runtime": "10.0.4", "latest-sdk": "10.0.404", "support-phase": "active", "release-type": "lts" },
        { "channel-version": "9.0",  "latest-release": "9.0.12", "latest-runtime": "9.0.12", "latest-sdk": "9.0.321",  "support-phase": "eol",    "release-type": "sts" },
        { "channel-version": "8.0",  "latest-release": "8.0.24", "latest-runtime": "8.0.24", "latest-sdk": "8.0.428",  "support-phase": "eol",    "release-type": "lts" }
    ]
}
EOF
    cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo x >> "$T/curl.calls"
cat "$T/releases-index.json"
EOF
    chmod +x "$T/bin/curl"
}

_failing_curl() {
    printf '#!/usr/bin/env bash\necho "curl: (6) Could not resolve host" >&2\nexit 6\n' > "$T/bin/curl"
    chmod +x "$T/bin/curl"
}

# A fake 'dotnet' that lists SDKs and runtimes in the order and format of the real one (both ascending, runtimes repeated
# per shared framework).
# A fake 'dotnet' that lists 3 SDKs and 2 runtimes, and counts its calls in "$T/dotnet.calls".
_fake_dotnet() {
    cat > "$T/bin/dotnet" <<'EOF'
#!/usr/bin/env bash
echo "$1" >> "$T/dotnet.calls"
case $1 in
    --list-sdks )
        printf '%s\n' "10.0.203 [/home/u/.dotnet/sdk]" "10.0.402 [/home/u/.dotnet/sdk]" "10.0.404 [/home/u/.dotnet/sdk]" ;;
    --list-runtimes )
        printf '%s\n' "Microsoft.AspNetCore.App 10.0.7 [/home/u/.dotnet/shared/Microsoft.AspNetCore.App]" \
                      "Microsoft.AspNetCore.App 10.0.15 [/home/u/.dotnet/shared/Microsoft.AspNetCore.App]" \
                      "Microsoft.NETCore.App 10.0.7 [/home/u/.dotnet/shared/Microsoft.NETCore.App]" \
                      "Microsoft.NETCore.App 10.0.15 [/home/u/.dotnet/shared/Microsoft.NETCore.App]" ;;
    * ) exit 1 ;;
esac
EOF
    chmod +x "$T/bin/dotnet"
}

_failing_dotnet() {
    printf '#!/usr/bin/env bash\necho "A compatible .NET SDK was not found." >&2\nexit 155\n' > "$T/bin/dotnet"
    chmod +x "$T/bin/dotnet"
}

# --- get_repo_sdk_version ------------------------------------------------------------------------------------------

@test "get_repo_sdk_version: bug-exits with the wrong argument count" {
    _lib 'get_repo_sdk_version "$T/repo"'
    assert_failure "$err_invalid_arguments"
}

@test "get_repo_sdk_version: bug-exits on an empty repository path" {
    _lib 'v=""; get_repo_sdk_version "" v'
    assert_failure "$err_argument_value"
}

@test "get_repo_sdk_version: bug-exits when argument 2 is not the name of a writable variable" {
    _lib 'get_repo_sdk_version "$T/repo" "not a name"'
    assert_failure "$err_invalid_nameref"
}

@test "get_repo_sdk_version: reads the SDK version from global.json" {
    _global_json "$T/repo" 10.0.404
    _lib 'v=""; get_repo_sdk_version "$T/repo" v; echo "$v"'
    assert_success
    assert_output "10.0.404"
}

@test "get_repo_sdk_version: fails with a clear error on a global.json with comments (strict JSON only)" {
    cat > "$T/repo/global.json" <<'EOF'
{
    "sdk": {
        "version": "10.0.404",
        "rollForward": "disable" // a comment: dotnet accepts it, jq does not
    }
}
EOF
    _lib 'v=""; get_repo_sdk_version "$T/repo" v'
    assert_failure "$err_invalid_json"
    assert_output --partial "strict JSON"
}

@test "get_repo_sdk_version: fails with a clear error on a global.json with a trailing comma (strict JSON only)" {
    cat > "$T/repo/global.json" <<'EOF'
{
    "sdk": {
        "version": "10.0.404",
        "rollForward": "disable",
    }
}
EOF
    _lib 'v=""; get_repo_sdk_version "$T/repo" v'
    assert_failure "$err_invalid_json"
    assert_output --partial "strict JSON"
}

@test "get_repo_sdk_version: fails when global.json is missing" {
    _lib 'v=""; get_repo_sdk_version "$T/repo" v'
    assert_failure "$err_not_file"
}

@test "get_repo_sdk_version: fails with 'not found' when global.json has no sdk.version" {
    echo '{ "test": { "runner": "Microsoft.Testing.Platform" } }' > "$T/repo/global.json"
    _lib 'v=""; get_repo_sdk_version "$T/repo" v'
    assert_failure "$err_invalid_semver"
}

@test "get_repo_sdk_version: fails when the version is not a SemVer release" {
    _global_json "$T/repo" 10.0
    _lib 'v=""; get_repo_sdk_version "$T/repo" v'
    assert_failure "$err_invalid_semver"
}

# --- get_repo_tfm ----------------------------------------------------------------------------------------------

@test "get_repo_tfm: bug-exits with the wrong argument count" {
    _lib 'get_repo_tfm "$T/repo"'
    assert_failure "$err_invalid_arguments"
}

@test "get_repo_tfm: bug-exits when argument 2 is not the name of a writable variable" {
    _lib 'get_repo_tfm "$T/repo" "not a name"'
    assert_failure "$err_invalid_nameref"
}

@test "get_repo_tfm: reads the channel from the TFM in Directory.Build.props, in any PropertyGroup" {
    _build_props "$T/repo" net10.0
    _lib 'v=""; get_repo_tfm "$T/repo" v; echo "$v"'
    assert_success
    assert_output "net10.0"
}

@test "get_repo_tfm: fails when Directory.Build.props is missing" {
    _lib 'v=""; get_repo_tfm "$T/repo" v'
    assert_failure "$err_not_file"
}

@test "get_repo_tfm: fails with 'not found' when Directory.Build.props has no TargetFramework" {
    echo '<Project><PropertyGroup><LangVersion>latest</LangVersion></PropertyGroup></Project>' > "$T/repo/Directory.Build.props"
    _lib 'v=""; get_repo_tfm "$T/repo" v'
    assert_failure "$err_not_found"
}

@test "get_repo_tfm: fails when the TFM is not one in use" {
    _build_props "$T/repo" net8.0
    _lib 'v=""; get_repo_tfm "$T/repo" v'
    assert_failure "$err_invalid_tfm"
}

# --- get_sot_sdk_version / get_sot_tfm ---------------------------------------------------------------------

@test "get_sot_sdk_version: bug-exits when argument 1 is not a valid path" {
    _lib 'v=""; get_sot_sdk_version "" v'
    assert_failure "$err_invalid_path"
}

@test "get_sot_sdk_version: reads the SDK version of the SoT" {
    _global_json "$T/vm2/vm2.Templates/templates/AddNewPackage/content" 10.0.404
    _lib 'v=""; get_sot_sdk_version "$T/vm2" v; echo "$v"'
    assert_success
    assert_output "10.0.404"
}

@test "get_sot_sdk_version: caches the version: a second call does not read global.json again" {
    _global_json "$T/vm2/vm2.Templates/templates/AddNewPackage/content" 10.0.404
    _lib 'v=""; get_sot_sdk_version "$T/vm2" v; echo "$v"
          rm "$T/vm2/vm2.Templates/templates/AddNewPackage/content/global.json"
          v=""; get_sot_sdk_version "$T/vm2" v; echo "$v"'
    assert_success
    assert_output $'10.0.404\n10.0.404'
}

@test "get_sot_tfm: reads the channel of the SoT" {
    _build_props "$T/vm2/vm2.Templates/templates/AddNewPackage/content" net10.0
    _lib 'v=""; get_sot_tfm "$T/vm2" v; echo "$v"'
    assert_success
    assert_output "net10.0"
}

@test "get_sot_tfm: caches the channel: a second call does not read Directory.Build.props again" {
    _build_props "$T/vm2/vm2.Templates/templates/AddNewPackage/content" net10.0
    _lib 'v=""; get_sot_tfm "$T/vm2" v; echo "$v"
          rm "$T/vm2/vm2.Templates/templates/AddNewPackage/content/Directory.Build.props"
          v=""; get_sot_tfm "$T/vm2" v; echo "$v"'
    assert_success
    assert_output $'net10.0\nnet10.0'
}

@test "get_sot_sdk_version / get_sot_tfm: read the SoT template named by argument 3, not the cached default one" {
    _global_json "$T/vm2/vm2.Templates/templates/AddNewPackage/content" 10.0.404
    _build_props "$T/vm2/vm2.Templates/templates/AddNewPackage/content" net10.0
    mkdir -p "$T/vm2/vm2.Templates/templates/Other/content"
    _global_json "$T/vm2/vm2.Templates/templates/Other/content" 9.0.100
    _build_props "$T/vm2/vm2.Templates/templates/Other/content" net9.0
    _lib 'v=""; t=""
          get_sot_sdk_version "$T/vm2" v;       get_sot_tfm "$T/vm2" t;       echo "$v $t"
          get_sot_sdk_version "$T/vm2" v Other; get_sot_tfm "$T/vm2" t Other; echo "$v $t"'
    assert_success
    assert_output $'10.0.404 net10.0\n9.0.100 net9.0'
}

# --- get_active_channels_field ------------------------------------------------------------------------------------------------

@test "get_active_channels_field: bug-exits with the wrong argument count" {
    _fake_curl
    _lib 'get_active_channels_field sdk'
    assert_failure "$err_argument_value"
}

@test "get_active_channels_field: succeeds on a known field name" {
    _fake_curl
    _lib 'a=(); get_active_channels_field support-phase a'
    assert_success
}

@test "get_active_channels_field: bug-exits on an unknown field name" {
    _fake_curl
    _lib 'a=(); get_active_channels_field supporting-phase a'
    assert_failure "$err_argument_value"
}

@test "get_active_channels_field: bug-exits when argument 2 is not an indexed array" {
    _fake_curl
    _lib 's=""; get_active_channels_field sdk s'
    assert_failure "$err_invalid_nameref"
}

@test "get_active_channels_field: lists the active channels only, newest first" {
    _fake_curl
    _lib 'a=(); get_active_channels_field channel-version a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'11.0\n10.0'
}

@test "get_active_channels_field: lists the latest SDK of each active channel" {
    _fake_curl
    _lib 'a=(); get_active_channels_field latest-sdk a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'11.0.100\n10.0.404'
}

@test "get_active_channels_field: lists the latest runtime of each active channel" {
    _fake_curl
    _lib 'a=(); get_active_channels_field latest-runtime a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'11.0.0\n10.0.4'
}

@test "get_active_channels_field: downloads the release index once per process" {
    _fake_curl
    _lib 'a=(); get_active_channels_field channel-version a; get_active_channels_field latest-sdk a; get_active_channels_field latest-sdk a'
    assert_success
    [[ $(wc -l < "$T/curl.calls") -eq 1 ]]
}

@test "get_active_channels_field: caches each field separately: a cached field does not answer for another one" {
    _fake_curl
    _lib 'c=(); s=(); r=(); get_active_channels_field channel-version c; get_active_channels_field latest-sdk s; get_active_channels_field latest-runtime r
          echo "${c[*]} | ${s[*]} | ${r[*]}"'
    assert_success
    assert_output "11.0 10.0 | 11.0.100 10.0.404 | 11.0.0 10.0.4"
}

@test "get_active_channels_field: returns the same values from the cache on a repeated call" {
    _fake_curl
    _lib 'a=(); b=(); get_active_channels_field latest-sdk a; get_active_channels_field latest-sdk b; echo "${a[*]} | ${b[*]}"'
    assert_success
    assert_output "11.0.100 10.0.404 | 11.0.100 10.0.404"
}

@test "get_active_channels_field: fails when the release index cannot be downloaded" {
    _failing_curl
    _lib 'a=(); get_active_channels_field latest-sdk a'
    assert_failure "$err_tool_error"
}

# --- get_dotnet_installed ----------------------------------------------------------------------------------------------------

@test "get_dotnet_installed: bug-exits with the wrong argument count" {
    _fake_dotnet
    _lib 'get_dotnet_installed sdk'
    assert_failure "$err_invalid_arguments"
}

@test "get_dotnet_installed: bug-exits on an unknown field name" {
    _fake_dotnet
    _lib 'a=(); get_dotnet_installed channel a'
    assert_failure "$err_argument_value"
}

@test "get_dotnet_installed: lists the installed SDKs, newest first" {
    _fake_dotnet
    _lib 'a=(); get_dotnet_installed sdk a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'10.0.404\n10.0.402\n10.0.203'
}

@test "get_dotnet_installed: lists each installed runtime version once, newest first" {
    _fake_dotnet
    _lib 'a=(); get_dotnet_installed runtime a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'10.0.15\n10.0.7'
}

@test "get_dotnet_installed: does not return the latest active SDKs cached by get_active_channels_field" {
    _fake_curl
    _fake_dotnet
    _lib 'a=(); get_active_channels_field latest-sdk a; get_dotnet_installed sdk a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'10.0.404\n10.0.402\n10.0.203'
}

@test "get_active_channels_field: does not return the installed SDKs cached by get_dotnet_installed" {
    _fake_curl
    _fake_dotnet
    _lib 'a=(); get_dotnet_installed sdk a; get_active_channels_field latest-sdk a; printf "%s\n" "${a[@]}"'
    assert_success
    assert_output $'11.0.100\n10.0.404'
}

@test "get_dotnet_installed: runs dotnet once per field and process, and returns the same values from the cache" {
    _fake_dotnet
    _lib 'a=(); b=(); r=(); get_dotnet_installed sdk a; get_dotnet_installed sdk b; get_dotnet_installed runtime r; get_dotnet_installed runtime r
          echo "${a[*]} | ${b[*]} | ${r[*]}"'
    assert_success
    assert_output "10.0.404 10.0.402 10.0.203 | 10.0.404 10.0.402 10.0.203 | 10.0.15 10.0.7"
    assert_equal "$(sort "$T/dotnet.calls" | uniq -c | awk '{ print $2 "=" $1 }' | paste -sd' ')" "--list-runtimes=1 --list-sdks=1"
}

@test "get_dotnet_installed: does not cache a failure: a later call runs dotnet again" {
    _failing_dotnet
    _lib 'a=(); get_dotnet_installed sdk a || true
          printf "#!/usr/bin/env bash\necho \"10.0.404 [/sdk]\"\n" > "$T/bin/dotnet"
          get_dotnet_installed sdk a; echo "${a[*]}"'
    assert_success
    assert_output --partial "10.0.404"
}

@test "get_dotnet_installed: fails when dotnet fails" {
    _failing_dotnet
    _lib 'a=(); get_dotnet_installed sdk a'
    assert_failure "$err_tool_error"
}
