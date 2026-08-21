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
