#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Tests for scripts/bash/src/update-packages.functions.sh. Each test runs in a fresh, environment-free
# bash that sources core.sh and the functions file, the same way the other src/ characterization tests do.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

declare -gx lib_dir
declare -gx err_invalid_arguments
declare -gx err_invalid_item
declare -gx err_argument_value
declare -gx err_tool_error
declare -gx err_not_found
declare -gx err_logic_error
declare -gx up_arrow_em
declare -gx hold_em
declare -gx check_em
declare -gx right_arrow_em
declare -gx question_em

_src_dir="$(cd "$lib_dir/../src" && pwd)"

_up() {
    env -i HOME="$HOME" PATH="/usr/local/bin:/usr/bin:/bin" bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        source '$_src_dir/update-packages.functions.sh'
        $1
    "
}

# --- select_update_version ---------------------------------------------------------------------

# $1: the current version; the rest: the candidates. Prints "<compatible> <latest>".
_select() {
    run _up "declare compatible='' latest=''; select_update_version $*; echo \"\$compatible \$latest\""
}

@test "select_update_version: picks the highest stable candidate that is newer than the current version" {
    _select 1.0.0 compatible latest 1.0.2 1.2.0 1.1.0
    assert_success
    assert_output "1.2.0 1.2.0"
}

@test "select_update_version: keeps the current version when no candidate is newer" {
    _select 1.2.0 compatible latest 1.0.0 1.2.0
    assert_success
    assert_output "1.2.0 1.2.0"
}

@test "select_update_version: ignores prerelease candidates" {
    _select 1.0.0 compatible latest 1.5.0-preview.1 1.0.1
    assert_success
    assert_output "1.0.1 1.0.1"
}

@test "select_update_version: ignores non-SemVer candidates" {
    _select 1.0.0 compatible latest 1.0.1 18.0.36421.1
    assert_success
    assert_output "1.0.1 1.0.1"
}

@test "select_update_version: never downgrades a current prerelease to an older stable" {
    _select 1.1.0-preview.3 compatible latest 1.0.2 1.0.0
    assert_success
    assert_output "1.1.0-preview.3 1.1.0-preview.3"
}

@test "select_update_version: a stable candidate newer than a current prerelease is chosen" {
    _select 1.1.0-preview.3 compatible latest 1.1.0 1.0.2
    assert_success
    assert_output "1.1.0 1.1.0"
}

@test "select_update_version: with no candidates the current version is kept" {
    _select 1.0.0 compatible latest
    assert_success
    assert_output "1.0.0 1.0.0"
}

@test "select_update_version: a new major version is reported as the latest, not as the compatible one" {
    # the 2026-12-20 incident: Microsoft.Extensions.* 10.0.x on a net10.0 SoT, and 11.0.1 on NuGet
    _select 10.0.5 compatible latest 10.0.15 11.0.1 10.0.12 11.1.0-preview.1
    assert_success
    assert_output "10.0.15 11.0.1"
}

@test "select_update_version: with only a new major version available, the compatible one is the current version" {
    _select 10.0.15 compatible latest 11.0.1 10.0.15
    assert_success
    assert_output "10.0.15 11.0.1"
}

@test "select_update_version: for 0.x, a new minor version is held back like a new major version" {
    _select 0.15.2 compatible latest 0.15.8 0.16.1 1.0.0-rc.1
    assert_success
    assert_output "0.15.8 0.16.1"
}

@test "select_update_version: bug-exits with fewer than three arguments" {
    run _up "declare compatible=''; select_update_version 1.0.0 compatible"
    assert_failure "$err_invalid_arguments"
}

@test "select_update_version: bug-exits when the current version is not SemVer" {
    run _up "declare compatible='' latest=''; select_update_version 18.0.36421.1 compatible latest 18.0.36421.2"
    assert_failure "$err_argument_value"
    assert_output --partial "argument 1, the current version"
}

# --- update_section_versions (fake dotnet: one versions file per package ID) -------------------

