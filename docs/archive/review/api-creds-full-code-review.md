# Code Review: api-creds-full
Date: 2026-12-17
Review round: 13
Target: whole working tree (`api-creds` with uncommitted changes, `README.md`) — no plan / deviation log

## Changes from Previous Round
Initial review. Ollama unavailable: no pre-screening, no seeds, manual dedup.

## Merged Findings (deduplicated across experts)

| ID | Sev | Sources | Title | Location |
|----|-----|---------|-------|----------|
| C1 | Critical | Sec F1, Func F5, Test T1 | Stored values / names not escaped or validated; `use`/`run`/`export`/sourced `eval` execute them as shell; sed replacement corrupts `& \ \|` | api-creds:1083-1088, 1198, 1203, 1298, 1323, 1360, 1145 |
| C2 | Critical | Sec F3, Func F6 | SSH-agent mode: plaintext master key kept forever in `.master.key.bak`; signature is a public yes/no check, not key protection; `-Y verify -f <pub>` needs allowed_signers, `-V` is not verify — mode is unusable or unprotective | api-creds:299-307, 364-368, 433-449, 538 |
| C3 | Critical | Sec F2 | Passphrase passed in argv (`-k`) to openssl, visible in `ps` | api-creds:145, 189 |
| C4 | Critical | Func F1, Sec F15 | `authenticate` and errors print to stdout, so README's `eval $(api-creds use X)` never works in passphrase mode | api-creds:686, 700-709, 1177-1180 |
| C5 | Critical (conditional) | Sec F4 | Passphrase verifier = single-round SHA-256 + 8-byte salt, `=` compare; offline oracle bypassing PBKDF2 | api-creds:87-94, 111-117, 148 |
| M1 | Major | Func F8, Test T2, Sec F16 | `rotate-key`: key swapped before re-encrypt, returns 0 on failure (reproduced: data undecryptable), current passphrase not verified | api-creds:1397-1492 |
| M2 | Major | Func F7 | SSH mode: missing salt/sig regenerates master key and overwrites `.bak`; no reset path | api-creds:728-731, 1784 |
| M3 | Major | Sec F5, Func F17 | Plaintext master key is a fixed-path file ("in-memory only" comment is false); its existence = authenticated; trap installed late / clobbers user trap when sourced | api-creds:20, 194, 494, 681, 1819 |
| M4 | Major | Sec F8, Func F4, F9 | Plaintext temp files not cleaned on error/signal (`run` failing command skips shred); `sed -i.bak` copy not shredded; `shred` missing on stock macOS aborts under `set -e` | api-creds:56-58, 1084, 1145, 1323-1327, 155 ff. |
| M5 | Major | Sec F6 | PBKDF2 10000 iterations, hardcoded in 4 places | api-creds:142, 186, 822, 891 |
| M6 | Major | Sec F7 | AES-CBC without MAC on data later eval'd | api-creds:142, 186, 821-828, 890-897 |
| M7 | Major | Sec F9 | `reset` has no auth/confirmation; `.bak` key material kept forever; rotation never revokes old key | api-creds:1784-1813, 1422-1448 |
| M8 | Major | Func F3 | `list`/`export` abort (pipefail) when store is empty; "No credentials" branch dead; temp file leaked | api-creds:1000-1014, 1359, 1386 |
| M9 | Major | Func F2, Test T4 | Sourced mode: `use` does not export; `exit` kills user shell; `use` function referenced but not defined | api-creds:1198, 980, 1311, 1870 |
| M10 | Major | Func F10 | Tab completion runs `list`, prompting invisibly | api-creds:1561, 1672 |
| M11 | Major | Func F11 | `init_encryption` runs before every command incl. `completion`/help | api-creds:1816 |
| M12 | Major | Func F12 | Failures reported as success; success printed before write | api-creds:1086-1113, 1150-1157, 1010, 1367 |
| m1 | Minor | Func F13 | `get_passphrase` returns leading newline (changing it breaks existing passphrases) | api-creds:67 |
| m2 | Minor | Func F14 | `stat -f %z \|\| stat -c %s` pollutes on Linux | api-creds:813 ff. |
| m3 | Minor | Func F15, Test T5 | Dead code, `$?` checks bypassed by `set -e`, SC2145/SC2155, Japanese comments | api-creds:27-28, 462, 1317 |
| m4 | Minor | Sec F10 | `ssh_config` sourced as code, written unquoted | api-creds:531-532, 660 |
| m5 | Minor | Sec F11 | Log: names/commands/sizes, no control-char stripping | api-creds:36-53 |
| m6 | Minor | Sec F12 | No `umask 077`; chmod after write | api-creds:33, 49-51 |
| m7 | Minor | Sec F13 | Predictable `.sig` sibling in shared tmp | api-creds:249-251 |
| m8 | Minor | Sec F14, Func F16 | README claims/drift (Strong Encryption, shred, unquoted eval, undocumented commands) | README.md |
| m9 | Minor | Test T3 | BSD `mktemp -t` template semantics | api-creds:57 |
| m10 | Minor | Test T6 | No smoke tests (informational; bats available locally) | — |

