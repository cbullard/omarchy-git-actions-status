---
name: gas-release
description: Prepare and publish versioned GitHub Releases for GAS. Use when finishing GAS changes intended to ship, choosing or bumping a version, writing update notes, validating a release, creating a tag, or publishing a GitHub Release.
---

# GAS Release

Treat a published stable GitHub Release as GAS's update boundary. A push to
`main` alone must not notify users. Preparing a release does not authorize
pushing commits, tags, or releases; obtain explicit user authorization before
each externally mutating stage that has not already been requested.

## Release invariants

- Keep `main` deployable. GAS's Omarchy update command pulls `main`, so do not
  leave unreviewed changes there beyond the commit described by the release.
- Use one version everywhere: manifest `X.Y.Z`, tag `vX.Y.Z`, and GitHub Release
  title `GAS vX.Y.Z`.
- Publish only stable `X.Y.Z` releases. The in-app checker intentionally ignores
  drafts, prereleases, malformed tags, and releases whose tagged manifest does
  not match the tag.
- Put release notes in `release-notes/vX.Y.Z.md`. Begin with concise Markdown
  bullets written for users; GAS displays the first four bullets in its dialog.
- Keep the bundled `linux/amd64` and `linux/arm64` backend archives reproducible
  and synchronized with `backend_go.go`, `go.mod`, and the checked-in build
  recipe. Users must not need Go to install or update GAS.
- Any action that restarts the Omarchy shell must use
  `Quickshell.execDetached`; a managed `Process` is destroyed with the shell
  after it receives the exit request and may never launch the replacement.
- Do not rewrite or move an existing release tag without explicit direction.

## Prepare

1. Inspect the worktree, branch, recent history, manifest version, and existing
   tags/releases. Preserve unrelated user changes.
2. Confirm which completed changes are shipping and choose the version. Respect
   an established or user-specified version; otherwise explain the proposed
   semantic-version increment.
3. When backend source or its recipe changes, run `scripts/build-backends` and
   review the regenerated checksums and build information.
4. Update `manifest.json` and write `release-notes/vX.Y.Z.md`. Notes should say
   what users experience, not merely repeat commit subjects.
5. Run normal implementation tests before committing. Never report a release as
   ready while required checks fail.
6. Commit the release-ready tree and, when authorized, push `main`.

## Validate and publish

Once the tree is clean and local `main` exactly matches `origin/main`, run:

```sh
scripts/release --check X.Y.Z release-notes/vX.Y.Z.md
```

This checks the branch, manifest, notes, upstream commit, GitHub authentication,
reproducible backend artifacts, a no-Go bundled-backend launch, Go tests, QML
lint, Omarchy plugin validation, and whitespace. Resolve failures instead of
bypassing them.

After the user explicitly authorizes publication, run:

```sh
scripts/release X.Y.Z release-notes/vX.Y.Z.md
```

The script asks for final confirmation, creates and pushes an annotated tag,
and publishes the GitHub Release. Do not pass `--yes` unless the user explicitly
requested a non-interactive publication.

Afterward, verify the release with `gh release view vX.Y.Z` and confirm that its
tag resolves to the released commit. If publication fails after the tag was
pushed, inspect the existing tag and resume release creation; do not delete or
recreate it automatically.

## Second-machine smoke test

Prefer a clean Git-managed GAS installation on another Omarchy machine for an
end-to-end check. Before the update, run the installed `backend config` with a
fresh temporary `XDG_CACHE_HOME` on a machine without Go to prove the bundled
backend bootstraps independently. Use Help's **Check for updates** button to
bypass the daily cache and query the real published release. Clearing only
GAS's `update-check.json` cache is a fallback for older staged builds and still
requires explicit permission. Verify the header label, tooltip, release
highlights, full-notes link, and manual command before running the update.
After the update, verify the header changes to **RELOAD**, Help shows the loaded
and installed versions, and **Reload GAS** restarts the shell. Then verify the
new version is loaded, `qs list --all` reports a running shell instance, and no
update or reload notice remains.

The first release containing reload detection is another bootstrap exception:
the previously loaded version cannot expose a control it does not contain. Put
an explicit one-time `omarchy restart shell` instruction among the first four
release-note bullets, then test automatic **RELOAD** detection with a staged
future installed version before publishing.

The first release containing the checker is a bootstrap exception: an unchanged
older installation cannot discover code it does not yet have. A controlled
clean test branch with the new checker and the older manifest version may be
used to exercise that first real Release response. Clearly identify this as
test staging, preserve the original branch/commit, and restore the ordinary
clean branch before exercising `omarchy plugin update`; otherwise the updater's
required fast-forward will correctly refuse the divergent test commits.

## Handoff

Report the released version, commit, tag, Release URL, checks run, and whether
normal update detection has been restored in the locally installed preview.
If work stopped before publication, state exactly which external steps remain.
