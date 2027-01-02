#!/usr/bin/env bats
# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Val Melamed

# Characterization tests for scripts/bash/src/setup-repo.functions.sh, as it behaves TODAY.
#
# Most functions in this file mutate GitHub repository state (settings, secrets, branch
# protection) via 'gh api'/'gh variable'/'gh secret' calls. None of that ever touches a real
# GitHub repository here: every test fakes 'gh' on $PATH -- either a generic call-logger
# (_install_fake_gh_logger, for tests that only care what gh was invoked with) or a small
# per-test script that also returns canned JSON/text for the "current state" reads these
# functions do before deciding what (if anything) to PATCH/PUT/POST/set/delete.

bats_require_minimum_version 1.5.0

load '../libs/bats-support/load'
load '../libs/bats-assert/load'
load '../helpers/setup'

# ShellCheck can't see that '../helpers/setup' transplants these into this file's scope at load
# time. '-g' is required (see feedback_bats_declare_g_readonly memory for the root cause).
declare -gx lib_dir
declare -gx failure
declare -gx err_argument_value
declare -gx err_invalid_arguments
declare -gx secret_placeholder
declare -gx err_invalid_nameref
declare -gx err_logic_error
declare -gx err_missing_argument
declare -gx err_tool_error
declare -gx err_access_denied
declare -gx err_not_found

_src_dir="$(cd "$lib_dir/../src" && pwd)"

_sr() {
    local _path="${2:-/usr/bin:/bin}"
    local _gh_call_log="${3:-}"
    env -i HOME="$HOME" PATH="$_path" GH_CALL_LOG="$_gh_call_log" bash -c "
        source '$lib_dir/core.sh' --no-trap > /dev/null 2>&1
        source '$_src_dir/setup-repo.defaults.sh'
        source '$_src_dir/setup-repo.functions.sh'
        source '$_src_dir/setup-repo.configure.sh'
        $1
    "
}

# Fake 'gh' that logs every invocation (one per line, args joined with spaces) to
# $GH_CALL_LOG and exits with $FAKE_GH_EXIT (default 0), for tests that only care about
# *what* gh was called with rather than any particular canned response.
_install_fake_gh_logger() {
    local _bindir="$1"
    mkdir -p "$_bindir"
    cat > "$_bindir/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
exit "${FAKE_GH_EXIT:-0}"
EOF
    chmod +x "$_bindir/gh"
}

_install_fake_gh_apps() {
    local _bindir="$1" _actions_id="${2:-15368}" _dependabot_id="${3:-29110}" _codespaces_id="${4:-231849}"
    mkdir -p "$_bindir"
    cat > "$_bindir/gh" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == *"apps/github-actions"* ]]; then echo "$_actions_id"; exit 0; fi
if [[ "\$*" == *"apps/dependabot"* ]]; then echo "$_dependabot_id"; exit 0; fi
if [[ "\$*" == *"apps/codespaces"* ]]; then echo "$_codespaces_id"; exit 0; fi
exit 1
EOF
    chmod +x "$_bindir/gh"
}

# =====================================================================================
# initialize_gh_paths()
# =====================================================================================

@test "initialize_gh_paths: bug-exits (accumulating both) when repo and branch_protection_rs_name are unset" {
    run _sr "initialize_gh_paths"
    assert_failure "$err_logic_error"
    assert_output --partial "requires the variable 'repo' to be set"
    assert_output --partial "requires the variable 'branch_protection_rs_name' to be set"
}

@test "initialize_gh_paths: derives and freezes all path_* variables from repo" {
    run _sr "repo='acme/myrepo'
             branch_protection_rs_name='main protection'
             initialize_gh_paths
             declare -p path_repo path_permissions path_rulesets path_actions_secrets path_dependabot_secrets path_vars"
    assert_success
    assert_output --partial 'path_repo="repos/acme/myrepo"'
    assert_output --partial 'path_permissions="repos/acme/myrepo/actions/permissions/workflow"'
    assert_output --partial 'path_rulesets="repos/acme/myrepo/rulesets"'
    assert_output --partial 'path_actions_secrets="repos/acme/myrepo/actions/secrets"'
    assert_output --partial 'path_dependabot_secrets="repos/acme/myrepo/dependabot/secrets"'
    assert_output --partial 'path_vars="repos/acme/myrepo/actions/variables"'
}

# =====================================================================================
# initialize_jq_queries()
# =====================================================================================

@test "initialize_jq_queries: bug-exits when branch_protection_rs_name is unset" {
    run _sr "initialize_jq_queries"
    assert_failure "$err_logic_error"
    assert_output --partial "requires the variable 'branch_protection_rs_name' to be set"
}

@test "initialize_jq_queries: bug-exits when actions_app_id is not positive" {
    run _sr "branch_protection_rs_name='x'; actions_app_id=0; initialize_jq_queries"
    assert_failure "$err_logic_error"
    assert_output --partial "requires the variable 'actions_app_id' to be set to a valid ID"
}

@test "initialize_jq_queries: embeds the ruleset name and app IDs into the generated jq query strings" {
    run _sr "branch_protection_rs_name='main protection'
             actions_app_id=15368
             initialize_jq_queries
             declare -p jq_ruleset_id jq_status_checks"
    assert_success
    assert_output --partial 'main protection'
    assert_output --partial '15368'
}

# =====================================================================================
# resolve_github_app_ids()
# =====================================================================================

