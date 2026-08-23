# Local Forgejo integration environment

This harness runs Forgejo and a Forgejo Actions runner locally so provider
support can be developed without depending on a VPS. HTTP and SSH are bound to
loopback only, registration is disabled, and generated credentials are ignored
by Git.

## Start

```sh
./test/forgejo/manage.sh up
```

Forgejo is available at <http://forgejo.localhost:3000/> and Git-over-SSH is
available on `forgejo.localhost:2222`. Display the generated local test login
and API token with:

```sh
./test/forgejo/manage.sh credentials
```

Run a Git push and Forgejo Actions smoke test with:

```sh
./test/forgejo/manage.sh smoke
```

The smoke repository and workflow run are shown at
<http://forgejo.localhost:3000/forgejo-admin/actions-smoke/actions>.

## Validate a VPS instance

The repository includes `.forgejo/workflows/gas-smoke.yml` for validating a
remote Forgejo instance with GAS. It runs on every push, can also be started
manually from Forgejo's Actions page, and stays active for 45 seconds so GAS
has time to observe the running state before it succeeds.

Before pushing, confirm that Actions is enabled for the repository and that an
online runner advertises the `docker` label. If the runner uses another label,
change `runs-on` in the workflow to match it.

Create a private repository on the VPS, add it as a remote for this clone, and
push the branch containing the workflow. Then add the Forgejo instance in GAS
Setup, select the repository in Repos, and push another commit. Verify that:

- GAS discovers the repository through the Forgejo source and matches this
  local clone through its VPS remote.
- The push changes GAS from checking to running and then passed.
- The run link opens the matching Forgejo Actions run.
- A completion notification is shown.
- Scheduled polling and manual refresh return the same latest run.

No secrets or third-party actions are used by the smoke workflow.

## Operate

```sh
./test/forgejo/manage.sh status
./test/forgejo/manage.sh logs
./test/forgejo/manage.sh down
```

`down` preserves the database, runner registration, and local credentials. To
delete all local Forgejo state and start fresh:

```sh
./test/forgejo/manage.sh reset --yes
```

The runner is attached to a dedicated Docker network and does not mount the
host Docker socket into workflow containers. Treat workflows as executable
code anyway and use this environment only with trusted local repositories.