## Orchestrator verification (R29)
Opened and confirmed: `-k "${passphrase}"` at 145/189; plaintext `.bak` write at 367 and read at 440; `-Y verify -f "${pub_key}"` at 299 and `ssh-keygen -V` at 307; stdout `echo "Authentication required..."` at 686; raw `NAME="value"` write and sed interpolation at 1084/1088; `eval "${cred_line}"` without export at 1198. T2 (rotate-key data loss) and F5/T1 (quote breakage) were reproduced by experts in a sandboxed HOME.

## Escalation
Security F3 (= C2) flagged `escalate: true`. Not re-run on Opus: the finding is already Critical by perspective convergence with Functionality F6, and the remaining question is a design decision (redesign vs remove), deferred to the user.

## Recurring Issue Check
Preserved verbatim in each expert's raw output; summary of triggered rules:
- Functionality: R3 (F3), R5 (F8), R16 (F9,F14), R18 (F10), R25 (F6), R29 (F16), R31 (reset), R38 (F7), R39 (F4,F9), R40 (F5), R41 (F6), R44 (F3,F4,F12), R47 (F5), R49 (F6), R55 (F5); others N/A.
- Security: R2 (F6), R3 (F1), R5 (F8), R25 (F5), R31 (F9), R39 (F5,F8), R41 (F3), R47 (F1), R49 (F3,F5,F8,F14), R51 (F13), RS1 (F4), RS3 (F1), RS4 checked clean, RS5 (F6), RS6 (F1); others N/A.
- Testing: R3, R16, R25, R38, R40, R41, R44, R50 observed; RT2 applied; RT1, RT3-RT11 N/A (no tests exist).

### Round 4 findings (commit fbd83d6)

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| F1 | Major | An entry stored before its name became reserved can be listed but not removed | `require_name NAME allow-reserved` is used by `remove`; `export` skips such entries with a remove hint. Test: `preexisting_reserved_entry_removable`. |
| F2 | Minor | Migration reported reserved names as "not a valid variable name" | The message now says the name is reserved. |
| F3 / S15 | Minor | zsh prompt variables and Java/glibc/OpenSSL loader hooks were not reserved | Added PROMPT, RPROMPT, RPS*, SPROMPT, GCONV_PATH, OPENSSL_CONF, JAVA_TOOL_OPTIONS, _JAVA_OPTIONS and JDK_JAVA_OPTIONS. Test: `added_reserved_names_refused` (renamed in round 5). Plain configuration names (PAGER, GIT_*, LANG, ...) stay allowed, because no code-redirection vector was reproduced. |
| T-R4-1 | Minor | The core-limit restore was untested | Test: `run_restores_core_limit`. |
| T-R4-2 | Minor | The `export` reserved-name skip was untested | Covered by `preexisting_reserved_entry_removable`. The `run` export-failure branch can only be reached with a reserved name, which run never exports, so it is accepted as untested. |