@test "resolve_github_app_ids: resolves and freezes all three app IDs" {
    _install_fake_gh_apps "$BATS_TEST_TMPDIR/bin"
    run _sr "resolve_github_app_ids; declare -p actions_app_id dependabot_app_id codespaces_app_id" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial 'actions_app_id="15368"'
    assert_output --partial 'dependabot_app_id="29110"'
    assert_output --partial 'codespaces_app_id="231849"'
}

@test "resolve_github_app_ids: warns when a resolved app ID differs from the well-known expected value" {
    _install_fake_gh_apps "$BATS_TEST_TMPDIR/bin" 99999
    run _sr "resolve_github_app_ids" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial "Unexpected GitHub Actions app ID: 99999 (expected 15368)"
}

@test "resolve_github_app_ids: exits with accumulated errors when the API calls fail" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/gh"
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "resolve_github_app_ids" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_failure "$err_tool_error"
    assert_output --partial "Failed to resolve the app ID of GitHub Actions"
    assert_output --partial "Failed to resolve the app ID of Dependabot"
    assert_output --partial "Failed to resolve the app ID of Codespaces"
}

# =====================================================================================
# list_required_checks()
# =====================================================================================

@test "list_required_checks: extracts the gate job's display name from CI.yaml and freezes required_checks" {
    cat > "$BATS_TEST_TMPDIR/ci.yaml" <<'EOF'
jobs:
  build:
    name: Build
  postrun-ci:
    name: Postrun-CI
EOF
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/yq" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"keys[]"* ]]; then echo "postrun-ci"; exit 0; fi
if [[ "$*" == *".jobs.postrun-ci.name"* ]]; then echo "Postrun-CI"; exit 0; fi
exit 1
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/yq"
    run _sr "ci_yaml='$BATS_TEST_TMPDIR/ci.yaml'; list_required_checks; declare -p required_checks" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial 'required_checks=([0]="Postrun-CI")'
}

@test "list_required_checks: a gate job name given as an expression registers its final '|| <name>' literal" {
    # The canonical CI.yaml renames the gate job in the push run, so only the pull_request run reports the required check
    echo "jobs: {}" > "$BATS_TEST_TMPDIR/ci.yaml"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/yq" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"keys[]"* ]]; then echo "postrun-ci"; exit 0; fi
if [[ "$*" == *".jobs.postrun-ci.name"* ]]; then echo "\${{ github.event_name == 'push' && 'Postrun-CI (push)' || 'Postrun-CI' }}"; exit 0; fi
exit 1
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/yq"
    run _sr "ci_yaml='$BATS_TEST_TMPDIR/ci.yaml'; list_required_checks; declare -p required_checks" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial 'required_checks=([0]="Postrun-CI")'
}

@test "list_required_checks: a gate job name expression without a final '|| <name>' literal is an error, not a guess" {
    echo "jobs: {}" > "$BATS_TEST_TMPDIR/ci.yaml"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/yq" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"keys[]"* ]]; then echo "postrun-ci"; exit 0; fi
if [[ "$*" == *".jobs.postrun-ci.name"* ]]; then echo "\${{ format('Postrun-CI-{0}', github.event_name) }}"; exit 0; fi
exit 1
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/yq"
    run _sr "ci_yaml='$BATS_TEST_TMPDIR/ci.yaml'; list_required_checks" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_failure
    assert_output --partial "must be a single expression ending with"
}

@test "list_required_checks: a literal prefix or suffix around the expression is an error, not the bare literal" {
    # regression (Copilot, vm2.DevOps #54): 'Gate ${{ … || 'Postrun-CI' }}' evaluates to 'Gate Postrun-CI', so registering
    # 'Postrun-CI' would require a check that this job never reports
    echo "jobs: {}" > "$BATS_TEST_TMPDIR/ci.yaml"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    for _name in "Gate \${{ github.event_name == 'push' && 'A' || 'Postrun-CI' }}" \
                 "\${{ github.event_name == 'push' && 'A' || 'Postrun-CI' }} gate"; do
        cat > "$BATS_TEST_TMPDIR/bin/yq" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == *"keys[]"* ]]; then echo "postrun-ci"; exit 0; fi
if [[ "\$*" == *".jobs.postrun-ci.name"* ]]; then printf '%s\n' "$(printf '%s' "$_name" | sed 's/[$]/\\$/g')"; exit 0; fi
exit 1
EOF
        chmod +x "$BATS_TEST_TMPDIR/bin/yq"
        run _sr "ci_yaml='$BATS_TEST_TMPDIR/ci.yaml'; list_required_checks" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
        assert_failure
        assert_output --partial "must be a single expression ending with"
    done
}

@test "list_required_checks: no gate job in CI.yaml is a silent no-op (e.g. vm2.DevOps itself has none yet), not an error" {
    echo "jobs: {}" > "$BATS_TEST_TMPDIR/ci.yaml"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/yq" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == *"keys[]"* ]]; then exit 0; fi
exit 1
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/yq"
    run _sr "ci_yaml='$BATS_TEST_TMPDIR/ci.yaml'; list_required_checks; declare -p required_checks" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial 'required_checks=()'
}

@test "list_required_checks: fails when the gate job's keys[] lookup itself fails" {
    echo "jobs: {}" > "$BATS_TEST_TMPDIR/ci.yaml"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/yq"
    chmod +x "$BATS_TEST_TMPDIR/bin/yq"
    run _sr "set -o pipefail; ci_yaml='$BATS_TEST_TMPDIR/ci.yaml'; list_required_checks" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_failure "$err_tool_error"
    assert_output --partial "Failed to parse the gate job from"
}