# $@: '<id>=<version>' pairs: the repo section of the fixture's Directory.Packages.props
_section_fixture() {
    local _pair
    mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/versions"
    {
        echo '<Project>'
        echo '    <ItemGroup>'
        for _pair in "$@"; do
            echo "        <PackageVersion Include=\"${_pair%%=*}\" Version=\"${_pair#*=}\" />"
        done
        echo '    </ItemGroup>'
        echo '</Project>'
    } > "$BATS_TEST_TMPDIR/Directory.Packages.props"
    # 'dotnet package search <id> ...': the versions of <id> come from versions/<id>, one per line; every call is logged
    cat > "$BATS_TEST_TMPDIR/bin/dotnet" <<'FAKE'
#!/usr/bin/env bash
echo "$3" >> "$BATS_TEST_TMPDIR/searched.txt"
_file="$BATS_TEST_TMPDIR/versions/$3"
printf '{"version":2,"problems":[],"searchResult":[{"sourceName":"nuget.org","packages":['
_sep=''
if [[ -f $_file ]]; then
    while IFS= read -r _v; do
        printf '%s{"id":"%s","version":"%s"}' "$_sep" "$3" "$_v"
        _sep=','
    done < "$_file"
fi
printf ']}]}\n'
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/dotnet"
}

# $1: the package ID; the rest: the versions the search finds
_versions() {
    local _id=$1; shift
    printf '%s\n' "$@" > "$BATS_TEST_TMPDIR/versions/$_id"
}

# $1: 'true' or 'false', the value of '--allow-major'. Prints the summary rows, then the props file.
_update_section() {
    run env -i PATH="$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" HOME="$HOME" BATS_TEST_TMPDIR="$BATS_TEST_TMPDIR" bash -c "
        source '$lib_dir/core.sh' --no-trap >/dev/null 2>&1
        source '$_src_dir/update-packages.functions.sh'
        declare -i search_us=0 search_count=0
        declare allow_major=$1
        declare -a rows=()
        update_section_versions '$BATS_TEST_TMPDIR/Directory.Packages.props' repo label rows
        printf '%s\n' \"\${rows[@]}\"
        cat '$BATS_TEST_TMPDIR/Directory.Packages.props'
    "
}

@test "update_section_versions: updates within the major version and shows the held-back major as the latest" {
    _section_fixture "Microsoft.Extensions.Configuration=10.0.5"
    _versions Microsoft.Extensions.Configuration 10.0.15 11.0.1
    _update_section false
    assert_success
    assert_line "label|Microsoft.Extensions.Configuration|10.0.5|10.0.15|11.0.1|$up_arrow_em updated · 11.0.1 held back"
    assert_output --partial 'Include="Microsoft.Extensions.Configuration" Version="10.0.15"'
}

@test "update_section_versions: a package with only a new major version available is held back, not changed" {
    _section_fixture "Microsoft.SourceLink.GitHub=10.0.404"
    _versions Microsoft.SourceLink.GitHub 10.0.404 11.0.101
    _update_section false
    assert_success
    assert_line "label|Microsoft.SourceLink.GitHub|10.0.404|10.0.404|11.0.101|$hold_em held back (new major)"
    assert_output --partial 'Version="10.0.404"'
}

@test "update_section_versions: with --allow-major, takes the new major version" {
    _section_fixture "Microsoft.SourceLink.GitHub=10.0.404"
    _versions Microsoft.SourceLink.GitHub 10.0.404 11.0.101
    _update_section true
    assert_success
    assert_line "label|Microsoft.SourceLink.GitHub|10.0.404|11.0.101|11.0.101|$up_arrow_em updated"
    assert_output --partial 'Version="11.0.101"'
}

@test "update_section_versions: already latest, and prerelease only, are told apart" {
    _section_fixture "Latest.Pkg=2.0.0" "Preview.Pkg=1.0.0"
    _versions Latest.Pkg 1.9.0 2.0.0
    _versions Preview.Pkg 1.1.0-preview.1
    _update_section false
    assert_success
    assert_line "label|Latest.Pkg|2.0.0|2.0.0|2.0.0|$check_em already latest"
    assert_line "label|Preview.Pkg|1.0.0|1.0.0|1.0.0|$right_arrow_em prerelease only"
}

@test "update_section_versions: a non-SemVer current version is skipped without a search" {
    _section_fixture "Microsoft.VisualStudio.DiagnosticsHub.BenchmarkDotNetDiagnosers=18.0.36421.1" "Ranged.Pkg=[1.0]"
    _update_section false
    assert_success
    assert_line "label|Microsoft.VisualStudio.DiagnosticsHub.BenchmarkDotNetDiagnosers|18.0.36421.1|-|-|$right_arrow_em non-SemVer version; skipped"
    assert_line "label|Ranged.Pkg|[1.0]|-|-|$right_arrow_em non-SemVer version; skipped"
    [[ ! -e $BATS_TEST_TMPDIR/searched.txt ]]
}

@test "update_section_versions: a package that no source has is reported as not found" {
    _section_fixture "Missing.Pkg=1.0.0"
    _update_section false
    assert_success
    assert_line "label|Missing.Pkg|1.0.0|-|-|$question_em not found in any source"
}