Mutation proof: removing `allow-reserved`, the core-limit restore, or the zsh names turns the respective test red. 58/58 pass.

### Round 5 findings (commit e705140)
The functionality expert reported no findings.

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| S5-1 | Minor | The reserved-name migration error printed the legacy entry name raw. `LD_*`, `BASH_*` and `DYLD_*` also match names with control characters, so a tampered legacy file could write escape sequences to the terminal. | The name is printed through `printf %q`. Test: `v0_reserved_name_error_is_quoted`. |
| T-R5-1 | Minor | `run_restores_core_limit` reported any `run` failure as a skip | Only the `ulimit` precondition returns 77. A broken `run` now fails. |
| T-R5-2 | Minor | The deny side checked only for a non-zero exit, and most of the newly reserved names were untested | The test asserts on the "is reserved" message for all ten new names. It also checks that a prefix-sharing name (`PROMPTS`) is allowed and that `use ENV` gives the reserved message. |

Mutation proof: printing the name raw, dropping `SPROMPT` or `JDK_JAVA_OPTIONS`, and making `run` exit 1 all turn the named tests red. None of these mutants produces a skip. 59/59 pass. shellcheck is clean.

### Round 6 findings (commit a7ae9cc)
A single agent reviewed the round-5 diff from all three angles. Functionality, security and bash 3.2 portability had no findings, and no raw echo of unauthenticated legacy data remains.

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| T-R6-1 | Minor | Two migration messages were untested: the "not a valid variable name" error and the `API_CREDS_DROP_INVALID_ENTRIES=1` drop warning. Reverting either to a raw name left the suite green. | Test: `v0_invalid_name_error_is_quoted`. Reverting either message turns it red. 60/60 pass. |

### Round 7: second external review (commit 803341c)
The user pasted a follow-up external review. It accepted the earlier fixes and found the following.

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| X6 | Medium | Legacy migration accepted a missing credentials file as an empty store, then deleted the old plaintext key, the only key that could open a restored copy | Version 1.0 always creates the file, so only an empty (0-byte) file counts as an empty legacy store. A missing file stops the migration and keeps the old key. Tests: `v0_missing_credentials_refuses_migration`, `v0_empty_credentials_migrates`. |
| X7 | Medium | `reset` checked each backup name just before moving that file, so a collision on a later file left the store half moved | All backup names are checked before anything moves. If a `mv` fails, the moves already made are undone in reverse order. Tests: `reset_backup_collision_changes_nothing`, `reset_failed_move_rolls_back` (a `mv` shim that fails on the key file). |
| X8 | Medium | The 12-character minimum still accepted `password1234` | New and changed passphrases now need at least 15 characters (NIST SP 800-63B-4). They are also refused if they are: built only from common password words, a keyboard, alphabet or digit sequence, only digits, or made of fewer than 5 distinct characters. Existing passphrases still unlock. Tests: `short_passphrase_rejected`, `common_passphrases_rejected`, `existing_short_passphrase_still_unlocks`. The blocklist is a short built-in list of base words, not a breach corpus. |

Mutation proof: each of these mutants turns its named test red, with no skip:
- accept a missing legacy file;
- drop the preflight;
- drop the rollback;
- set the minimum back to 12;
- drop the blocklist, the sequence check or the distinct-character check.

66/66 pass on macOS (bash 3.2 with LibreSSL, and Homebrew OpenSSL) and on Linux (Linuxbrew and system toolchains). shellcheck is clean.