# =====================================================================================
# initialize_branch_protection_rs_id()
# =====================================================================================

@test "initialize_branch_protection_rs_id: bug-exits when preconditions (name, path_rulesets) are unset" {
    run _sr "initialize_branch_protection_rs_id"
    assert_failure "$err_logic_error"
}

@test "initialize_branch_protection_rs_id: resolves and freezes the ruleset ID and derived path when found" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/usr/bin/env bash\necho 42\n' > "$BATS_TEST_TMPDIR/bin/gh"
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "branch_protection_rs_name='main protection'
             path_rulesets='repos/a/b/rulesets'
             jq_ruleset_id='.id'
             initialize_branch_protection_rs_id
             echo \"RC=\$?\"
             declare -p branch_protection_rs_id path_branch_protection_ruleset" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial "RC=0"
    assert_output --partial 'branch_protection_rs_id="42"'
    assert_output --partial 'path_branch_protection_ruleset="repos/a/b/rulesets/42"'
}

@test "initialize_branch_protection_rs_id: returns failure without re-querying when already initialized" {
    run _sr "branch_protection_rs_name='main protection'
             path_rulesets='repos/a/b/rulesets'
             branch_protection_rs_id=42
             initialize_branch_protection_rs_id
             echo \"RC=\$?\""
    assert_success
    assert_output --partial "RC=0"
}

@test "initialize_branch_protection_rs_id: returns failure (sentinel, not err_logic_error) when the ruleset does not exist yet" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/gh"
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "branch_protection_rs_name='main protection'
             path_rulesets='repos/a/b/rulesets'
             jq_ruleset_id='.id'
             initialize_branch_protection_rs_id
             echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin"
    assert_success
    assert_output --partial "RC=1"
}

# =====================================================================================
# set_var() / set_secret() / delete_secret()
# =====================================================================================

@test "set_var: bug-exits with the wrong argument count" {
    run _sr "set_var FOO"
    assert_failure "$err_invalid_arguments"
}

@test "set_var: bug-exits on an empty value, instead of calling 'gh variable set' (regression: hung reading stdin)" {
    # 'gh variable set NAME --body ""' reads the value from stdin, and 'execute --quiet' hides its prompt.
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; set_var FOO ''" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_failure "$err_argument_value"
    assert_output --partial "requires argument 2, the variable value, to be non-empty"
    assert [ ! -e "$BATS_TEST_TMPDIR/calls.log" ]
}

@test "set_var: bug-exits on an empty variable name" {
    run _sr "set_var '' bar"
    assert_failure "$err_argument_value"
}

@test "set_var: calls 'gh variable set' with the name, value, and target repo" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; set_var FOO bar; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "RC=0"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output "variable set FOO --body bar -R acme/myrepo"
}

@test "set_var: warns and returns err_tool_error when the gh call fails" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; FAKE_GH_EXIT=1 set_var FOO bar; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "Failed to create or assign a value to the variable FOO"
    assert_output --partial "RC=$err_tool_error"
}

@test "set_secret: bug-exits with the wrong argument count" {
    run _sr "set_secret NAME value"
    assert_failure "$err_invalid_arguments"
}

@test "set_secret: bug-exits on an empty secret name" {
    run _sr "set_secret '' value actions"
    assert_failure "$err_argument_value"
    assert_output --partial "requires argument 1, the secret name, to be non-empty"
}

@test "set_secret: bug-exits on an empty value, instead of calling 'gh secret set' (regression: hung reading stdin)" {
    # like 'gh variable set', 'gh secret set NAME --body ""' reads the value from stdin
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; set_secret NAME '' actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_failure "$err_argument_value"
    assert_output --partial "requires argument 2, the secret value, to be non-empty"
    assert [ ! -e "$BATS_TEST_TMPDIR/calls.log" ]
}

@test "set_secret: warns and returns err_tool_error when the gh call fails, without printing the secret" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; FAKE_GH_EXIT=1 set_secret NUGET_API_KEY topsecret actions; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "Failed to set secret NUGET_API_KEY for Actions"
    assert_output --partial "RC=$err_tool_error"
    refute_output --partial "topsecret"
}

@test "set_secret: in a dry run, shows the placeholder instead of the secret and does not call gh" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; set_dry_run; set_secret NUGET_API_KEY topsecret actions; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "RC=0"
    # execute prints the dry-run command with '%q'; under the C locale of '_sr' (env -i), that escapes the non-ASCII placeholder
    local _quoted_placeholder
    LC_ALL=C printf -v _quoted_placeholder '%q' "$secret_placeholder"
    assert_output --partial "dry-run$ gh secret set NUGET_API_KEY --body $_quoted_placeholder --app actions --repo acme/myrepo"
    refute_output --partial "topsecret"
    assert [ ! -e "$BATS_TEST_TMPDIR/calls.log" ]
}

@test "set_secret: bug-exits when the app is not a recognized value" {
    run _sr "set_secret NAME value bogus-app"
    assert_failure "$err_argument_value"
}

@test "set_secret: leaves no copy of the secret value in the caller's scope (regression: global __value)" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'
             set_secret NUGET_API_KEY topsecret actions
             [[ -v __value ]] && echo 'LEAKED' || echo 'NOT_LEAKED'" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "NOT_LEAKED"
    refute_output --partial "topsecret"
}

