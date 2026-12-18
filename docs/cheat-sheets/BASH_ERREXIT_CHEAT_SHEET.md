# Bash `set -e` (errexit) Cheat Sheet

A compact guide to when `set -e` stops a script, and when it silently does not. Every example was run with bash 5.3, under
`set -eo pipefail`, as at the top of the vm2.DevOps scripts.

Official reference: [The Set Builtin](https://www.gnu.org/software/bash/manual/html_node/The-Set-Builtin.html) (`-e`) in the
GNU Bash Reference Manual.

## 1. The Rule

With `set -e`, a command that fails (exits with a non-zero status) stops the script, **unless its status is being tested**.
`set -e` cannot tell a test from an action: for it, every "false" outside a test is a failure.

## 2. When a Failure Does **Not** Stop the Script

| # | Context                                        | Example                                   | What happens                                      |
|---|------------------------------------------------|-------------------------------------------|---------------------------------------------------|
| 1 | a condition                                    | `if cmd`, `elif cmd`, `while cmd`         | it is a test: `false` is an answer, not an error  |
| 2 | left of `&&` or `\|\|`                         | `a && b \|\| c`                           | only the **last** command of the list can stop it |
| 3 | after `!`                                      | `! cmd`                                   | never stops, whatever `cmd` returns               |
| 4 | a pipeline, all but the last command           | `false \| true`                           | ignored, **unless** `set -o pipefail` (we set it) |
| 5 | **anywhere** inside a function or `{ … }` that | `f \|\| rc=$?`                            | the whole body runs on past the failure; see 3.   |
|   | is called in one of the contexts above         | `confirm … && { cp …; next; } \|\| { … }` |                                                   |
| 6 | `local`, `declare`, `export` with `$( … )`     | `local x=$(false)`                        | the status is that of `local`: 0                  |
| 7 | inside `$( … )`, all but the last command      | `x=$(false; echo hi)`                     | `x=hi`, unless `shopt -s inherit_errexit`         |
| 8 | process substitution                           | `cat <(false)`                            | the status of `false` is lost completely          |

These **do** stop the script:

| Example                  | Why                                                             |
|--------------------------|-----------------------------------------------------------------|
| `true && false`          | `false` is the last command of the list                         |
| `false \|\| false`       | the same                                                        |
| `x=$(false)`             | a plain assignment takes the status of the command substitution |
| `false \| true`          | with `set -o pipefail`                                          |
| `[[ -f /no/such/file ]]` | a test outside a condition: "false" counts as a failure         |
| `((x++))` when `x` is 0  | see 4.                                                          |

## 3. A Function Runs Under Two Different Rules

The same function behaves differently depending on **how it is called**, and nothing in its own code tells which:

```bash
set -e
f() { false; echo "after false"; }

f || echo "failed"     # prints "after false"; 'f' returns 0 (the status of 'echo'): "failed" is never printed
f                      # the script stops at 'false', in the middle of 'f': nothing after it runs, not even a cleanup
```

In the first call the failure is **swallowed completely**: the caller tests the status, but the status is that of the last
command, not of the one that failed.

**The vm2 rule:** never rely on `set -e` inside a function. Check every step that can fail, and return the status yourself (see
"Chaining Fallible Steps with `with_error`" in `CLAUDE.md`):

```bash
cmd1                             || with_error _rc "$err_tool_error" "Failed to run 'cmd1'."
((_rc!=success)) || cmd2         || with_error _rc "$err_tool_error" "Failed to run 'cmd2'."
return "$_rc"
```

Then the function behaves the same however it is called, and in any `$( … )`. `set -e` stays a safety net for the steps that
were missed.

## 4. Arithmetic: `(( … ))` Is a Test

`(( … ))` is a command, and a command has only an exit status. As in C, `0` is false: the status is `1` when the expression is
`0`, and `0` otherwise. That is what makes `if ((x > 3))` and `while ((i--))` work, and it also stops the script:

| Example         | Result                                                                |
|-----------------|-----------------------------------------------------------------------|
| `x=0; ((x++))`  | **stops**: the value of `x++` is the old `x`, 0                       |
| `x=0; ((++x))`  | continues: the value is the new `x`, 1                                |
| `x=$((x * 0))`  | continues: an assignment, whatever the result                         |
| `((1 / 0))`     | **stops**: division by zero is an error                               |
| `((x = 2**63))` | continues, `x=-9223372036854775808`: bash does not detect an overflow |

Use `((++x))` for counters, and `x=$(( … ))` for arithmetic that is an action, not a test.

## 5. `pipefail` and SIGPIPE

With `set -o pipefail`, a pipeline fails when any of its commands fails, so a reader that stops early can fail the whole
pipeline: the writer dies from SIGPIPE, with status 141.

```bash
seq 1 1000000 | head -1      # prints 1, then stops the script with status 141
```

`grep -q` does the same: it stops reading at the first match. With a small input, the writer usually finishes before the reader
stops, so the failure comes and goes. When the reader may stop early, capture first, then read from the variable:

```bash
lines=$(seq 1 1000000)       || with_error _rc "$err_tool_error" "Failed to run 'seq'."
head -1 <<< "$lines"
```

## 6. The ERR Trap

The `ERR` trap (`on_err` in `core.sh`) follows the same rules as `set -e`: it stays silent in all the cases of section 2.

## Quick Rule of Thumb

**If a failure's status is tested anywhere up the call chain, `set -e` ignores it, and so does everything the tested function
calls.** Check what can fail explicitly; never count on `set -e` to do it.
