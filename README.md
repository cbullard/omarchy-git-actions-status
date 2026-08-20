# GitHub Actions for Omarchy

An Omarchy Quattro bar widget for monitoring GitHub Actions across selected
repositories. It discovers repositories through the authenticated GitHub CLI,
can suggest GitHub remotes found below a local project folder, and opens recent
workflow runs directly on GitHub.

## Features

- Fixed GitHub status icon in the Omarchy bar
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
- Python 3.11 or newer
- `notify-send` for completion notifications (optional)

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

## Data and security

Omarchy plugins run unsandboxed with the current user's permissions. This
plugin executes `gh`, `git`, Python, and optionally `notify-send`. It does not
store a GitHub token; authentication remains managed by GitHub CLI.

Configuration is stored at:

```text
~/.config/omarchy/github-actions.json
```

Observed run state used for transition notifications is stored below:

```text
~/.local/state/omarchy/github-actions/
```

## Experimental Go backend

The plugin currently uses `backend.py` by default. A standard-library-only Go
implementation with the same command and JSON contract is included for local
evaluation without removing or replacing the Python backend.

Build and test it with:

```sh
go test ./...
mkdir -p bin
go build -trimpath -o bin/github-actions-backend .
```

It reads the same configuration and supports the same commands:

```sh
./bin/github-actions-backend config
./bin/github-actions-backend options
./bin/github-actions-backend status
./bin/github-actions-backend set-root ~/Code
./bin/github-actions-backend set-selections '["owner/repository"]'
```

The local `bin/` directory is intentionally ignored by Git. Publishing the Go
backend as the default would require architecture-specific release binaries or
a documented local build step.

## Remove

```sh
omarchy plugin remove io.github.cbullard.github-actions
```

Removing the plugin does not delete its configuration or state files.

## Trademark

GitHub and the GitHub logo are trademarks of GitHub, Inc. This independent
plugin integrates with GitHub but is not affiliated with, sponsored by, or
endorsed by GitHub.

## License

MIT
