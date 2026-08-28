# Roadmap

Working notes for extending Git Actions Status to additional Git hosting
providers. Do not add credentials, access tokens, private hostnames, or other
infrastructure secrets to this file.

## Forgejo

- [x] Develop and test first against the reproducible local Forgejo environment in
  `test/forgejo`.
- [x] Confirm the server version, instance URL format, Actions support, API
  authentication, and runner behavior.
- [x] Create source adapters while preserving the existing GitHub integration.
- [x] Reuse the source-neutral local Git discovery, managed `pre-push` hooks,
  push-trigger state, polling modes, colors, panel UI, and notifications.
- [x] Add source detection for every remote in a local repository.
- [x] Add the Status, Repos, and Setup flow, with Sources in Setup and combined
  repository selection in Repos.
- [x] Store authentication outside the plugin configuration whenever an existing
  provider CLI or secure credential store can manage it.
- [x] Support local and custom-domain Forgejo instances without weakening
  certificate validation.
- [x] Map source-specific workflow states into the existing checking, running,
  success, failure, and idle states.
- [ ] Test push discovery, scheduled polling, manual refresh, notifications, run
  links, reinstall, and safe removal against the self-hosted provider.
- [x] Validate the finished provider against a VPS-hosted instance before release.

## Gitea

- [x] Add Gitea as a distinct source type while sharing compatible repository,
  authentication, remote-matching, and workflow-run mechanics with Forgejo.
- [x] Support both Gitea's current workflow-run fields and Forgejo's response
  fields without changing the normalized GAS status model.
- [x] Add Gitea source creation, editing, testing, removal, and token storage to
  Setup.
- [x] Add a reproducible loopback-only Gitea and Gitea Runner environment in
  `test/gitea`.
- [x] Run a pushed Gitea Actions smoke workflow and verify repository discovery,
  normalized status, run links, and persisted server and runner state.
- [x] Verify the complete panel flow, push-trigger detection, scheduled polling,
  notifications, and safe source removal with Gitea selected in GAS.
- [x] Handle active Gitea runs whose API response uses Unix-epoch placeholder
  completion timestamps, and verify the live running-to-success transition.
- [ ] Validate against an independently hosted Gitea instance before release.

## GitLab

- [x] Develop GitLab support on a separate branch after publishing the completed
  local Gitea milestone; keep provider implementations isolated.
- [x] Introduce a GitLab pipeline adapter for GitLab.com and self-managed
  instances without exposing provider-specific terminology in the shared model.
- [x] Add keyring-backed GitLab personal access tokens, current-user connection
  tests, member-project discovery, nested-group remote matching, and normalized
  latest-pipeline status.
- [x] Add GitLab source creation and editing to Setup, including server URL and
  `read_api` scope guidance.
- [x] Verify the self-managed GAS flow through connection, private-project
  discovery, repository selection, pipeline links, and a live normalized
  running-to-success transition.
- [x] Validate against a self-managed GitLab CE instance and a pushed
  runner-backed pipeline before release.
- [x] Commit GitLab support on `feat/gitlab-support` and push commit `657fc8f`
  to `origin/feat/gitlab-support`.
- [ ] Resume the GitLab.com smoke test by creating a temporary private
  `gas-smoke-test` project initialized with a README, adding a small successful
  pipeline, and connecting it to GAS with a personal access token limited to
  the `read_api` scope.
- [ ] Verify GitLab.com project discovery, repository selection, pipeline status
  and link handling, current-branch filtering from a matched local clone, and
  completion notifications before release.

## Documentation and release

- [x] Publish GAS in the Omarchy plugin marketplace.
- [x] Support multiple named GitHub accounts through keyring-backed personal
  access tokens while retaining the built-in GitHub CLI source.
- [x] Keep GitHub token sources independent from the active `gh` account by
  querying the GitHub REST API directly.

- [x] Document only providers that have been tested end to end locally.
- [x] Add source-specific setup and dependency instructions.
- [x] Update the README after implementation is underway.
- [x] Push the committed Gitea milestone and create the GitLab feature branch
  from a clean `main`.
- [ ] Re-run clean installation and removal tests before publishing provider
  support.
- [ ] Validate the release candidate on independently hosted Forgejo and Gitea
  instances.

## Release preflight

- [ ] Add a single `scripts/preflight` entry point for manifest validation, Go
  tests, a temporary reproducible backend build, QML linting, and secret checks.
- [ ] Pin a known commit of the public Omarchy plugin marketplace tooling and
  cache its checkout outside the plugin repository.
- [ ] Add a small local adapter around the marketplace's exported security
  analysis so it scans tracked and new non-ignored working-tree files before
  they are pushed.
- [ ] Add a remote mode that reruns the marketplace security baseline against
  the exact public commit SHA after pushing.
- [ ] Run the same preflight entry point in GitHub Actions so local and hosted
  checks share one implementation.
- [ ] Reuse the preflight framework for DefThis while keeping each plugin's own
  language-specific tests.
