<p align="center">
  <img src="assets/gas-logo.png" alt="GAS — Git Actions Status" width="640">
</p>

# Git Actions Status for Omarchy

An Omarchy Quattro bar widget for monitoring GitHub Actions and Forgejo Actions
across selected repositories. GitHub and any number of self-hosted Forgejo
instances can be connected and monitored at the same time.

## Screenshot

![GAS status panel monitoring successful GitHub and Forgejo workflows](gas-app.png)

## Features

- Theme-aware fuel-can status indicator in the Omarchy bar
- Status, Repos, and Setup tabs with mouse and keyboard navigation
- Simultaneous GitHub CLI, GitHub token, and Forgejo sources
- Local Git repository discovery, multi-remote matching, and current-branch
  awareness
- Searchable repository selection across all connected sources
- Desktop notification when an observed running workflow completes
- Optional `Super+Space` launcher entry searchable by **GAS** or
  **Git Actions Status**

## Status indicators

The fuel-can icon in the Omarchy bar changes color to show what GAS is doing:

| Indicator | State | Meaning |
| --- | --- | --- |
| <img src="assets/status-indicators/idle.png" alt="Neutral fuel-can icon" width="24" height="24"> | **Idle** | No action is currently being checked or run. |
| <img src="assets/status-indicators/checking.png" alt="Cyan fuel-can icon" width="24" height="24"> | **Checking** | GAS is refreshing or waiting for a pushed workflow to appear. |
| <img src="assets/status-indicators/running.png" alt="Amber fuel-can icon" width="24" height="24"> | **Running** | A monitored workflow is in progress. |
| <img src="assets/status-indicators/passed.png" alt="Green fuel-can icon" width="24" height="24"> | **Passed** | A workflow succeeded. The green indicator remains for five minutes or until the bar icon is clicked. |
| <img src="assets/status-indicators/failed.png" alt="Theme-urgent fuel-can icon" width="24" height="24"> | **Failed** | The most recent monitored workflow failed. |

Idle uses the theme's foreground color and Failed uses its urgent color. Passed
uses a brighter green on dark themes and a darker green on light themes so it
remains readable. Theme-dependent colors may differ from the examples above.

## Requirements

- Omarchy Quattro
- `gh`, when using the built-in GitHub CLI source
- `git`
- `secret-tool` when adding GitHub token or Forgejo sources (provided by
  libsecret on Omarchy)

Selected repositories must have a GitHub or Forgejo Actions workflow before a
push can progress from the cyan checking state to amber running and a completed
state.

Authenticate GitHub CLI before using the widget:

```sh
gh auth login
```

You can instead add one or more named GitHub token sources. Fine-grained tokens
are recommended: select the repositories to monitor and grant **Actions:
Read-only** repository permission. Classic tokens are supported for
compatibility, but accessing private repositories requires the broad `repo`
scope, which includes write access. The `workflow` scope is not required.

## Install

```sh
omarchy plugin add https://github.com/cbullard/omarchy-git-actions-status.git --enable
```

GAS includes its Linux x86-64 backend, so users do not need to install Go.

If needed, place it on the right side of the bar:

```sh
omarchy bar put io.github.cbullard.github-actions --section right
```

## Usage

Click the Actions icon and open **Setup**. GitHub is available through the
authenticated GitHub CLI. Use **Add GitHub token source** to connect another
GitHub account with a fine-grained or classic personal access token. Each token
source has its own name, repository list, and keyring entry, so personal, work,
and automation accounts can be connected at the same time.

The optional `GAS.desktop` launcher entry opens the panel directly and is
searchable by **GAS** or **Git Actions Status**. Install the launcher command,
desktop entry, and icon from the plugin directory:

```sh
plugin_dir="$HOME/.config/omarchy/plugins/io.github.cbullard.github-actions"
install -Dm755 "$plugin_dir/gas" "$HOME/.local/bin/gas"
install -Dm644 "$plugin_dir/GAS.desktop" "$HOME/.local/share/applications/GAS.desktop"
install -Dm644 "$plugin_dir/assets/gas-icon.png" \
  "$HOME/.local/share/icons/hicolor/512x512/apps/io.github.cbullard.github-actions.png"
```

It calls the plugin's shell IPC endpoint without opening a separate application
window. The same `gas` command opens the panel from a terminal.

Use **Add Forgejo source** to connect a local or remote Forgejo instance with
its base URL and an access token. Forgejo URLs are not fixed to the bundled
local test server: for example,
`http://forgejo.localhost:3000` and `https://git.example.com` are both valid.