### Round 8 findings (commit fc79e32)
One agent reviewed round 7 from all three angles. X6 and the reset rollback were confirmed correct under bash 3.2 `set -u`. It also confirmed that the passphrase never reaches argv or a temp file.

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| R8-M1 | Major | `fold \| sort -u` collates multibyte characters as equal, so every CJK or emoji passphrase was refused as "too repetitive" | Distinct characters are counted in bash. Test: `strong_passphrases_accepted`, which runs under a UTF-8 locale and skips if there is none. |
| R8-m1 | Minor | Only ASCII letters were judged, so some strong passphrases were refused: Cyrillic plus `admin`, and digit groups followed by `xyz` | The blocklist rejects only when nothing but digits and punctuation remains, so non-ASCII text survives. The sequence check applies to the whole ASCII core, and to its letters and digits taken together. |
| R8-m2 | Minor | `P@ssw0rd123456!`, symbol-only input and `1qaz2wsx...` were accepted | The blocklist also runs on an @/$/0 → a/s/o mapped copy. A passphrase with no letters or digits is refused, and the keyboard-column sequences were added. |
| R8-m3 | Minor | The digits-only rule had no test that only it caught | `839201746583920` was added to `common_passphrases_rejected`. |
| R8-m4 | Minor | A Ctrl-C between two moves left `reset` half done | HUP, INT and TERM are ignored while files move. Test: `reset_ignores_interrupt_between_moves` (an `mv` shim interrupts its parent). |

Mutation proof: removing the signal guard, the digits-only rule, or the leet pass turns the named test red, and so does going back to `fold \| sort` counting. The symbol-only rule is also covered by the sequence check, which is accepted as defence in depth. A letters/digits contiguity condition made no observable difference, so it was removed. 68/68 pass.

Known limit: the blocklist is a short built-in list, not a breach corpus.

### Round 9 findings (commit 9053f84)
One agent reviewed round 8 from all three angles. It checked glob characters, backslashes, invalid UTF-8, performance up to 4000 characters, and argv exposure, and found no problems with any of them.

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| R9-M1 | Major | One non-ASCII character switched off the sequence and blocklist checks, so `password12345678ü` and `qwertyuiop12345ß` were accepted. Full-width input (`１２３…`, `ｐａｓｓｗｏｒｄ…`) also got through. | `ascii_view` folds full-width forms (U+FF01–FF5E) to ASCII and drops other non-ASCII characters, counting the distinct ones it drops. The ASCII rules then judge what is left, unless at least 4 distinct other characters were dropped (real CJK or Cyrillic text). |
| R9-m1 | Minor | The rollback path returned with signals still ignored, and the restore copied the global traps | `set_signal_traps` is shared and runs on both paths. |
| R9-m3 | Minor | The README said Ctrl-C was "held off" | It now says "ignored". |
| R9-m4 | Minor | Under the C locale, length was counted in bytes | Length counts the bytes that start a character, the same in every locale. |
| R9-m5 | Minor | The empty-core rule and the `rest != variant` guard survived mutation | Each rejected case now asserts its reason, and `8392-0174-6583-920` is in the accepted set. |
| R9-m6 | Minor | The signal test covered INT only | It loops over INT, HUP and TERM. |

R9-m2 (`mv` inherits the ignored signals) is accepted: a rename is atomic, and only a hung network mount would need SIGKILL.

Mutation proof: each of these mutants turns its named test red:
- removing the empty-core rule;
- removing the guard;
- setting the others threshold to 1;
- removing full-width folding;
- guarding INT only;
- counting length with `${#p}`.

A special case for the ideographic space made no observable difference and was removed. 68/68 pass on macOS (both toolchains) and on Linux (both toolchains). shellcheck is clean.