# --- read_package_versions / set_package_version ----------------------------------------------

_props_fixture() {
    cat > "$1" <<'XML'
<Project>
    <!-- <<<=== begin shared content -->
    <ItemGroup>
        <PackageVersion Include="vm2.TestUtilities" Version="2.1.5" />
        <PackageVersion Include="xunit.v3.mtp-v2" Version="4.0.1" />
    </ItemGroup>
    <!-- ===>>> end shared content -->
    <ItemGroup>
        <!--<PackageVersion Include="Commented.Out" Version="9.9.9" />-->
        <PackageVersion Include="vm2.Ulid" Version="1.0.7" />
    </ItemGroup>
</Project>
XML
}

@test "read_package_versions: the shared section lists only the shared block's packages" {
    _props_fixture "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "declare -A v=(); read_package_versions '$BATS_TEST_TMPDIR/Directory.Packages.props' shared v; declare -p v"
    assert_success
    assert_output --partial '[vm2.TestUtilities]="2.1.5"'
    assert_output --partial '[xunit.v3.mtp-v2]="4.0.1"'
    refute_output --partial "vm2.Ulid"
}

@test "read_package_versions: the repo section lists only packages outside the markers and ignores commented-out lines" {
    _props_fixture "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "declare -A v=(); read_package_versions '$BATS_TEST_TMPDIR/Directory.Packages.props' repo v; declare -p v"
    assert_success
    assert_output --partial '[vm2.Ulid]="1.0.7"'
    refute_output --partial "vm2.TestUtilities"
    refute_output --partial "Commented.Out"
}

@test "read_package_versions: accepts any whitespace (spaces, tabs) between the element's parts" {
    printf '<Project>\n  <ItemGroup>\n    <PackageVersion  Include="A.Pkg"\tVersion="1.2.3"   />\n  </ItemGroup>\n</Project>\n' \
        > "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "declare -A v=(); read_package_versions '$BATS_TEST_TMPDIR/Directory.Packages.props' repo v; declare -p v"
    assert_success
    assert_output --partial '[A.Pkg]="1.2.3"'
}

# --- is_valid_packages_file ------------------------------------------------------------------------

@test "is_valid_packages_file: succeeds when every PackageVersion line has the supported one-line shape" {
    _props_fixture "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "is_valid_packages_file '$BATS_TEST_TMPDIR/Directory.Packages.props'"
    assert_success
}

@test "is_valid_packages_file: rejects a multi-line element, naming the file and line, instead of skipping it" {
    cat > "$BATS_TEST_TMPDIR/Directory.Packages.props" <<'XML'
<Project>
    <ItemGroup>
        <PackageVersion
            Include="Multi.Line" Version="1.0.0" />
    </ItemGroup>
</Project>
XML
    run _up "is_valid_packages_file '$BATS_TEST_TMPDIR/Directory.Packages.props'"
    assert_failure "$err_invalid_item"
    assert_output --partial "Directory.Packages.props:3: unsupported PackageVersion format"
}

@test "is_valid_packages_file: rejects Version before Include, and reports EVERY offending line" {
    cat > "$BATS_TEST_TMPDIR/Directory.Packages.props" <<'XML'
<Project>
    <ItemGroup>
        <PackageVersion Version="1.0.0" Include="Reversed.One" />
        <PackageVersion Include="Fine" Version="2.0.0" />
        <PackageVersion Include='Single.Quotes' Version='3.0.0' />
    </ItemGroup>
</Project>
XML
    run _up "is_valid_packages_file '$BATS_TEST_TMPDIR/Directory.Packages.props'"
    assert_failure "$err_invalid_item"
    assert_output --partial "Directory.Packages.props:3:"
    assert_output --partial "Directory.Packages.props:5:"
    refute_output --partial "Directory.Packages.props:4:"
}

@test "is_valid_packages_file: ignores commented-out PackageVersion lines, like the reader does" {
    printf '<Project>\n  <ItemGroup>\n    <!-- <PackageVersion Version="1" Include="Ignored" /> -->\n  </ItemGroup>\n</Project>\n' \
        > "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "is_valid_packages_file '$BATS_TEST_TMPDIR/Directory.Packages.props'"
    assert_success
}

@test "_props_line_in_section: bug-exits on an invalid section, naming argument 1 and its value" {
    run _up "declare in_shared=false; _props_line_in_section bogus '<PackageVersion Include=\"A\" Version=\"1.0.0\" />' in_shared"
    assert_failure "$err_argument_value"
    assert_output --partial "requires argument 1, the section to match, to be 'shared' or 'repo' (provided 'bogus')"
}

