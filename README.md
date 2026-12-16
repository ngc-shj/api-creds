# api-creds - Secure API Credentials Manager

A security-enhanced command-line utility for securely storing and using API credentials for various AI services like OpenAI, Anthropic, Hugging Face, and others.

## Features

- **Encryption at Rest** - AES-256-CBC with an HMAC-SHA256 integrity check; the master key is wrapped with your passphrase via PBKDF2 (600,000 iterations)
- **Environment Variable Management** - Easily set credentials as environment variables
- **Secure Input Method** - Add API keys with hidden input (like password entry)
- **XDG Compliance** - Follows XDG Base Directory Specification for file storage
- **Flexible Usage** - Print export commands, source it, or run a command with credentials in its environment
- **Tab Completion** - Supports Bash and Zsh tab completion
- **Key Rotation** - Replace the master key and re-encrypt atomically

## Installation

```bash
# Clone the repository
git clone https://github.com/ngc-shj/api-creds.git

# Make the script executable
chmod +x api-creds/api-creds

# Create a symlink in your PATH (optional)
ln -s "$(pwd)/api-creds/api-creds" ~/.local/bin/api-creds

# Show how to set up shell completion (optional)
api-creds completion
```

The first command that needs the store asks you to create a passphrase (at least 8 characters).

## Usage

### Adding API Keys

```bash
# Secure interactive mode (recommended)
api-creds add OPENAI_API_KEY
# You'll be prompted to enter the key securely (input will be hidden)

# Direct mode (not recommended: the key lands in shell history and the process list)
api-creds add OPENAI_API_KEY sk-abcdef123456
```

Names must be valid environment variable names (letters, digits, `_`). Values must be a single line; any characters are stored and returned verbatim.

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
api-creds reset
```

## Shell Completion

For tab completion, add the following to your shell configuration file:

### Bash

```bash
# Add to ~/.bashrc
if command -v api-creds >/dev/null 2>&1; then
    source <(api-creds completion bash)
fi
```

### Zsh

```zsh
# Add to ~/.zshrc
if command -v api-creds >/dev/null 2>&1; then
    source <(api-creds completion zsh)
fi
```

Completion reads a names-only cache (`$XDG_STATE_HOME/api-creds/names`), so it never prompts for your passphrase.

## Security Information

- A random 256-bit master key encrypts the credentials (AES-256-CBC, encrypt-then-MAC with HMAC-SHA256). The master key is stored only encrypted with your passphrase (PBKDF2-HMAC-SHA256, 600,000 iterations).
- Passphrases and keys are passed to OpenSSL through a pipe, never on the command line. Decrypted data stays in memory; no plaintext temporary files are written.
- Files are created with mode 600 and directories with mode 700.
- Threat model: this protects credentials at rest (backups, disk images, other users). It does not protect against malware running as your user while you unlock the store, and secrets exported into your shell are visible to every process you start from it.
- Deleting old files uses `shred` when available. On SSDs and copy-on-write filesystems (APFS, btrfs) this is best-effort.

### Upgrading from 1.x

Stores from version 1.x are upgraded automatically the first time you unlock them. This also removes the old passphrase hash file. SSH-Agent mode (`enable-ssh`) has been removed because it kept the master key unencrypted on disk. A store in that mode asks you to create a passphrase on the next command, then deletes the unencrypted key. Backups made by the old `rotate-key` (`*.bak`) are listed after the upgrade. They can still open old copies of your data, so delete them when you no longer need them.

## File Locations

Following XDG Base Directory Specification:

- Configuration: `$XDG_CONFIG_HOME/api-creds/` (typically `~/.config/api-creds/`)
- Data files: `$XDG_DATA_HOME/api-creds/` (typically `~/.local/share/api-creds/`)
- State files: `$XDG_STATE_HOME/api-creds/` (typically `~/.local/state/api-creds/`)

## Requirements

- Bash 3.2+
- OpenSSL 1.1.1+ or LibreSSL 3.x (for `-pbkdf2`)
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
