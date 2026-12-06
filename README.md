# hyperagent-install

One command installs the latest hyperagent release, verifies its checksum, runs its portable setup, prints the doctor report, and tells you what to restart. It builds nothing: no compiler, SDK or system libraries are needed.

## Quick start

Prerequisites:

- The Claude Code CLI on PATH (`claude --version`). hyperagent registers itself as an MCP server with Claude Code, so install Claude Code first: https://docs.claude.com/en/docs/claude-code/setup
- Linux (x64 or arm64), macOS (Intel or Apple silicon), or Windows x64 with PowerShell.
- On Linux and macOS: `curl` or `wget`, plus `python3` for checksum verification.

Linux and macOS:

```sh
curl -fsSL https://raw.githubusercontent.com/AnEntrypoint/hyperagent-install/main/install.sh | sh
```

Windows PowerShell x64:

```powershell
irm https://raw.githubusercontent.com/AnEntrypoint/hyperagent-install/main/install.ps1 | iex
```

Then:

1. Restart Claude Code. A running session keeps its previous MCP environment until it is restarted.
2. Put the repositories you want orchestrated in the projects folder: Linux `~/.local/share/hyperagent/projects`, macOS `~/Library/Application Support/hyperagent/projects`, Windows `%LOCALAPPDATA%\hyperagent\projects`. If your repositories already live elsewhere, point hyperagent at their parent once:

   ```sh
   hyperagent setup --parent "$HOME/code"
   ```

   then restart Claude Code. You can also choose the folder during installation with `HYPERAGENT_PARENT`.
3. Start the dispatcher:

   ```sh
   hyperagent open
   ```

4. Ask for work in plain language:

   > List my projects. Start project-a and project-b, and ask each for its current state.
   >
   > Have project-a implement X and end with REPORT: finished|open|blocked plus the witness.

`hyperagent doctor` prints `DOCTOR_OK` when the binaries, directories, saved MCP registration, port and harness templates are all in place. The full first-run walkthrough and the MCP tool reference are in the hyperagent manual: https://github.com/AnEntrypoint/hyperagent#readme

## Updating

Run the install command again. It installs the newest release beside the current one, points `current` at it, keeps the previous version as a fallback, and prunes older ones. Restart Claude Code afterwards.

## What it does

1. Selects the artifact for the host: x64-linux, arm64-linux, x64-macos, arm64-macos or x64-windows. A host without a published artifact fails with the reason.
2. Downloads manifest.json and SHA256SUMS from https://github.com/AnEntrypoint/hyperagent/releases/download/latest/, requires all five target names and checksum coverage for all five stable and five versioned assets, refuses a partial release or checksum mismatch, and installs nothing when verification fails.
3. Checks the shipped layout: bin/hyperagent, bin/ccbridge, share/ccbridge/templates, share/ccbridge/web, share/hyperagent/gui/public, scripts, docs and .mcp.json.
4. Installs a versioned directory under the user data directory and points current at it. The previous version stays as a fallback. The user PATH gains the bin directory.
5. Runs hyperagent setup, which creates the project parent, chooses a free loopback port, persists the full MCP environment in a user-scope install manifest, registers the MCP server with those variables, and writes or verifies .mcp.json.
6. Runs hyperagent doctor, or setup --check when that is the shipped check command, and prints its report. A failed doctor rolls the install back.

## Settings

| Variable | Meaning |
|---|---|
| HYPERAGENT_RELEASE_BASE | Release base URL; use a local fake release for witnesses. |
| HYPERAGENT_EXPECTED_VERSION | Require hyperagent --version to equal this version. |
| HYPERAGENT_EXPECTED_SOURCE_SHA | Require manifest.json sha to equal this source commit, when given. |
| HYPERAGENT_PARENT | Directory whose subdirectories become peers; defaults to the installed projects folder. |
| HYPERAGENT_HOME | State directory for the airc server; defaults to the installation .orch. |
| HYPERAGENT_JOURNAL | Per-session output journal root; defaults to the state directory projects folder. |
| HYPERAGENT_PORT | Preferred airc port; an occupied port falls back to an OS-assigned one. |
| HYPERAGENT_TEMPLATES | Harness template directory passed to setup as CCBRIDGE_TEMPLATES. |
| CCBRIDGE_TEMPLATES | Harness template directory read by setup and doctor. |
| XDG_DATA_HOME | Linux data home; macOS uses Library/Application Support and Windows uses LOCALAPPDATA. |
| HYPERAGENT_WITNESS_DIR | Witness scratch directory; otherwise the tools use TMPDIR through mktemp. |

## Custom chlaude-compatible peers

Put a claude.json harness template in a directory and set HYPERAGENT_TEMPLATES to that directory before installation. The template argv should name your own chlaude-compatible wrapper and carry no model flag. The wrapper reads the host chlaude export lines itself; keep its credentials out of the template, repository, logs and reports. The peer launch uses --model default, and unset AIRC_CLAUDE_MODEL and ORCH_CLAUDE_MODEL leave no conflicting model appended by hyperagent.

After setup, doctor checks the persisted MCP environment, the project parent, the chosen port, the shipped resources and the absence of a conflicting model override. Restart Claude Code before using the peers.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Claude Code CLI not found on PATH` | Install Claude Code, open a new terminal, rerun the installer. |
| The MCP tools are missing in a session | Restart Claude Code; the registration is read at startup. |
| `doctor` says a project parent is missing | Create the folder or rerun `hyperagent setup --parent DIR`, then restart Claude Code. |
| A peer asks to trust a folder | Approve the folder once; the answer is remembered per project. |
| Port 8787 is busy | Setup already chose a free port; `hyperagent doctor` prints the persisted one. |
| An update installed but behaves like the old version | Restart Claude Code, then run `hyperagent doctor`. |

## Uninstall

Linux and macOS:

```sh
rm -rf "$HOME/.local/share/hyperagent" "$HOME/.local/bin/hyperagent"
```

On macOS replace the data directory with "$HOME/Library/Application Support/hyperagent". On Windows delete %LOCALAPPDATA%\hyperagent, remove its current\bin entry from the user PATH, and remove the hyperagent MCP registration with `claude mcp remove --scope user hyperagent`.

## Witnesses

POSIX hosts:

```sh
sh tools/syntax.sh && sh tools/witness.sh && sh tools/red.sh
```

Windows PowerShell:

```powershell
powershell -NoProfile -File tools/syntax.ps1; powershell -NoProfile -File tools/witness.ps1; powershell -NoProfile -File tools/red.ps1
```

The hosted install-witness workflow runs the same checks on Linux, macOS and Windows. Bad checksums, wrong artifacts, occupied ports without fallback, missing project parents, missing resources, stale MCP registrations, hardcoded host paths and conflicting model overrides each have a named red check.