@test "set_secret: calls 'gh secret set' with the name, value, app, and repo" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; set_secret NUGET_API_KEY topsecret actions; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "RC=0"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output "secret set NUGET_API_KEY --body topsecret --app actions --repo acme/myrepo"
}

@test "delete_secret: bug-exits when the app is not a recognized value" {
    run _sr "delete_secret NAME bogus-app"
    assert_failure "$err_argument_value"
}

@test "delete_secret: calls 'gh secret delete' with the name, app, and repo" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; delete_secret NUGET_API_KEY actions; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "RC=0"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output "secret delete NUGET_API_KEY --app actions --repo acme/myrepo"
}

@test "delete_secret: returns err_tool_error when the gh call fails" {
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'; FAKE_GH_EXIT=1 delete_secret NUGET_API_KEY actions; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "Failed to delete secret NUGET_API_KEY"
    assert_output --partial "RC=$err_tool_error"
}

# =====================================================================================
# configure_default_repo_settings() -- partial PATCH, diffs only
# =====================================================================================

@test "configure_default_repo_settings: PATCHes only the settings that differ from the defaults" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$*" != *"-X"* ]]; then
    echo '{"default_branch":"main","delete_branch_on_merge":true,"allow_squash_merge":true,"allow_merge_commit":false,"allow_rebase_merge":true,"allow_auto_merge":true,"has_issues":true,"has_wiki":false,"has_projects":false,"has_pull_requests":true,"pull_request_creation_policy":"all","visibility":"public"}' | jq -r 'to_entries[] | "\(.key)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_entries='to_entries[] | \"\(.key)=\(.value)\"'
             configure_default_repo_settings" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_line --index 1 "api -X PATCH repos/acme/myrepo -F allow_squash_merge=false"
    [[ $(wc -l < "$BATS_TEST_TMPDIR/calls.log") -eq 2 ]]
}

@test "configure_default_repo_settings: sends no PATCH at all when everything already matches" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$*" != *"-X"* ]]; then
    echo '{"default_branch":"main","delete_branch_on_merge":true,"allow_squash_merge":false,"allow_merge_commit":false,"allow_rebase_merge":true,"allow_auto_merge":true,"has_issues":true,"has_wiki":false,"has_projects":false,"has_pull_requests":true,"pull_request_creation_policy":"all","visibility":"public"}' | jq -r 'to_entries[] | "\(.key)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_entries='to_entries[] | \"\(.key)=\(.value)\"'
             configure_default_repo_settings" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    [[ $(wc -l < "$BATS_TEST_TMPDIR/calls.log") -eq 1 ]]
}

@test "configure_default_repo_settings: in a dry run, reads the settings and shows the PATCH without sending it" {
    # Regression: the PATCH was redirected with '2>"$noise_sink"', which also swallowed execute's dry-run line (stderr)
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$*" != *"-X"* ]]; then
    echo '{"default_branch":"main","delete_branch_on_merge":true,"allow_squash_merge":true,"allow_merge_commit":false,"allow_rebase_merge":true,"allow_auto_merge":true,"has_issues":true,"has_wiki":false,"has_projects":false,"has_pull_requests":true,"pull_request_creation_policy":"all","visibility":"public"}' | jq -r 'to_entries[] | "\(.key)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_entries='to_entries[] | \"\(.key)=\(.value)\"'
             set_dry_run
             configure_default_repo_settings" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "dry-run$ gh api -X PATCH repos/acme/myrepo -F allow_squash_merge=false"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output "api repos/acme/myrepo -q to_entries[] | \"\(.key)=\(.value)\""      # the query ran; the PATCH did not
}

# =====================================================================================
# configure_actions_permissions() -- full PUT, always all keys
# =====================================================================================

@test "configure_actions_permissions: always PUTs every key, even when values already match" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$*" != *"-X"* ]]; then
    echo '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":true}' | jq -r 'to_entries[] | "\(.key)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "path_permissions='repos/acme/myrepo/actions/permissions/workflow'
             jq_entries='to_entries[] | \"\(.key)=\(.value)\"'
             configure_actions_permissions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    # the fake gh reports the CURRENT value as true, deliberately different from the real
    # default (false, per default_repo_permissions) -- proving the PUT always uses the default,
    # not whatever the current value on GitHub happens to be.
    assert_output --partial "can_approve_pull_request_reviews=false"
    assert_output --partial "default_workflow_permissions=read"
}

@test "configure_actions_permissions: in a dry run, reads the permissions and shows the PUT without sending it" {
    # Regression: the PUT was redirected with '2>"$noise_sink"', which also swallowed execute's dry-run line (stderr)
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$*" != *"-X"* ]]; then
    echo '{"default_workflow_permissions":"read","can_approve_pull_request_reviews":true}' | jq -r 'to_entries[] | "\(.key)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "path_permissions='repos/acme/myrepo/actions/permissions/workflow'
             jq_entries='to_entries[] | \"\(.key)=\(.value)\"'
             set_dry_run
             configure_actions_permissions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "dry-run$ gh api -X PUT repos/acme/myrepo/actions/permissions/workflow"
    assert_output --partial "can_approve_pull_request_reviews=false"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "-X PUT"                                                    # the query ran; the PUT did not
}

# =====================================================================================
# configure_variables() -- non-interactive reconciliation
# =====================================================================================

