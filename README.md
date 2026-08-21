# GitHub Actions Status for Omarchy

An Omarchy Quattro bar widget for monitoring GitHub Actions across selected
repositories. It discovers repositories through the authenticated GitHub CLI,
can suggest GitHub remotes found below a local project folder, and opens recent
workflow runs directly on GitHub.

## Screenshots

### Recent workflow status

![GitHub Actions Status panel showing a successful workflow](status.png)

### Repository and monitoring setup

![GitHub Actions Status setup panel with push-only monitoring](setup.png)

## Features

- Fixed GitHub status icon in the Omarchy bar
- Cyan while checking GitHub for a new workflow
- Amber while a workflow is running
- Green for five minutes after success, or until acknowledged by clicking
- Red when the most recent monitored workflow failed
- Status and Setup tabs
- Local Git repository discovery and current-branch awareness
- Searchable selection from repositories accessible to the GitHub account
- Desktop notification when an observed running workflow completes

## Requirements

- Omarchy Quattro
- `gh`, authenticated with access to the repositories being monitored
- `git`

Selected repositories must have a GitHub Actions workflow before a push can
progress from the cyan checking state to amber running and a completed state.

Authenticate GitHub CLI before using the widget:

```sh
gh auth login
```

The `repo` and `workflow` token scopes are sufficient for private repositories
and workflow status.

## Install

```sh
omarchy plugin add https://github.com/cbullard/omarchy-github-actions.git --enable
```

If needed, place it on the right side of the bar:

```sh
omarchy bar put io.github.cbullard.github-actions --section right
```

## Usage

Click the GitHub icon and open **Setup**. Choose the folder containing your
local projects, then select one or more repositories from the searchable list.

The **Status** tab shows the latest run for each selected repository. Local
repositories are filtered to the branch currently checked out; GitHub-only
repositories show their latest run. Click a run to open it on GitHub.

Right-click the bar icon to refresh immediately. The plugin polls every 15
seconds while a run is active and every two minutes otherwise.

### Monitoring modes

The Setup tab offers three monitoring modes:

- **On push only** starts a short five-second polling burst after a push from
  this computer and stops when the new run completes or the detection timeout
  expires.
- **Scheduled polling only** checks GitHub at the selected background interval.
- **On push + scheduled polling** combines fast local push detection with a
  fallback for runs started by collaborators, schedules, or GitHub's website.

Background and active-run polling intervals and the push detection timeout are
configurable. The push detection timeout determines how long the icon remains
cyan while waiting for GitHub to create a workflow run. Push detection uses a
managed `pre-push` hook in each selected local repository. The plugin never
replaces an existing hook; any conflict is reported in Setup. Disabling push
monitoring removes only hooks marked as managed by this plugin.

## Data and security

Omarchy plugins run unsandboxed with the current user's permissions. This
plugin executes its bundled Go backend, `gh`, `git`, and Omarchy's native
notification command. It does not
store a GitHub token; authentication remains managed by GitHub CLI.

Configuration is stored at:

```text
~/.config/omarchy/github-actions.json
```

Observed run state used for transition notifications is stored below:

```text
~/.local/state/omarchy/github-actions/
```

## Go backend

The plugin includes a statically linked Linux x86-64 Go backend, so installing
the plugin does not require a Go toolchain. Its complete source is included in
`backend_go.go` and uses only the Go standard library.

To reproduce the bundled executable:

```sh
go test ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  go build -trimpath -ldflags="-s -w -buildid=" -o backend-go .
```

It reads the same configuration and supports the same commands:

```sh
./backend-go config
./backend-go options
./backend-go status
./backend-go set-root ~/Code
./backend-go set-selections '["owner/repository"]'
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