@test "set_package_version: rewrites only the version of the matching line in the repo section" {
    _props_fixture "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "set_package_version '$BATS_TEST_TMPDIR/Directory.Packages.props' repo vm2.Ulid 1.0.8; cat '$BATS_TEST_TMPDIR/Directory.Packages.props'"
    assert_success
    assert_output --partial 'Include="vm2.Ulid" Version="1.0.8"'
    assert_output --partial 'Include="vm2.TestUtilities" Version="2.1.5"'
}

@test "set_package_version: matches the ID case-insensitively and keeps the casing in the file" {
    _props_fixture "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "set_package_version '$BATS_TEST_TMPDIR/Directory.Packages.props' shared VM2.TESTUTILITIES 2.2.0; cat '$BATS_TEST_TMPDIR/Directory.Packages.props'"
    assert_success
    assert_output --partial 'Include="vm2.TestUtilities" Version="2.2.0"'
}

@test "set_package_version: never edits a package that is in the other section" {
    _props_fixture "$BATS_TEST_TMPDIR/Directory.Packages.props"
    run _up "set_package_version '$BATS_TEST_TMPDIR/Directory.Packages.props' repo vm2.TestUtilities 2.2.0"
    assert_failure "$err_logic_error"
    run cat "$BATS_TEST_TMPDIR/Directory.Packages.props"
    assert_output --partial 'Include="vm2.TestUtilities" Version="2.1.5"'
}

# --- query_package_versions (fake dotnet) -----------------------------------------------------------

_fake_dotnet() {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/dotnet" <<'FAKE'
#!/usr/bin/env bash
cat <<'JSON'
{"version":2,"problems":[],"searchResult":[
 {"sourceName":"nuget.org","packages":[{"id":"vm2.Ulid","version":"1.0.7"},{"id":"vm2.Ulid","version":"1.0.8-preview.1"}]},
 {"sourceName":"github.vm2","packages":[{"id":"vm2.ulid","version":"1.0.9"}]}
]}
JSON
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/dotnet"
}

@test "query_package_versions: collects the versions of the package from all sources, matching the ID case-insensitively" {
    _fake_dotnet
    run env PATH="$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" HOME="$HOME" bash -c "
        export PATH='$BATS_TEST_TMPDIR/bin':\"\$PATH\"
        source '$lib_dir/core.sh' --no-trap >/dev/null 2>&1
        source '$_src_dir/update-packages.functions.sh'
        declare -a found=(); query_package_versions vm2.Ulid found; printf '%s\\n' \"\${found[@]}\"
    "
    assert_success
    assert_output --partial "1.0.7"
    assert_output --partial "1.0.8-preview.1"
    assert_output --partial "1.0.9"
}

# --- refresh_repo_lock_files (temporary git repo, fake dotnet) ----------------------------------------

_lock_repo() {
    local _repo="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$_repo/src/App" "$BATS_TEST_TMPDIR/bin"
    echo '<Solution />' > "$_repo/repo.slnx"
    echo '<Project />' > "$_repo/src/App/App.csproj"
    echo '{"version":1,"old":true}' > "$_repo/src/App/packages.lock.json"
    make_sandbox_repo --message init "$_repo"
    # Mirrors real 'dotnet restore <solution>' (as called by dotnet_restore): it regenerates a lock file only for a
    # project that still exists, never for one whose project was removed. Every restored solution is logged, so the
    # tests can check which ones were restored.
    cat > "$BATS_TEST_TMPDIR/bin/dotnet" <<'FAKE'
#!/usr/bin/env bash
[[ $1 == restore ]] || exit 0
echo "$2" >> "${BATS_TEST_TMPDIR:-/tmp}/restored.txt"
case $2 in
    *.slnx|*.sln ) _app="$(dirname "$2")/src/App" ;;   # the solution lists src/App/App.csproj
    *.csproj     ) _app=$(dirname "$2") ;;              # a single project: its lock file goes next to it
esac
[[ -f $_app/App.csproj ]] && echo '{"version":1,"regenerated":true}' > "$_app/packages.lock.json"
exit 0
FAKE
    chmod +x "$BATS_TEST_TMPDIR/bin/dotnet"
}