@test "configure_variables: creates missing variables with their defaults, leaves existing ones untouched, and captures nuget_server" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$1 $2" == "api --paginate" ]]; then
    echo '{"variables":[{"name":"VERBOSE","value":"true"},{"name":"NUGET_SERVER","value":"github"}]}' | jq -r '.variables[] | "\(.name)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_vars='.variables[] | \"\(.name)=\(.value)\"'
             interactive_vars=false
             purge_vars=false
             configure_variables actions
             declare -p nuget_server" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial 'nuget_server="github"'
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "variable set VERBOSE"
    refute_output --partial "variable set NUGET_SERVER"
    assert_output --partial "variable set MINVERTAGPREFIX --body v -R acme/myrepo"
}

@test "configure_variables: creates a missing NUGET_USERNAME with its default when the NuGet server is 'nuget' (regression: empty value hung)" {
    # NUGET_USERNAME comes right after NUGET_SERVER in actions_vars_order. Reconciling NUGET_SERVER used to reset the
    # default of NUGET_USERNAME to '', and 'gh variable set NUGET_USERNAME --body ""' then waited for stdin.
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$1 $2" == "api --paginate" ]]; then
    echo '{"variables":[{"name":"NUGET_SERVER","value":"nuget"}]}' | jq -r '.variables[] | "\(.name)=\(.value)"'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_vars='.variables[] | \"\(.name)=\(.value)\"'
             interactive_vars=false
             purge_vars=false
             nuget_server=nuget
             configure_variables actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "variable set NUGET_SERVER"
    assert_output --partial "variable set NUGET_USERNAME --body valo -R acme/myrepo"
}

# Fake 'gh' for configure_variables: logs every call, and answers the variables-list call with the given
# 'NAME=VALUE' lines (the output of the jq filter in $jq_vars).
_install_fake_gh_vars() {
    local _bindir="$1"; shift
    mkdir -p "$_bindir"
    {
        echo '#!/usr/bin/env bash'
        echo 'echo "$*" >> "$GH_CALL_LOG"'
        echo 'if [[ "$1 $2" == "api --paginate" ]]; then'
        printf "    echo '%s'\n" "$@"
        echo 'fi'
        echo 'exit 0'
    } > "$_bindir/gh"
    chmod +x "$_bindir/gh"
}

@test "configure_variables: restores NUGET_USERNAME's default when the NuGet server switches from 'github' to 'nuget'" {
    # '$nuget_server' is 'github', so get_vars_defaults drops NUGET_USERNAME; the repository's NUGET_SERVER is 'nuget',
    # so reconciling it must put NUGET_USERNAME back, with its table default -- not skip it, and not set it to ''.
    _install_fake_gh_vars "$BATS_TEST_TMPDIR/bin" "NUGET_SERVER=nuget"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_vars='unused by the fake'
             interactive_vars=false
             purge_vars=false
             nuget_server=github
             configure_variables actions
             declare -p nuget_server" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial 'nuget_server="nuget"'
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "variable set NUGET_USERNAME --body valo -R acme/myrepo"
}

@test "configure_variables: does not purge an existing NUGET_USERNAME when the NuGet server switches from 'github' to 'nuget'" {
    _install_fake_gh_vars "$BATS_TEST_TMPDIR/bin" "NUGET_SERVER=nuget" "NUGET_USERNAME=someone"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_vars='unused by the fake'
             interactive_vars=false
             purge_vars=true
             nuget_server=github
             configure_variables actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "variable delete NUGET_USERNAME"
    refute_output --partial "variable set NUGET_USERNAME"
}

@test "configure_variables: purges NUGET_USERNAME when the NuGet server switches from 'nuget' to 'github'" {
    # the other direction: GitHub Packages authenticates with the token, so NUGET_USERNAME is obsolete
    _install_fake_gh_vars "$BATS_TEST_TMPDIR/bin" "NUGET_SERVER=github" "NUGET_USERNAME=someone"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_vars='unused by the fake'
             interactive_vars=false
             purge_vars=true
             nuget_server=nuget
             configure_variables actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "variable delete NUGET_USERNAME"
}

@test "configure_variables: with --quiet --interactive-vars, keeps the existing values and creates the missing ones with their defaults" {
    # quiet mode answers every prompt with its default: the current value of an existing variable, the table default of
    # a missing one. Regression (Copilot): enter_value used to leave the output variable unassigned in quiet mode, so
    # set_var got an empty value; and a value left over from the previous prompt must not carry over to the next one.
    _install_fake_gh_vars "$BATS_TEST_TMPDIR/bin" "MINVERTAGPREFIX=ver" "NUGET_SERVER=nuget"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_vars='unused by the fake'
             interactive_vars=true
             purge_vars=false
             nuget_server=nuget
             set_quiet
             configure_variables actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "variable set MINVERTAGPREFIX"
    refute_output --partial "variable set NUGET_SERVER"
    assert_output --partial "variable set MINVERDEFAULTPRERELEASEIDENTIFIERS --body preview.0 -R acme/myrepo"
    assert_output --partial "variable set NUGET_USERNAME --body valo -R acme/myrepo"
    assert_output --partial "variable set VERBOSE --body false -R acme/myrepo"
}

# =====================================================================================
# configure_secrets() -- presence-only reconciliation, NUGET_API_KEY special case
# =====================================================================================

@test "configure_secrets: bug-exits on an unrecognized application name" {
    run _sr "configure_secrets bogus-app"
    assert_failure "$err_argument_value"
}