### Round 10 findings (commit 27c0c1f) and third external review
The round-10 agent reported the following, as did a third external review pasted by the user.

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| R10-M1 | Major | On musl (Alpine), `printf '%d' "'<byte>"` yields 0xDF00+byte, so `ascii_view` misread every lead byte and the full-width and ASCII rules were switched off | Byte values are masked with `& 255`. The suite passes on Alpine bash 5.2 (Docker), with zsh and UTF-8-locale cases skipped there. |
| R10-m1 | Minor | The rejected cases ran only in the ambient locale, so removing `local LC_ALL=C` survived under `LC_ALL=C` | Each case is judged under C and under a UTF-8 locale. |
| X9 | Medium | `reset` killed by SIGKILL, a crash or power loss between moves left `credentials.enc` moved and the key in place, with no recovery. The README promised recovery. | Before moving anything, `reset` writes a journal (`.reset-pending`, holding the backup stamp, fsynced). The next store command, or the next reset, finishes the interrupted reset; the user had confirmed it, so it is not undone. A rollback that fails partway keeps the journal, so the store still ends up fully reset. Test: `reset_killed_between_moves_finishes_next_run` (an `mv` shim sends SIGKILL to its parent). |
| X10 | Medium | The distinct-character count depended on the locale: `ａｂｃａｂｃ…` was accepted under C and refused under UTF-8 | `ascii_view` counts distinct characters as UTF-8 sequences. The probe set now gives identical results under C and ja_JP.UTF-8. |
| X11 | Low | Four distinct non-ASCII characters skipped every ASCII rule (`P@ssw0rd123456!éüßñ`). `starwars12345678` was accepted. | The ASCII rules are skipped only when the non-ASCII part could stand alone: at least 15 characters, 5 of them distinct. Otherwise the ASCII part is judged, and the message says why the non-ASCII text did not count. Replacing the short word list with a versioned breach-corpus blocklist was left to the user, because it adds a bundled third-party data file. |

Mutation proof: each of these mutants turns its named test red:
- no journal;
- no recovery at startup;
- a rollback that keeps the journal;
- no byte mask;
- no `local LC_ALL=C`;
- byte-counted distinct characters;
- the others-length condition removed.

69/69 pass on macOS (both toolchains) and on Linux (both toolchains). On Alpine/musl, 67 pass and 2 are skipped. shellcheck is clean.

### Round 11: bundled common-password list (commit b170faf)
The user chose to bundle a common-password list, on the conditions set by the third external reviewer.

| ID | Condition | Action |
|----|-----------|--------|
| X11a | Not only an exact match: `starwars12345678` is not in the list | Two kinds of candidates are compared with whole entries: the lowercased passphrase, and its base word. To get the base, `@` and `$` and digit runs between letters are read as letters (with `1` as both `i` and `l`), then digits, punctuation and spaces are dropped. A word repeated is counted once. So `starwars12345678` gives `starwars` and `p4ssw0rdp4ssw0rd` gives `password`, but `my starwars defense plan` gives `mystarwarsdefenseplan` and is accepted. |
| X11b | The passphrase must stay off argv | The candidates are derived in bash and fed to `grep -Fqix -f -` on stdin. Test `passphrase_not_in_argv` logs the argv of grep, tr, wc, openssl, sed, awk and other tools through PATH shims, and also checks that the lookup was seen. |
| X11c | Pinned, never updated automatically | `data/seclists-10k-most-common.txt` is SecLists commit `913b327`. URL, SHA-256 and the full MIT licence are in `THIRD_PARTY_NOTICES`. The script checks the SHA-256 before use. |
| X11d | Fail closed only for new passphrases | `new_passphrase` looks for the list before prompting. Setup and `change-passphrase` stop with an error when the list is missing, unreadable or altered. Unlocking, `completion` and `debug` still work, and `debug` shows the state of the list. `API_CREDS_PASSWORD_LIST` overrides the list (with no checksum check). The 30-word built-in list is gone, so there is no silent fallback. |
| X11e | Symlink resolution without `readlink -f` | `script_dir` follows `BASH_SOURCE[0]` with `readlink` and `cd -P`, one link at a time, up to 40 hops. Test `symlinked_install_finds_list` covers absolute, relative and chained links, paths with spaces, and `bash api-creds` and `source api-creds` found through PATH. Test `sourced_symlink_in_zsh_finds_list` covers zsh. |
| R11-1 (found while testing X11e) | `bash api-creds` found through PATH was treated as sourced, because `$0` was the bare name and `BASH_SOURCE[0]` was the full path. The command ran twice, and the second run hit a top-level `return`. | Sourcing is detected with `(return 0 2>/dev/null)`. |