Choose a **Local project folder** in Setup so repository remotes and checked-out
branches can be detected. Then open **Repos** and select repositories from any
combination of connected sources. Repositories are stored with a source-qualified
identity, so repositories with the same `owner/name` on different servers can
both be monitored.

The **Status** tab shows the latest run for each selected repository. Local
repositories are filtered to the branch currently checked out; remote-only
repositories show their latest run. Click a run to open it on its source.

Right-click the bar icon to refresh immediately. The plugin polls every 15
seconds while a run is active and every two minutes otherwise.

### Monitoring modes

The Setup tab offers three monitoring modes:

- **On push only** starts a short five-second polling burst after a push from
  this computer and stops when the new run completes or the detection timeout
  expires.
- **Scheduled polling only** checks GitHub at the selected background interval.
- **On push + scheduled polling** combines fast local push detection with a
  fallback for runs started by collaborators, schedules, or a source's website.

Background and active-run polling intervals and the push detection timeout are
configurable. The push detection timeout determines how long the icon remains
cyan while waiting for the destination source to create a workflow run. Push
detection uses the actual remote passed to Git's `pre-push` hook, so a local
repository with both GitHub and Forgejo remotes can monitor either or both.
The plugin never replaces an existing hook; any conflict is reported in Setup.
Disabling push monitoring removes only hooks marked as managed by this plugin.

## Data and security

### What GAS can access

GAS runs with the same permissions as your signed-in Linux user. It does not
run as root, but Omarchy plugins are not isolated in a sandbox. Only install
plugins from sources you trust.

GAS uses its bundled backend together with `gh`, `git`, `secret-tool`, and
Omarchy's notification command. It reads repository paths, remotes, branches,
and workflow status. GAS does not upload your source code. A normal Git push
still sends code only to the remote configured in that repository.

### How credentials are protected

If you connect through GitHub CLI, `gh` continues to manage and protect that
login. Adding a token-based GitHub connection does not change the account
currently used by GitHub CLI.

GitHub and Forgejo tokens entered in GAS are passed directly to its backend
over standard input. They are not placed in process arguments or written to
the GAS configuration file. Tokens are stored in your desktop keyring through
the Linux Secret Service.

### What is stored locally

GAS stores non-secret settings such as project folders, source names and
addresses, watched repositories, and polling options in:

```text
~/.config/omarchy/github-actions.json
```

Access tokens are not stored in this file.

Recent workflow information and local push timestamps are stored in:

```text
~/.local/state/omarchy/github-actions/
```

This state lets GAS recognize changes and decide when to send a notification.
It does not contain access tokens.

### Network connections

Token-based GitHub sources connect directly to `api.github.com`. Forgejo
sources connect to the server address entered during setup. HTTPS certificates
are validated normally. GAS warns before saving a non-local Forgejo address
that uses plain HTTP because its access token would not be protected by TLS.
Local test servers can use HTTP because their traffic does not leave the
machine; remote servers should use HTTPS.

## Development

### Rebuilding the backend

The backend source is included in `backend_go.go` and uses only the Go standard
library. To reproduce the bundled executable:

```sh
go test ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  go build -buildvcs=false -trimpath -ldflags="-s -w -buildid=" -o backend-go .
```

### Local Forgejo integration environment

A loopback-only Forgejo server and Actions runner are available for developing
and testing self-hosted provider support without a VPS:

```sh
./test/forgejo/manage.sh up
./test/forgejo/manage.sh smoke
```

See [`test/forgejo/README.md`](test/forgejo/README.md) for credentials, service
management, and reset commands. Generated credentials and instance data stay
outside Git.

It reads the same configuration and supports the same commands. Repository
identifiers are source-qualified (`github:owner/repository` or
`forgejo-name:owner/repository`):

```sh
./backend-go config
./backend-go options
./backend-go status
./backend-go set-root ~/Code
./backend-go sources
printf '%s\n' "$TOKEN" | ./backend-go save-github-source '' 'Work GitHub'
./backend-go set-selections '["github:owner/repository"]'
```

The bundled executable currently supports Linux x86-64, the architecture
supported by Omarchy.

## Remove

```sh
~/.config/omarchy/plugins/io.github.cbullard.github-actions/backend-go uninstall
omarchy plugin remove io.github.cbullard.github-actions
```

The first command removes only `pre-push` hooks managed by this plugin. Existing
hooks are never altered. Removing the plugin does not delete its configuration
or state files, so settings are retained if it is installed again.

## Trademark

GitHub and the GitHub logo are trademarks of GitHub, Inc. This independent
plugin integrates with GitHub but is not affiliated with, sponsored by, or
endorsed by GitHub.

## License

MIT