@test "configure_secrets: deletes NUGET_API_KEY when it exists and the NuGet server is 'nuget', warns for missing secrets, and leaves other existing ones alone" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$1 $2" == "api --paginate" ]]; then
    echo '{"secrets":[{"name":"NUGET_API_KEY"},{"name":"CODECOV_TOKEN"}]}' | jq -r '.secrets[] | .name'
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_secret_names='.secrets[] | .name'
             interactive_secrets=false
             nuget_server=nuget
             configure_secrets actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "Create secret: RELEASE_PAT"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "secret delete NUGET_API_KEY --app actions --repo acme/myrepo"
    refute_output --partial "secret set"
}

@test "configure_secrets: returns the failure of the secrets-list API call without reconciling anything (regression: lost exit status)" {
    # The fake prints a partial list before failing. When the list was read through a process substitution, the
    # failure was lost and the partial list was reconciled anyway -- NUGET_API_KEY would be deleted, RELEASE_PAT
    # reported missing -- so any of those here means the exit status of the list call is being dropped again.
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$1 $2" == "api --paginate" ]]; then
    printf '%s\n' NUGET_API_KEY CODECOV_TOKEN
    echo "HTTP 403: Resource not accessible by integration" >&2
    exit 7
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_secret_names='.secrets[] | .name'
             interactive_secrets=false
             nuget_server=nuget
             configure_secrets actions; echo RC=\$?" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "Failed to retrieve the list of secrets"
    assert_output --partial "RC=$err_access_denied"     # the fake answers HTTP 403
    refute_output --partial "Create secret:"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "secret delete"
    refute_output --partial "secret set"
}

# Fake 'gh' for the interactive configure_secrets tests: lists all the actions secrets (so each prompt defaults to the
# placeholder), logs every call, and fails 'gh secret set' with $FAKE_SET_EXIT (default 0).
_install_fake_gh_secrets() {
    local _bindir="$1"
    mkdir -p "$_bindir"
    cat > "$_bindir/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$1 $2" == "api --paginate" ]]; then
    printf '%s\n' RELEASE_PAT REPORTGENERATOR_LICENSE CODECOV_TOKEN BENCHER_API_TOKEN BENCH_DISPATCH_PAT
    exit 0
fi
[[ "$1 $2" == "secret set" ]] && exit "${FAKE_SET_EXIT:-0}"
exit 0
EOF
    chmod +x "$_bindir/gh"
}

@test "configure_secrets: with --trace, never traces an entered secret, and restores tracing afterwards" {
    _install_fake_gh_secrets "$BATS_TEST_TMPDIR/bin"
    # a new value for the first secret (RELEASE_PAT); Enter (keep the existing value) for the other three (BENCH_DISPATCH_PAT
    # is not a default here, so it is not prompted for: the extra line is spare)
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_secret_names='unused by the fake'
             interactive_secrets=true
             purge_secrets=false
             nuget_server=nuget
             set_trace_enabled
             configure_secrets actions
             is_trace_enabled && echo 'TRACE_RESTORED' || echo 'TRACE_LOST'" \
        "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log" \
        < <(printf 'topsecret\n\n\n\n\n')
    assert_success
    assert_output --partial "TRACE_RESTORED"
    refute_output --partial "topsecret"
    # every secret was either set or kept: none is reported missing
    assert_output --partial "1 secret was set to a new value."
    assert_output --partial "3 secrets were not modified."
    refute_output --partial "Create secret:"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "secret set RELEASE_PAT --body topsecret --app actions --repo acme/myrepo"
}

@test "configure_secrets: restores tracing even when setting an entered secret fails" {
    _install_fake_gh_secrets "$BATS_TEST_TMPDIR/bin"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_secret_names='unused by the fake'
             interactive_secrets=true
             purge_secrets=false
             nuget_server=nuget
             set_trace_enabled
             FAKE_SET_EXIT=1 configure_secrets actions
             is_trace_enabled && echo 'TRACE_RESTORED' || echo 'TRACE_LOST'" \
        "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log" \
        < <(printf 'topsecret\n\n\n\n\n')
    assert_success
    assert_output --partial "Failed to set secret RELEASE_PAT"
    assert_output --partial "TRACE_RESTORED"
    refute_output --partial "topsecret"
}

@test "configure_secrets: with --quiet --interactive-secrets, keeps the existing secrets and reports only the missing ones" {
    # quiet mode answers every prompt with its default: the placeholder for an existing secret, '' for a missing one.
    # Regression: enter_value used to leave the output variable unassigned in quiet mode, so every secret, existing or
    # not, was reported as "Create secret".
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$1 $2" == "api --paginate" ]]; then
    printf '%s\n' RELEASE_PAT CODECOV_TOKEN BENCHER_API_TOKEN     # REPORTGENERATOR_LICENSE is missing
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "repo='acme/myrepo'
             path_repo='repos/acme/myrepo'
             jq_secret_names='unused by the fake'
             interactive_secrets=true
             purge_secrets=false
             nuget_server=nuget
             set_quiet
             configure_secrets actions" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "3 secrets were not modified."
    assert_output --partial "Create secret: REPORTGENERATOR_LICENSE."
    refute_output --partial "Create secret: RELEASE_PAT"
    refute_output --partial "Create secret: CODECOV_TOKEN"
    refute_output --partial "Create secret: BENCHER_API_TOKEN"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "secret set"
}

