# Local GitLab integration environment

This harness runs GitLab CE and GitLab Runner locally so GitLab provider
support can be developed without using GitLab.com or a VPS. HTTP and SSH are
bound to loopback only, registration is disabled, and generated credentials
are ignored by Git.

GitLab is substantially heavier than Forgejo or Gitea. The stack uses GitLab's
memory-constrained settings and can take several minutes to become ready after
its first start.

## Start

```sh
./test/gitlab/manage.sh up
```

GitLab is available at <http://gitlab.localhost:3200/> and Git-over-SSH is
available on `gitlab.localhost:2224`. Display the generated local test login
and read-only GAS token with:

```sh
./test/gitlab/manage.sh credentials
```

Run a Git push and GitLab CI smoke pipeline with:

```sh
./test/gitlab/manage.sh smoke
```

The private smoke project and pipelines are shown at
<http://gitlab.localhost:3200/root/actions-smoke/-/pipelines>.

## Operate

```sh
./test/gitlab/manage.sh status
./test/gitlab/manage.sh logs
./test/gitlab/manage.sh down
```

`down` preserves the database, runner registration, and local credentials. To
delete all local GitLab state and start fresh:

```sh
./test/gitlab/manage.sh reset --yes
```

The runner and job containers use a dedicated Docker network. The runner uses
the host Docker socket but runs jobs without privileged mode. Treat pipelines
as executable code and use this environment only with trusted local projects.
