# api-creds - Secure API Credentials Manager

A security-enhanced command-line utility for securely storing and using API credentials for various AI services like OpenAI, Anthropic, Hugging Face, and others.

## Features

- **Encryption at Rest** - AES-256-CBC with an HMAC-SHA256 integrity check; the master key is wrapped with your passphrase via PBKDF2 (600,000 iterations)
- **Environment Variable Management** - Easily set credentials as environment variables
- **Secure Input Method** - Add API keys with hidden input (like password entry)
- **XDG Compliance** - Follows XDG Base Directory Specification for file storage
- **Flexible Usage** - Print export commands, source it, or run a command with credentials in its environment
- **Tab Completion** - Supports Bash and Zsh tab completion
- **Key Rotation** - Replace the master key and re-encrypt; an interrupted rotation is completed or rolled back on the next run

## Installation

```bash
git clone https://github.com/ngc-shj/api-creds.git
cd api-creds
./install.sh                  # or: ./install.sh --prefix /some/dir

# Show how to set up shell completion (optional)
api-creds completion
```

`install.sh` copies the script, its common-password list and the licence files to `~/.local/lib/api-creds` and links `~/.local/bin/api-creds` to it, so the checkout can be moved or deleted afterwards. It checks the list against the checksum recorded in the script first, and changes nothing if the check fails. Run it again from an updated checkout to upgrade. `./install.sh --uninstall` removes only what it installed; your credentials are kept. It does not replace a file, or a link pointing elsewhere, at `~/.local/bin/api-creds`: if you linked the script by hand earlier, remove that link first.

Running the script straight from the checkout, or through your own symlink to it, also works, as long as the `data` directory stays next to it.

The first command that needs the store asks you to create a passphrase. It must be at least 15 characters. The following are refused:
- a common password: one of the 10,000 in the bundled list (plus a few words it lacks, such as `administrator`), compared with the whole passphrase, with its letters and digits (`trustno1-trustno1`), and with its base word (digits, punctuation and spaces dropped, leetspeak such as `@`, `$` or `0` undone); a repeated word counts once;
- a keyboard, alphabet or digit sequence;
- digits only, or no letters or digits at all;
- fewer than 5 different characters.

So `password12345678`, `starwars12345678`, `P@ssw0rd123456!` and `qwertyuiop12345` will not do, while `my starwars defense plan` is fine: a phrase that only contains a common word is not refused. Full-width letters and digits count as their ASCII forms. Other non-ASCII text (Japanese, Cyrillic, emoji, ...) is accepted on its own when it has at least 15 characters with 5 different ones; shorter non-ASCII text does not excuse a weak ASCII part, so `P@ssw0rd123456!éüßñ` is refused. The result does not depend on your locale. A phrase of several unrelated words works well, in any language. These rules apply when you create or change a passphrase; one set under an earlier, shorter minimum still unlocks.

The list check is modeled on the blocklist guidance in NIST SP 800-63B; it does not claim conformance, and NIST names no particular list. The store is a local file open to offline guessing, so a long passphrase matters more than any rule.

The common-password list is `data/seclists-10k-most-common.txt`, a pinned copy of the SecLists list (MIT License; source, commit and checksum in [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES)). api-creds finds it next to the script, following symlinks, so keep the `data` directory with the script. If the list is missing, unreadable or altered, creating or changing a passphrase fails with an error; unlocking an existing store, `completion` and `debug` still work. To use another list, set `API_CREDS_PASSWORD_LIST` to its path (one password per line); it replaces the bundled list and is used as is.

## Usage

### Adding API Keys

```bash
# Secure interactive mode (recommended)
api-creds add OPENAI_API_KEY
# You'll be prompted to enter the key securely (input will be hidden)

# Direct mode (not recommended: the key lands in shell history and the process list)
api-creds add OPENAI_API_KEY sk-abcdef123456
```

Names must be valid environment variable names (letters, digits, `_`). Names that control the shell or program loading (`PATH`, `IFS`, `PROMPT_COMMAND`, `LD_*`, `DYLD_*`, `BASH_*`, ...) are refused, as are interpreter and tool variables such as `NODE_PATH`, `CLASSPATH`, `GIT_SSH_COMMAND` and `PAGER`. This is a denylist of known names, not a guarantee: every name you store is exported by `run` and printed by `use` and `export`, so store API credentials only, under names you recognise, and check `list` after upgrading from 1.x. Values must be a single line; any characters are stored and returned verbatim.

### Using API Keys

```bash
# Method 1: Eval (keep the double quotes)
eval "$(api-creds use OPENAI_API_KEY)"

# Method 2: Source the script (bash or zsh)
source api-creds use OPENAI_API_KEY

# Method 3: Run a command with credentials (nothing is left in your shell)
api-creds run OPENAI_API_KEY python my_script.py

# Use multiple credentials; `--` separates them from the command
api-creds run OPENAI_API_KEY ANTHROPIC_API_KEY -- python my_script.py
```