@test "configure_secrets: is a no-op when the given app has no configured secrets" {
    # 'codespaces' and 'dependabot' have empty '*_secrets_order's ('dependabot' again, since Dependabot no longer
    # updates NuGet packages and needs no GH_PACKAGES_TOKEN). Using an app that still has defaults would fall through
    # past the early return into the interactive enter_value() prompt loop, which spins forever reading EOF from this
    # harness's closed stdin.
    run _sr "purge_secrets=false
             nuget_server=nuget
             configure_secrets codespaces; echo RC=\$?"
    assert_success
    assert_output "RC=0"
}

@test "configure_secrets: still queries current secrets for an app with no defaults when --purge-secrets is set" {
    # The early return above is conditioned on 'not purging' as well as 'no defaults' -- when
    # purge_secrets is true, there could still be unknown/obsolete secrets on GitHub worth
    # listing and offering to delete, even though this app defines no secrets of its own.
    _install_fake_gh_logger "$BATS_TEST_TMPDIR/bin"
    run _sr "purge_secrets=true
             interactive_secrets=false
             nuget_server=nuget
             configure_secrets codespaces; echo RC=\$?" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/gh.log"
    assert_success
    assert_output --partial "RC=0"

    run cat "$BATS_TEST_TMPDIR/gh.log"
    assert_output --partial "codespaces/secrets"
}

# =====================================================================================
# configure_branch_protection() -- POST (new) vs PUT (existing ruleset)
# =====================================================================================

@test "configure_branch_protection: POSTs a new ruleset when none exists yet" {
    # configure_branch_protection() re-runs initialize_branch_protection_rs_id() at the end to
    # pick up the ID of the ruleset it just created, so the fake gh must start answering the
    # id lookup once the POST has actually happened -- otherwise the function's own final
    # return code (unrelated to what this test checks: the POST call itself) is a failure.
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "\$GH_CALL_LOG"
if [[ "\$*" == *"-q .id"* ]]; then
    [[ -f "$BATS_TEST_TMPDIR/created" ]] && echo 7
    exit 0
fi
if [[ "\$*" == *"-X POST"* ]]; then
    touch "$BATS_TEST_TMPDIR/created"
    cat > "$BATS_TEST_TMPDIR/body.json"
fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "branch_protection_rs_name='main protection'
             path_rulesets='repos/acme/myrepo/rulesets'
             jq_ruleset_id='.id'
             default_branch='main'
             declare -a required_checks=('Postrun-CI')
             actions_app_id=15368
             configure_branch_protection" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "Creating new ruleset"
    assert_output --partial "Configuring branch ruleset for 'main'"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "-X POST repos/acme/myrepo/rulesets"
    refute_output --partial "-X PUT"
    # the ruleset protects the default branch
    run cat "$BATS_TEST_TMPDIR/body.json"
    assert_output --partial '"include": ["refs/heads/main"]'
}

@test "configure_branch_protection: PUTs the existing ruleset by id when one is already found" {
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ "$*" == *"-q .id"* ]]; then echo 99; fi
exit 0
EOF
    chmod +x "$BATS_TEST_TMPDIR/bin/gh"
    run _sr "branch_protection_rs_name='main protection'
             path_rulesets='repos/acme/myrepo/rulesets'
             jq_ruleset_id='.id'
             default_branch='main'
             declare -a required_checks=('Postrun-CI')
             actions_app_id=15368
             configure_branch_protection" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_success
    assert_output --partial "Updating existing ruleset main protection (id: 99)"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "-X PUT repos/acme/myrepo/rulesets/99"
    refute_output --partial "-X POST"
}
# --- get_current_nuget_server --------------------------------------------------------------------------------------
# A fake 'gh' that answers every call with $FAKE_GH_OUT on stdout, $FAKE_GH_ERR on stderr, and the exit code $FAKE_GH_RC.
_install_fake_gh_answer() {
    mkdir -p "$1"
    cat > "$1/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
[[ -z ${FAKE_GH_OUT:-} ]] || printf '%s\n' "$FAKE_GH_OUT"
[[ -z ${FAKE_GH_ERR:-} ]] || printf '%s\n' "$FAKE_GH_ERR" >&2
exit "${FAKE_GH_RC:-0}"
GH
    chmod +x "$1/gh"
}

@test "get_current_nuget_server: takes the value of the repository's NUGET_SERVER variable" {
    _install_fake_gh_answer "$BATS_TEST_TMPDIR/bin"
    run _sr "repo_owner=acme; repo_name=myrepo; export FAKE_GH_OUT=github
             get_current_nuget_server; echo \"RC=\$? nuget_server=[\$nuget_server]\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "RC=0 nuget_server=[github]"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_output "api repos/acme/myrepo/actions/variables/NUGET_SERVER --jq .value"
}

@test "get_current_nuget_server: takes the default, without an error, when the variable does not exist (HTTP 404)" {
    # regression (Copilot): the capture-first rewrite treated the 404 of a missing variable as a failure
    _install_fake_gh_answer "$BATS_TEST_TMPDIR/bin"
    run _sr "repo_owner=acme; repo_name=myrepo
             export FAKE_GH_OUT='{\"message\":\"Not Found\",\"status\":\"404\"}' FAKE_GH_ERR='gh: Not Found (HTTP 404)' FAKE_GH_RC=1
             get_current_nuget_server; echo \"RC=\$? nuget_server=[\$nuget_server] default=[\$default_nuget_server] errors=\$(get_errors)\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "ERROR"
    assert_output --regexp 'RC=0 nuget_server=\[([^]]+)\] default=\[\1\] errors=0'
}

