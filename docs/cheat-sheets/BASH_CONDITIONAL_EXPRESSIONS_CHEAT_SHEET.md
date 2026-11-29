# Bash Conditional Expressions Cheat Sheet

A compact guide to the tests of `[[ … ]]`, the conditional command used throughout the vm2.DevOps bash library. Verified with
bash 5.3; everything here works in bash 4.4 and later.

Official reference: [Bash Conditional Expressions](https://www.gnu.org/software/bash/manual/html_node/Bash-Conditional-Expressions.html)
in the GNU Bash Reference Manual.

- [Bash Conditional Expressions Cheat Sheet](#bash-conditional-expressions-cheat-sheet)
  - [1. The Three Test Commands](#1-the-three-test-commands)
  - [2. Strings](#2-strings)
  - [3. Numbers](#3-numbers)
  - [4. Variables](#4-variables)
  - [5. Files: Existence and Type](#5-files-existence-and-type)
  - [6. Files: Permissions and Attributes](#6-files-permissions-and-attributes)
  - [7. Files: Comparisons](#7-files-comparisons)
  - [8. Shell Options and Terminals](#8-shell-options-and-terminals)
  - [9. Combining Tests](#9-combining-tests)
  - [10. Pattern and Regex Matching](#10-pattern-and-regex-matching)
  - [11. `[ … ]` versus `[[ … ]]`](#11---versus---)
  - [12. Things That Bite](#12-things-that-bite)
  - [References](#references)

## 1. The Three Test Commands

| Command   | What it is                                     | Use it for                                      |
|:----------|:-----------------------------------------------|:------------------------------------------------|
| `[[ … ]]` | a bash keyword: no word splitting, no globbing | every string, file, and variable test           |
| `(( … ))` | arithmetic evaluation: true when non-zero      | numbers: `(( _rc == success ))`, `(( $# > 0 ))` |
| `[ … ]`   | the POSIX `test` command, a builtin            | only in `sh` scripts; never in vm2 bash code    |

All three set the exit status: `0` when the test is true, `1` when it is false, and `2` for a syntax error. Inside `[[ … ]]`
the right side of `==`, `!=`, and `=~` is a pattern; everything else is an ordinary word.

## 2. Strings

| Test        | True when                                                             | Case-sensitive?                         |
|:------------|:----------------------------------------------------------------------|:----------------------------------------|
| `-z $s`     | `$s` is empty (or unset)                                              | n/a                                     |
| `-n $s`     | `$s` is not empty. `[[ $s ]]` alone means the same                    | n/a                                     |
| `$a == $b`  | `$a` matches the **pattern** `$b`; quote `"$b"` to compare literally  | yes; not under `nocasematch`            |
| `$a = $b`   | the same as `==`                                                      | yes; not under `nocasematch`            |
| `$a != $b`  | `$a` does not match the pattern `$b`                                  | yes; not under `nocasematch`            |
| `$a =~ $re` | `$a` matches the extended regular expression `$re` (§10)              | yes; not under `nocasematch`            |
| `$a < $b`   | `$a` sorts before `$b` **in the current locale** (not a numeric test) | the locale decides; `nocasematch` never |
| `$a > $b`   | `$a` sorts after `$b`                                                 | the locale decides; `nocasematch` never |

Case sensitivity:

- **`==`, `=`, `!=`, `=~`** (and `case`) are case-sensitive by default. `shopt -s nocasematch` makes all of them
  case-insensitive, quoted (literal) right sides included: `[[ ABC == "abc" ]]` is then true.
- **`<` and `>`** ignore `nocasematch`, and they follow the collation order of `LC_COLLATE`. In `en_US.UTF-8`, `a` sorts
  before `B`, so `[[ a < B ]]` is true. In the `C` locale the order is the byte order (`A`–`Z` before `a`–`z`), so
  `[[ B < a ]]` is true. Set `LC_ALL=C` when the order matters.
- **For one case-insensitive comparison,** lowercase both sides instead of switching the option: `[[ ${a,,} == "${b,,}" ]]`.
  That is local, needs no `begin_scope`, and leaves the caller's `nocasematch` alone.

## 3. Numbers

| Test        | True when     | Arithmetic form |
|:------------|:--------------|:----------------|
| `$a -eq $b` | equal         | `(( a == b ))`  |
| `$a -ne $b` | not equal     | `(( a != b ))`  |
| `$a -lt $b` | less          | `(( a < b ))`   |
| `$a -le $b` | less/equal    | `(( a <= b ))`  |
| `$a -gt $b` | greater       | `(( a > b ))`   |
| `$a -ge $b` | greater/equal | `(( a >= b ))`  |

Inside `[[ … ]]` the operands of `-eq` and its siblings are **evaluated as arithmetic expressions**, exactly as in `(( … ))`:
`[[ x -eq 7 ]]` reads the variable `x`, and `[[ $s -eq 0 ]]` with `s='a[$(cmd)]'` **runs `cmd`**. Validate untrusted input
with `is_integer` (or `[[ $s =~ ^-?[0-9]+$ ]]`) before any arithmetic, whichever form you use. A leading `0` means octal:
`08` is an error.

## 4. Variables

Both take a **name**, not a value: `[[ -v x ]]`, or `[[ -v $name ]]` when `$name` holds the name.

| Test        | True when                                                                               |
|:------------|:----------------------------------------------------------------------------------------|
| `-v name`   | `name` is set: it has a value, even an empty one. Follows a nameref to its target       |
| `-v 1`      | the positional parameter `$1` exists (the vm2 argument checks: `[[ ! -v 1 \|\| … ]]`)   |
| `-v arr[2]` | element 2 of the array is set; `-v map[key]` for an associative array                   |
| `-v arr[@]` | the array has at least one element                                                      |
| `-R name`   | `name` is set and is a name reference (`declare -n`). Does **not** follow the reference |

What `-v` sees:

| Declaration             | `-v x` | Why                                                     |
|:------------------------|:-------|:--------------------------------------------------------|
| `x=''`                  | true   | set, to the empty string                                |
| `declare x`, `local x`  | false  | declared, but no value yet                              |
| `x=()`                  | false  | `-v x` means `-v x[0]`; use `-v x[@]` for "any element" |
| `x=([1]=a)`             | false  | no element 0; `-v x[@]` is true                         |
| `declare -n x=y`, `y=1` | true   | follows the nameref: it tests `y`                       |

`-R` is false for a nameref with no target yet (`declare -n x`): it is not "set". `declare -p x` still shows `declare -n x`.

## 5. Files: Existence and Type

Every test except `-h`/`-L` follows symbolic links.

| Test    | True when the path exists and is…                         |
|:--------|:----------------------------------------------------------|
| `-e $p` | anything (`-a $p` is an old synonym: do not use it)       |
| `-f $p` | a regular file                                            |
| `-d $p` | a directory                                               |
| `-h $p` | a symbolic link (`-L` is the same); true even if dangling |
| `-p $p` | a named pipe (FIFO)                                       |
| `-S $p` | a socket                                                  |
| `-b $p` | a block device                                            |
| `-c $p` | a character device (`/dev/null`)                          |
| `-s $p` | a file with a size greater than zero                      |

A dangling symbolic link fails `-e` and passes `-L`: `[[ -L $p && ! -e $p ]]` finds one.

## 6. Files: Permissions and Attributes

| Test    | True when the path exists and…                                 |
|:--------|:---------------------------------------------------------------|
| `-r $p` | the current process may read it                                |
| `-w $p` | the current process may write it                               |
| `-x $p` | the current process may execute it (for a directory: enter it) |
| `-O $p` | it is owned by the effective user ID                           |
| `-G $p` | it is owned by the effective group ID                          |
| `-u $p` | its set-user-ID bit is set                                     |
| `-g $p` | its set-group-ID bit is set                                    |
| `-k $p` | its sticky bit is set (`/tmp`)                                 |
| `-N $p` | it was modified since it was last read                         |

`-r`, `-w`, and `-x` ask the kernel (`access(2)`), so they account for ACLs, but not for a read-only mount. For `root`,
`-r` and `-w` are almost always true.

## 7. Files: Comparisons

| Test        | True when                                                                     |
|:------------|:------------------------------------------------------------------------------|
| `$a -nt $b` | `$a` is newer than `$b` (modification time), or `$a` exists and `$b` does not |
| `$a -ot $b` | `$a` is older than `$b`, or `$b` exists and `$a` does not                     |
| `$a -ef $b` | both name the same file (device and inode): hard links, symbolic links        |

## 8. Shell Options and Terminals

| Test         | True when                                                                               |
|:-------------|:----------------------------------------------------------------------------------------|
| `-o optname` | the `set -o` option is on: `[[ -o errexit ]]`, `[[ -o pipefail ]]`, `[[ -o xtrace ]]`   |
| `-t fd`      | file descriptor `fd` is open on a terminal: `[[ -t 0 ]]` (stdin), `[[ -t 1 ]]` (stdout) |

`-o` sees only the `set -o` options. For the `shopt` options use `shopt -q nocasematch`.

## 9. Combining Tests

| Form       | Meaning                                     |
|:-----------|:--------------------------------------------|
| `! expr`   | not                                         |
| `a && b`   | and; `b` is not evaluated when `a` is false |
| `a \|\| b` | or; `b` is not evaluated when `a` is true   |
| `( expr )` | grouping (no subshell inside `[[ … ]]`)     |

**Inside `[[ … ]]`, `&&` binds tighter than `||`**, as in C: `[[ a || b && c ]]` is `a || (b && c)`. Outside, in a
command list, they have equal precedence and are left-associative: `A || B && C` is `(A || B) && C` (see the warning in
`CLAUDE.md`, "Bash Conventions"). Use parentheses whenever both appear.

## 10. Pattern and Regex Matching

| Form            | The right side is…                                                      |
|:----------------|:------------------------------------------------------------------------|
| `$s == a*`      | a glob pattern: `*`, `?`, `[…]`, and with `extglob` also `+(…)`, `@(…)` |
| `$s == "a*"`    | a literal string: quoting turns pattern characters off                  |
| `$s =~ $re`     | an extended regular expression (POSIX ERE): no `\d`, no lazy `*?`       |
| `$s =~ "^a.c$"` | a literal string: quoting turns regex characters off                    |

- Keep a regular expression in a variable and write `[[ $s =~ $re ]]`, unquoted. That avoids quoting problems with spaces,
  `\`, and `)`, and the library does it everywhere (`$varNameRegex`, `$semverTagReleaseRegex`).
- After a match, `BASH_REMATCH[0]` holds the whole match, and `BASH_REMATCH[N]` group `N`.
- `shopt -s nocasematch` makes `==`, `!=`, and `=~` case-insensitive (and `case` too). That is why the predicates that tell
  `a` from `A` run under `begin_scope`/`set_case_sensitive`. The file tests, `-v`, and `-R` are not affected.
- Under `nocasematch`, the character classes differ: in a regular expression `[[:lower:]]` also matches `ABC`, but in a glob
  pattern it does not. A range matches both cases in both: `[[ X == [a-z] ]]` and `[[ X =~ [a-z] ]]` are true.

## 11. `[ … ]` versus `[[ … ]]`

| Topic               | `[ … ]` (`test`)                                             | `[[ … ]]`             |
|:--------------------|:-------------------------------------------------------------|:----------------------|
| Unquoted `$x`       | split and globbed: `[ -n $x ]` is **true** for an empty `$x` | taken as one word     |
| `==` with a pattern | literal comparison only                                      | pattern matching      |
| `=~`                | not available                                                | regular expressions   |
| `<`, `>`            | redirections unless escaped: `\<`                            | string comparison     |
| And, or             | `-a`, `-o` (obsolete): use `[ … ] && [ … ]`                  | `&&`, `\|\|`, `( … )` |
| Portability         | POSIX `sh`                                                   | bash, ksh, zsh        |

## 12. Things That Bite

1. **`-eq` evaluates its operands** as arithmetic, so untrusted input can run commands (§3).
1. **`<` compares strings, by locale.** `[[ 10 < 9 ]]` is true, and `[[ B < a ]]` depends on `LC_COLLATE`. For numbers use
   `(( a < b ))` or `-lt`.
1. **A quoted right side is literal**: `[[ $x == "*.sh" ]]` matches only the string `*.sh`, and `[[ $x =~ "^v[0-9]" ]]`
   only the string `^v[0-9]`.
1. **`[[ -v x ]]` is false for an empty array** and for `declare x` without a value (§4).
1. **`&&` binds tighter than `||` inside `[[ … ]]`**, but not outside it (§9).
1. **Commands cannot run inside `[[ … ]]`**: `[[ is_boolean "$1" ]]` tests a non-empty string. Write
   `is_boolean "$1"`, or `[[ ! -v 1 ]] || is_boolean "$1"` in the vm2 argument checks.
1. **`-f` and `-d` follow symbolic links.** To reject a link, test `-L` first.

## References

- [Bash Conditional Expressions](https://www.gnu.org/software/bash/manual/html_node/Bash-Conditional-Expressions.html) —
  GNU Bash Reference Manual, Free Software Foundation
- [Conditional Constructs (`[[ … ]]`)](https://www.gnu.org/software/bash/manual/html_node/Conditional-Constructs.html) —
  GNU Bash Reference Manual, Free Software Foundation
- [`test` utility](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html) — POSIX.1-2024, The Open Group