_refresh() {
    run env PATH="$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" HOME="$HOME" BATS_TEST_TMPDIR="$BATS_TEST_TMPDIR" bash -c "
        export PATH='$BATS_TEST_TMPDIR/bin':\"\$PATH\"
        source '$lib_dir/core.sh' --no-trap >/dev/null 2>&1
        source '$_src_dir/update-packages.functions.sh'
        ${REFRESH_DRY_RUN:+set_dry_run}
        refresh_repo_lock_files '$BATS_TEST_TMPDIR/repo'
    "
}

@test "refresh_repo_lock_files: restores every project, nested ones included, and not the solution" {
    _lock_repo
    mkdir -p "$BATS_TEST_TMPDIR/repo/tests/T"
    echo '<Project />' > "$BATS_TEST_TMPDIR/repo/tests/T/T.csproj"
    _refresh
    assert_success
    # find_files_by_precedence does not sort, so neither does the restore order: compare as a set
    run sort "$BATS_TEST_TMPDIR/restored.txt"
    assert_output "$BATS_TEST_TMPDIR/repo/src/App/App.csproj"$'\n'"$BATS_TEST_TMPDIR/repo/tests/T/T.csproj"
    run cat "$BATS_TEST_TMPDIR/repo/src/App/packages.lock.json"
    assert_output --partial '"regenerated":true'
}

@test "refresh_repo_lock_files: skips projects under 'templates', 'bin', and 'obj' directories" {
    _lock_repo
    mkdir -p "$BATS_TEST_TMPDIR/repo/templates/T/content/src/P" "$BATS_TEST_TMPDIR/repo/src/App/bin" "$BATS_TEST_TMPDIR/repo/src/App/obj"
    echo '<Project />' > "$BATS_TEST_TMPDIR/repo/templates/T/content/src/P/P.csproj"
    echo '<Project />' > "$BATS_TEST_TMPDIR/repo/src/App/bin/Copied.csproj"
    echo '<Project />' > "$BATS_TEST_TMPDIR/repo/src/App/obj/Generated.csproj"
    _refresh
    assert_success
    run cat "$BATS_TEST_TMPDIR/restored.txt"
    assert_output "$BATS_TEST_TMPDIR/repo/src/App/App.csproj"
}

@test "refresh_repo_lock_files: fails with err_not_found, restoring nothing, when the repository has no projects" {
    _lock_repo
    rm "$BATS_TEST_TMPDIR/repo/src/App/App.csproj"
    _refresh
    assert_failure "$err_not_found"
    [[ ! -e "$BATS_TEST_TMPDIR/restored.txt" ]]
}

@test "refresh_repo_lock_files: in dry-run mode, restores nothing and reports the restore" {
    _lock_repo
    REFRESH_DRY_RUN=1 _refresh
    assert_success
    assert_output --partial "dry-run\$ dotnet restore"
    run cat "$BATS_TEST_TMPDIR/repo/src/App/packages.lock.json"
    assert_output '{"version":1,"old":true}'
    [[ ! -e "$BATS_TEST_TMPDIR/restored.txt" ]]
}

@test "refresh_repo_lock_files: regenerates the lock file in place and commits nothing" {
    _lock_repo
    _refresh
    assert_success
    run git -C "$BATS_TEST_TMPDIR/repo" log --oneline
    refute_output --partial "refresh packages.lock.json"
    run cat "$BATS_TEST_TMPDIR/repo/src/App/packages.lock.json"
    assert_output --partial '"regenerated":true'
}

@test "refresh_repo_lock_files: regenerates lock files even when they had uncommitted changes" {
    _lock_repo
    echo '{"local-edit":true}' > "$BATS_TEST_TMPDIR/repo/src/App/packages.lock.json"
    _refresh
    assert_success
    run cat "$BATS_TEST_TMPDIR/repo/src/App/packages.lock.json"
    assert_output --partial '"regenerated":true'
}

@test "refresh_repo_lock_files: a repository without lock files is left without any" {
    _lock_repo
    # Replace the project with one that does not use a lock file (the fake 'dotnet' writes one only for App.csproj):
    # deleting every project instead would now fail with err_not_found -- see the test above.
    git -C "$BATS_TEST_TMPDIR/repo" rm -q -r src/App
    mkdir -p "$BATS_TEST_TMPDIR/repo/src/Lib" && echo '<Project />' > "$BATS_TEST_TMPDIR/repo/src/Lib/Lib.csproj"
    git -C "$BATS_TEST_TMPDIR/repo" add -A && git -C "$BATS_TEST_TMPDIR/repo" commit -q -m "a project without a lock file"
    _refresh
    assert_success
    run git -C "$BATS_TEST_TMPDIR/repo" status --porcelain
    assert_output ""
}