Prompts and messages go to stderr; `use` and `export` write only `export` lines to stdout.

### Other Commands

```bash
# List all stored credentials (only shows names, not values)
api-creds list

# Remove a credential
api-creds remove OPENAI_API_KEY

# Print export commands for every credential (values appear in clear text)
api-creds export

# Change the passphrase
api-creds change-passphrase

# Replace the master key and re-encrypt all credentials
api-creds rotate-key

# Show paths and diagnostics (never asks for the passphrase)
api-creds debug

# Start over with a new master key, e.g. after losing the passphrase.
# Asks you to type RESET (or pass --yes); the old files are kept as *.bak.
# If any file cannot be backed up, nothing is changed; Ctrl-C is ignored while files move,
# and a reset killed midway (SIGKILL, crash) is finished by the next command.
api-creds reset
```

## Shell Completion

For tab completion, add the following to your shell configuration file:

### Bash

```bash
# Add to ~/.bashrc
if command -v api-creds >/dev/null 2>&1; then
    eval "$(api-creds completion bash)"
fi
```

### Zsh

```zsh
# Add to ~/.zshrc
if command -v api-creds >/dev/null 2>&1; then
    eval "$(api-creds completion zsh)"
fi
```

Completion reads a names-only cache (`$XDG_STATE_HOME/api-creds/names`), so it never prompts for your passphrase.

## Security Information

- A random 256-bit master key encrypts the credentials (AES-256-CBC, encrypt-then-MAC with HMAC-SHA256). The master key is stored only encrypted with your passphrase (PBKDF2-HMAC-SHA256, 600,000 iterations).
- Passphrases and keys are passed to OpenSSL through a pipe, never on the command line (except a value you pass to `add` yourself). Decrypted data stays in memory; no plaintext temporary files are written.
- Files are created with mode 600 and directories with mode 700. Existing files are reset to 600; a store file that is a symlink or owned by someone else is refused.
- Commands that touch the store take an exclusive lock, so concurrent invocations cannot lose updates. `run` releases it before starting your command.
- Core dumps are disabled while the store is open; `run` restores your limit for the command it starts.
- Interrupted updates (crash, kill) are completed or rolled back on the next run. Durability against power loss is best-effort: `sync` is used before each rename, which on macOS is not a full device flush.
- Threat model: this protects credentials at rest (backups, disk images, other users). It does not protect against malware running as your user while you unlock the store, and secrets exported into your shell are visible to every process you start from it.
- Deleting old files uses `shred` when available. On SSDs and copy-on-write filesystems (APFS, btrfs) this is best-effort.

### Upgrading from 1.x

Version 1.0 kept the master key unencrypted in `.master.key`. On the next command that touches the store, api-creds asks you to create a passphrase. It then re-encrypts your credentials under a new master key and deletes the unencrypted one. The development builds with a passphrase or SSH-Agent mode (`enable-ssh`) are upgraded the same way. SSH-Agent mode has been removed because it, too, kept the master key unencrypted.

- The old format had no integrity check, so look over `api-creds list` after the upgrade.
- An entry whose name is not a valid variable name (e.g. `my-key`) stops the upgrade. Rename or remove it with the previous version, or set `API_CREDS_DROP_INVALID_ENTRIES=1` to drop it.
- If `credentials.enc` is missing (version 1.0 always created it), the upgrade stops and keeps the old key, so a restored copy can still be opened. Restore the file, or run `api-creds reset` to start over.
- Backups made by the old `rotate-key` or `reset` (`.master.key.*.bak` and similar) are listed after the upgrade. Some of them are unencrypted keys that open old copies of your data; delete them when you no longer need them.

## File Locations

Following XDG Base Directory Specification:

- Configuration: `$XDG_CONFIG_HOME/api-creds/` (typically `~/.config/api-creds/`)
- Data files: `$XDG_DATA_HOME/api-creds/` (typically `~/.local/share/api-creds/`)
- State files: `$XDG_STATE_HOME/api-creds/` (typically `~/.local/state/api-creds/`)

## Requirements

- Bash 3.2+
- OpenSSL 1.1.1+ or LibreSSL 3.x (for `-pbkdf2`)
- `flock` (util-linux) or `perl` for locking (macOS ships perl)
- Optional: `shred` (GNU coreutils; `gshred` on macOS via Homebrew)

## Testing

```bash
bash tests/smoke.sh
```

The tests run against a throwaway HOME and never touch your real store.

## License

This project is licensed under the Apache License 2.0 - see the [LICENSE](LICENSE) file for details.

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.
