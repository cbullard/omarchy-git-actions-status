# Local Gitea integration environment

This harness runs Gitea and its Actions runner locally so Gitea provider
support can be developed without using a hosted instance. HTTP and SSH are
bound to loopback only, registration is disabled, and generated credentials
are ignored by Git.

## Start

```sh
./test/gitea/manage.sh up
```

Gitea is available at <http://gitea.localhost:3100/> and Git-over-SSH is
available on `gitea.localhost:2223`. Display the generated local test login and
API token with:

```sh
./test/gitea/manage.sh credentials
```

Run a Git push and Gitea Actions smoke test with:

```sh
./test/gitea/manage.sh smoke
```

The smoke repository and workflow run are shown at
<http://gitea.localhost:3100/gitea-admin/actions-smoke/actions>.

## Operate

```sh
./test/gitea/manage.sh status
./test/gitea/manage.sh logs
./test/gitea/manage.sh down
```

`down` preserves the database, runner registration, and local credentials. To
delete all local Gitea state and start fresh:

```sh
./test/gitea/manage.sh reset --yes
```

The runner and workflow containers use a dedicated Docker network. Treat
workflows as executable code and use this environment only with trusted local
repositories.