Mutation proof: each of these mutants turns its named test red:
- blocklist hit ignored;
- no base candidates;
- no digit leetspeak;
- no `@` leetspeak;
- no repetition reduction;
- substring instead of whole-entry match (fails `strong_passphrases_accepted`);
- no upfront list check;
- no checksum check;
- symlinks not followed;
- the old sourced detection;
- override ignored;
- candidates passed with `grep -e`.

After round 11, 75/75 pass on macOS (both toolchains) and on Linux (Linuxbrew OpenSSL 4.1.0, and system OpenSSL 3.0.13). On Alpine/musl with busybox grep, run as a non-root user, 73 pass and 3 are skipped (zsh twice, and the UTF-8 locale). shellcheck is clean.

### Round 12: fourth external review (commit d4e1071)

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| X12 | Medium | A repeated list entry that holds digits was accepted (`trustno1trustno1`), because repetition was reduced only after digits were dropped. Four words of the old built-in list are not in SecLists, so `administrator123456` and `loginloginlogin1` became accepted (a regression). | A third candidate keeps letters and digits and is reduced by repetition (`trustno1-trustno1` gives `trustno1`); `shortest_unit` does the reduction for every form. `EXTRA_COMMON_PASSWORDS` (`administrator login passwrd trustno`) is checked against the candidates in bash, in addition to whichever list is used. It is not a fallback. The four passphrases are added to `common_passphrases_rejected`. |
| X13 | Low | Round 11 was recorded with the wrong commit id | Corrected to `b170faf`. |

Mutation proof: each of these mutants turns `common_passphrases_rejected` red:
- no letters-and-digits candidate;
- the extra words not checked;
- no repetition reduction.

`shortest_unit` compares the string with itself shifted by each candidate period, so the cost stays linear per divisor; a 4,000-character passphrase still finishes in about 5 s on bash 3.2, including key setup. After round 12, 76/76 pass on macOS and Linux (both toolchains each); on Alpine 73 pass and 3 are skipped. shellcheck is clean.

### Round 13: fifth external review (commit d4e1071)

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| X14 | Low | The extra-word check joined the candidates with tabs, but a passphrase can hold tabs, so `my<TAB>administrator<TAB>defense plan 2026!` was refused | Candidates are matched on newline boundaries, which a passphrase cannot contain. `strong_passphrases_accepted` adds the tab case. |
| X15 | Info | Round 12 was recorded with the wrong commit id, and the round-11 and round-12 sections were interleaved | Round 12 now names `d4e1071` and follows the round-11 section. |

Mutation proof: with the tab boundary restored, `strong_passphrases_accepted` fails.

### Final status
Rounds 1–6 resolved every Critical, Major and Minor finding; the round-6 change was test-only and was mutation-proven by the orchestrator rather than by another review round. Accepted items: F4 (fd 9 collision), F5 (lock held during the prompt; stale encrypted temp files), T-R3-9 (no per-test timeout), T-R4-2 (unreachable `run` export-failure branch), F9 / S4 (plaintext names cache; v1 data has no integrity). The Linux `flock(1)` path and GNU `shred` were later verified on a Linux host (see the Environment Verification Report).

## Environment Verification Report
N/A — no environment constraints declared in Phase 1. ssh-agent paths were not executed by any expert.

## Resolution Status

### Round 1 (commit 1be6306)
User decisions: remove SSH-Agent mode; fix all Critical and Major findings, including the on-disk format change, with migration.
- C1: values are stored as base64 records, emitted with `printf %q`, and names are validated. Fixed.
- C2: SSH-Agent mode removed; old stores are migrated. Fixed.
- C3: secrets reach openssl through `-pass fd:3`. Fixed.
- C4: messages go to stderr. Fixed.
- C5: the hash file is replaced by a marker plus PBKDF2 600k. Fixed.
- M1 and M7: `commit_store` makes changes atomic and recoverable; `reset` needs a typed confirmation. Fixed.
- M2, M3, M4, M8, M9, M10, M11 and M12: fixed by the rewrite.
- M5 and M6: PBKDF2 600k and encrypt-then-MAC. Fixed.
- Minors m1 to m9: fixed. m10: tests/smoke.sh added.

