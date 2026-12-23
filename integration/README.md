# Real-instance integration harness

Run from the repository root:

```sh
make integration-test
```

The default run builds `dist/allure`, starts Allure 0.11.0 and wanderer 0.21.2
with PostgreSQL/PostGIS and Meilisearch, and exercises pagination, incremental
imports, read-only credentials, configuration failures and recovery. Allure's
amd64 image runs with `platform: linux/amd64`; allow time for emulation and
migrations. The separate rate measurement is:

```sh
make integration-rate-test
```

Sending has a separate opt-in test because it needs unreleased versions of both
applications. Until both releases are out, build the images from source: the
`db` directory of wanderer at the merge commit of open-wanderer/wanderer#1645,
and the branch of allure-rocks/allure#87 with `docker build --target app`.
Once those releases exist, their published tags are enough.

```sh
WANDERER_DB_IMAGE=wanderer-db:next \
ALLURE_IMAGE=allure:next \
make integration-send-test
```

Both image variables are required. `ALLURE_PLATFORM` defaults to `linux/amd64`
and can be overridden. The same variables work with `make integration-test` for
next-version imports; the released-host send refusal is skipped when the
wanderer image is overridden because the dedicated send test covers it.

Remove the local images when finished:

```sh
docker image rm wanderer-db:next allure:next
```

Docker, Make and a POSIX shell are the only host prerequisites. Ruby, Rails and
HTTP clients run inside disposable containers. Coordinates are generated, all
credentials are throwaway, and API secrets are written only to a disposable
Docker volume with mode 0600; they are not printed. The harness is deliberately
not part of the GitHub Actions workflow.

The Compose project is `wanderer-allure-it`. Its containers, network and volumes
are removed on success and failure. No other Compose project is stopped, and
pulled images are left in place. To keep the stack for inspection:

```sh
KEEP=1 make integration-test
```

The web image is behind the `browser` profile and is not started by the test.
To open it after a kept run:

```sh
docker compose --project-name wanderer-allure-it \
  -f integration/compose.yaml --profile browser up -d web
```

Then open <http://127.0.0.1:13001>. The ordinary member is
`member@example.test` with password `integration-member-password`; the
PocketBase superuser is `admin@example.test` with password
`integration-superuser-password`. These credentials work only in this
disposable stack. Allure is published at <http://127.0.0.1:13000> and wanderer's
backend at <http://127.0.0.1:18090>. Remove a kept stack explicitly with:

```sh
docker compose --project-name wanderer-allure-it \
  -f integration/compose.yaml --profile browser down --volumes --remove-orphans
```

`PLUGIN_BUNDLE` selects the plugin directory mounted into wanderer and defaults
to `../dist/allure`. Set it to an extracted `allure/` directory to test the
packaged archive rather than a fresh build:

```sh
PLUGIN_BUNDLE=/path/to/extracted/allure make integration-test
```

Image references can be overridden without editing the harness:
`ALLURE_IMAGE`, `WANDERER_DB_IMAGE`, `WANDERER_WEB_IMAGE`, `MEILISEARCH_IMAGE`
and `POSTGIS_IMAGE`. Host ports can be changed with `ALLURE_IT_ALLURE_PORT`,
`ALLURE_IT_WANDERER_PORT` and `ALLURE_IT_WEB_PORT`. `STARTUP_TIMEOUT` and
`SYNC_TIMEOUT` are in seconds. `ROUTE_COUNT` overrides the default 55 routes (or
200 for the rate run). The project name is hard-coded as `wanderer-allure-it`;
inherited Compose project variables are ignored.