@test "get_current_nuget_server: reports and returns any other failure (e.g. HTTP 403)" {
    _install_fake_gh_answer "$BATS_TEST_TMPDIR/bin"
    run _sr "repo_owner=acme; repo_name=myrepo
             export FAKE_GH_OUT='{\"message\":\"Resource not accessible by integration\",\"status\":\"403\"}' FAKE_GH_RC=1
             get_current_nuget_server; echo \"RC=\$?\"" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
    assert_output --partial "Failed to read the variable 'NUGET_SERVER' of the repository 'acme/myrepo'."
    assert_output --partial "RC=$err_access_denied"
}

# --- get_dependabot_security / configure_dependabot_security -----------------------------------------

# Fake 'gh' for the two Dependabot security endpoints. $FAKE_ALERTS: 'on' (204) or 'off' (404, and then the security-updates
# endpoint answers 404 too); $FAKE_UPDATES: 'true' or 'false'; $FAKE_GH_RC_ALL: a non-zero exit code for every call (HTTP 403).
# Every call is logged to $GH_CALL_LOG.
_install_fake_gh_dependabot() {
    mkdir -p "$1"
    cat > "$1/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_CALL_LOG"
if [[ -n ${FAKE_GH_RC_ALL:-} ]]; then echo "gh: Resource not accessible by integration (HTTP 403)" >&2; exit "$FAKE_GH_RC_ALL"; fi
case "$*" in
    "api -X "* )                         exit 0 ;;
    *"/vulnerability-alerts"* )          [[ $FAKE_ALERTS == on ]] && exit 0
                                         echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
    *"/automated-security-fixes"* )      [[ $FAKE_ALERTS == on ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
                                         echo "$FAKE_UPDATES"; exit 0 ;;
esac
exit 0
EOF
    chmod +x "$1/gh"
}

# $1: FAKE_ALERTS, $2: FAKE_UPDATES, $3: the snippet
_dependabot() {
    _install_fake_gh_dependabot "$BATS_TEST_TMPDIR/bin"
    _sr "repo=acme/myrepo path_repo=repos/acme/myrepo
         export FAKE_ALERTS=$1 FAKE_UPDATES=$2 ${FAKE_GH_RC_ALL:+FAKE_GH_RC_ALL=$FAKE_GH_RC_ALL}
         $3" "$BATS_TEST_TMPDIR/bin:/usr/local/bin:/usr/bin:/bin" "$BATS_TEST_TMPDIR/calls.log"
}

@test "get_dependabot_security: reads the alerts (204 / 404) and the security updates ({\"enabled\": …})" {
    run _dependabot on false "declare a= u=; get_dependabot_security a u; echo \"RC=\$? alerts=\$a updates=\$u\""
    assert_output "RC=0 alerts=enabled updates=disabled"
    run _dependabot on true "declare a= u=; get_dependabot_security a u; echo \"RC=\$? alerts=\$a updates=\$u\""
    assert_output "RC=0 alerts=enabled updates=enabled"
}

@test "get_dependabot_security: with the alerts off (404), both are disabled, without an error" {
    run _dependabot off true "declare a= u=; get_dependabot_security a u; echo \"RC=\$? alerts=\$a updates=\$u errors=\$(get_errors)\""
    refute_output --partial "ERROR"
    assert_output "RC=0 alerts=disabled updates=disabled errors=0"
}

@test "get_dependabot_security: reports and returns any other failure (e.g. HTTP 403)" {
    FAKE_GH_RC_ALL=1 run _dependabot on false "declare a= u=; get_dependabot_security a u; echo \"RC=\$? alerts=[\$a] updates=[\$u]\""
    assert_output --partial "Failed to read the Dependabot alerts setting of 'acme/myrepo'."
    assert_output --partial "Failed to read the Dependabot security updates setting of 'acme/myrepo'."
    assert_output --partial "RC=$err_access_denied alerts=[] updates=[]"
}

@test "configure_dependabot_security: enables the alerts and disables the security updates, only where they differ" {
    run _dependabot off false "configure_dependabot_security"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    assert_line "api -X PUT repos/acme/myrepo/vulnerability-alerts"
    refute_output --partial "-X DELETE"

    rm -- "$BATS_TEST_TMPDIR/calls.log"
    run _dependabot on true "configure_dependabot_security"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "-X PUT"
    assert_line "api -X DELETE repos/acme/myrepo/automated-security-fixes"
}

@test "configure_dependabot_security: changes nothing when both are already as expected" {
    run _dependabot on false "configure_dependabot_security"
    assert_success
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "-X "
}

@test "configure_dependabot_security: in dry-run mode, shows the changes and makes none" {
    run _dependabot on true "set_dry_run; configure_dependabot_security"
    assert_success
    assert_output --partial "dry-run$ gh api -X DELETE repos/acme/myrepo/automated-security-fixes"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "-X "
}

@test "configure_dependabot_security: a failure to read the settings is a warning, and changes nothing" {
    FAKE_GH_RC_ALL=1 run _dependabot off true "configure_dependabot_security; echo RC=\$?"
    assert_output --partial "Skipped the Dependabot security settings"
    assert_output --partial "RC=0"
    run cat "$BATS_TEST_TMPDIR/calls.log"
    refute_output --partial "-X "
}