### Round 2 findings
Sources: three experts, plus an external review the user pasted (X1–X5).

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| F1 | Critical | The released 1.0 store (plaintext `.master.key`) was deleted with no migration | `migrate_plaintext_key` now covers 1.0. The real 1.0 script was used to build a store, and that store migrated. |
| X1 / F6 | Major (High) | No lock, so concurrent add or rotate lost updates or corrupted the store | `acquire_lock` holds `flock` or perl `flock` on fd 9 for the whole command. The lock is released before `run` execs. `sync` runs before each rename. |
| S1 | Major | A planted `ssh_config` and `.master.key.bak` on a v2 store could substitute the key | Plaintext keys are adopted only when no v2 key file exists. Leftover files are removed only after a MAC-verified unlock. |
| S2 | Major | Migration re-wrapped the old plaintext key | Every migration now generates a new master key. |
| F2 | Major | Invalid legacy entries were silently dropped | Migration now refuses, naming each entry. `API_CREDS_DROP_INVALID_ENTRIES=1` drops them explicitly. |
| X2 | Medium | A missing or empty credentials file was accepted as an empty store | It is an error when a master key exists; only the v1 formats accept it. An interrupted first setup restarts cleanly. |
| X3 | Medium | Existing file modes were not repaired | `ensure_dirs` refuses symlinks and files that are not owned by the user, and forces mode 600. |
| X4 | Medium | An 8-character passphrase was accepted | The minimum is now 12. Argon2id is not available in LibreSSL, so PBKDF2 600k is kept. |
| X5 / S3 | Low / Minor | Code injection into completion through the program name or the names cache | The program name is validated against `PROG_RE`, and cache lines are filtered to valid names. |
| A1 | Major | Rotation half-committed when the pending path was not a file, with a false "previous key" message | `ensure_dirs` rejects a non-regular pending path, and a failed final rename now reports the real state. |
| S5, S6, S7, S8, S9 | Minor | Pending checks, symlink shred, secrets held by `run`'s parent, name echo, reset of plaintext keys | Fixed: `run` now `exec`s; `ulimit -c 0`; `secure_rm` never shreds through a link; the name is not echoed; `reset` moves plaintext keys to `.bak` with a warning. |
| F5, F7, F8 | Minor | `run` hint, NUL-byte warning, missing reset hint | Fixed. |
| F3, F4 | Minor | The README and the fixtures did not cover 1.0 | Fixed with a v0 fixture and README "Upgrading from 1.x". |
| T1 to T6 | Major / Minor | Test gaps: MAC versus padding, self-test, temp files, failure paths, export, run, zsh, deny/allow pairs | Fixed with 22 new or rewritten cases (45 total). |
| F9, S4 | Minor | Plaintext names cache; v1 data has no integrity | Accepted. Names are not secret and the directory is 700. The README and the post-migration message tell users to check `list`. |

Mutation proof (RT7): each of these mutants turned its named test red: lock, missing-credentials guard, permission repair, symlink refusal, record validation, HMAC self-test, new key at migration, S1 ordering, program-name check, cache filter, passphrase minimum, invalid legacy entry. The round-1 set was also re-verified by the Testing expert.

Environment: 45/45 pass with OpenSSL 4.0.3 and with LibreSSL 3.3.6 and no `shred` (bash 3.2.57, macOS). GNU/Linux and the `flock(1)` path were not executed.

### Round 3 findings (commit 9ef9dbb)

