# Roadmap

Working notes for extending Git Actions Status to additional Git hosting
providers. Do not add credentials, access tokens, private hostnames, or other
infrastructure secrets to this file.

## Forgejo and Gitea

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
- Validate the finished provider against a VPS-hosted instance before release.

## Documentation and release

- [x] Support multiple named GitHub accounts through keyring-backed personal
  access tokens while retaining the built-in GitHub CLI source.
- [x] Keep GitHub token sources independent from the active `gh` account by
  querying the GitHub REST API directly.

- Document only providers that have been tested end to end.
- [x] Add source-specific setup and dependency instructions.
- [x] Update the README after implementation is underway.
- Re-run clean installation and removal tests before publishing provider
  support.