| ID | Sev | Finding | Action |
|----|-----|---------|--------|
| F1 / S11 / T-R3-7 | Major (3-expert convergence) | A pending key was promoted over a v1 credentials file after an interrupted 1.0 or SSH migration, wedging the store | The pending key is promoted only when `credentials.enc` is v2 (`ACv2:`); otherwise it is discarded and the migration re-runs. Test: `interrupted_v0_migration_recovers`. |
| T-R3-1 | Major | The leftover-removal MAC gate and a plaintext `.master.key` on a v2 store were untested (mutants survived) | Added `legacy_leftovers_kept_when_store_fails_mac` (deny and allow) and `planted_plain_key_on_v2_store_ignored`. |
| T-R3-2 | Major | No test showed that `run` releases the lock | Added `run_releases_lock`. |
| S10 / F2 | Minor | Names such as `PROMPT_COMMAND`, `PATH`, `LD_*` or readonly `UID` were accepted and exported | `is_reserved_name` is now part of `is_valid_name` (add, use, run, export and migration). The `run` export is checked. |
| F3 | Minor | `exec` parsed an option-like command | `exec -- "$@"`. |
| F6 | Minor | A misleading reset hint appeared after an in-doubt migration commit | Guarded by `COMMIT_IN_DOUBT`. |
| S12 | Minor | False UNENCRYPTED warning from the glob `.master.key.*.bak` | Narrowed to `.master.key.[0-9]*.bak`. Test added. |
| S13 | Minor | The completion help heredoc ran `$(...)` | Escaped. Test added. |
| S14 | Minor | `ulimit -c 0` was inherited by `run` | Only the soft limit is lowered, and it is restored before `exec`. |
| A1 (func) | Minor | The flush comment overstated `sync` | Reworded; the README now says power-loss durability is best-effort. |
| T-R3-3 / T-R3-4 / T-R3-5 / T-R3-6 / T-R3-8 | Minor | Guard pinned only by an incidental failure; no final-rename failure test; silent zsh skip; hard-coded function name; reset of v0 untested | Tests changed: FIFO pending with byte-identical asserts, `failed_final_rename_reported_and_recovered`, SKIP reporting, function name derived from the script name, `reset_v0_store_keeps_plain_key_backup`. |
| F4 | Minor | `exec 9>>` replaces an fd 9 passed in by the caller | Accepted. bash 3.2 has no `{fd}` allocation, so any fixed fd can collide. Impact: only `run` loses a caller-supplied fd 9. |
| F5 | Minor | The lock is held while the passphrase prompt waits; stale encrypted temp files are not swept | Accepted. Locking after the prompt would need the key file to be re-read and re-checked after locking (a rotate can land in between). Other commands fail loudly after 60 s rather than corrupting data. The temp files hold ciphertext only. |
| T-R3-9 / T-R3-10 | Minor | No per-case timeout; the Linux `flock(1)` and GNU `shred` paths were never executed | Accepted, with environment limits recorded. macOS has no `timeout(1)` by default and no Linux host is available here. |

## Environment Verification Report
- verified-local: `bash tests/smoke.sh` passes on macOS with bash 3.2.57 and OpenSSL 4.0.3, and with `PATH=/usr/bin:/bin` (LibreSSL 3.3.6, no `shred`).
- verified-local: a store created by the released 1.0 script (`git show master:api-creds`) migrated, and its values were preserved.
- verified-local (Linux, after round 6): `bash tests/smoke.sh` passes 60/60 on Ubuntu aarch64 (kernel 6.17) with bash 5.2.21. This held with two toolchains:
  - Linuxbrew OpenSSL 4.1.0, util-linux `flock` and GNU `shred`.
  - `PATH=/usr/bin:/bin`, with OpenSSL 3.0.13 and the system `flock` and `shred`.
- Linux lock proof: with `flock` hidden from PATH, the perl `flock` fallback also passes 60/60. A mutant that skips `flock -w 60 9` fails `concurrent_adds_keep_both`, so the `flock(1)` path is the one actually serialising writers.
- Still not run anywhere: shellcheck on Linux (not installed there; it is clean on macOS), and a per-test timeout.
