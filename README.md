# wanderer plugin for Allure

A TinyGo/Extism plugin that exchanges planned routes between a self-hosted
[Allure](https://allure.rocks) instance and [wanderer](https://wanderer.to).

## Scope and requirements

- **Import** requires **Allure 0.10.7 or later** and **wanderer 0.21.2**. These
  released versions remain supported.
- **Sending** requires the first wanderer release after 0.21.2 that includes
  open-wanderer/wanderer#1645, and the first Allure release after 0.11.0 that
  includes allure-rocks/allure#87. **Neither release is out yet**.
- Planned routes become private wanderer trails with their GPX, name,
  description, distance, elevation and sport category. Both active and inactive
  Allure routes are imported; `active` is not synchronized.
- Cursor pagination follows `next_cursor`. Existing `allure` / route-id
  references are deduplicated by wanderer. Routes whose `import_key` starts with
  `wanderer:` are excluded so a sent trail is not imported back.
- Sending creates a private Allure route keyed by `wanderer:<trailId>`. Replaying
  an unchanged trail creates nothing; an edited track is refused until its route
  is deleted in Allure.
- Activities, updates, deletions and summit logs are not synchronized. An
  existing wanderer trail is not updated when its Allure route changes.

## Privacy

Allure's owner-token GPX export contains the **complete track**, without
applying privacy zones. Imported trails and routes sent to Allure are explicitly
marked `private`, and the manifest keeps `privacy: original` and auto-merge
disabled by default. Routes and trails are copied in full, including parts inside
Allure privacy zones. Do not make those copies public if the track starts at your
home or contains another sensitive place.

The API token is a secret. The manifest restricts connector requests to
`/api/rest/v1/routes`, but anyone who steals the token may be able to use its
Allure scopes elsewhere. Import needs the `read` scope; sending also needs the
`import` scope. Write access is not required.

## Build and test

Docker, Make and a POSIX shell are the host prerequisites. The pinned
`tinygo/tinygo:0.45.0` development image (its digest is in the `Makefile`)
contains Go and TinyGo.

```sh
make tidy test vet build  # modules, simulated-response unit tests, vet, WASM
make package               # reproducible archive and SHA256SUMS
make integration-test      # real Allure + wanderer
make integration-rate-test # rate-limit behavior
make integration-send-test # sending; requires both unreleased image variables
make check-signoff         # DCO trailers on every commit in scope
```

See [integration/README.md](integration/README.md) for the real-instance
harness, including cleanup, `KEEP=1`, the optional browser profile and image
overrides.

The container runs as the host user and keeps the Go module and build caches in
`.cache/` in the checkout. The cache is reused between runs, is ignored by Git
and is not included in `dist/allure`. `dist/` is generated and ignored by Git.
`go.mod` pins the wanderer SDK to
`v0.1.1-0.20261220080608-c41f46f2dc4e`, and `plugin.json` pins its schema to the
same commit (`c41f46f2dc4ed5ac92618bc469cd431b9233992d`). This adds `trailId` for
sending; the import path remains compatible with wanderer 0.21.2.

With Go 1.25 and TinyGo installed directly, the equivalent build commands are:

```sh
go mod tidy
go test ./...
mkdir -p dist/allure
go run github.com/open-wanderer/wanderer/plugins/sdk/cmd/manifestcheck > dist/allure/plugin.json
cp assets/icon.svg dist/allure/icon.svg
tinygo build -target=wasi -scheduler=none -no-debug -o dist/allure/plugin.wasm .
```

## Install

### Download and install a release

1. Download [`wanderer-plugin-allure.tar.gz`](https://github.com/allure-rocks/wanderer-plugin-allure/releases/latest/download/wanderer-plugin-allure.tar.gz)
   and [`SHA256SUMS`](https://github.com/allure-rocks/wanderer-plugin-allure/releases/latest/download/SHA256SUMS)
   from the latest release.
2. In the download directory, verify the archive with GNU
   `sha256sum -c SHA256SUMS`, or with macOS `shasum -a 256 -c SHA256SUMS`.
3. Extract it below wanderer's plugin directory:

   ```sh
   tar -xzf wanderer-plugin-allure.tar.gz -C data/plugins
   ```

   This creates `data/plugins/allure/` containing exactly `plugin.json`,
   `plugin.wasm` and `icon.svg`.
4. Restart the backend. For Docker deployments, mount that directory at
   `/data/plugins`. Plugins are discovered at startup and at the start of each
   sync job.

### Build from source instead

Run `make build`, then copy the generated bundle into wanderer's plugin
directory and restart the backend:

```text
data/plugins/allure/plugin.json
data/plugins/allure/plugin.wasm
data/plugins/allure/icon.svg
```

For Docker deployments, mount that directory at `/data/plugins`.

### Configure the Allure address

In the **PocketBase dashboard as a superuser**, open the Allure record in
`installed_plugins` and add the connector below to its existing `config` JSON.
This collection is administrator-only; ordinary users do not have a field for
it in wanderer's web settings.

```json
{
  "host": {
    "connectors": {
      "allure": {
        "baseURL": "https://allure.example",
        "allowPrivate": false
      }
    }
  }
}
```

`baseURL` is the **root URL of Allure**, without `/api/rest/v1`; the plugin adds
the versioned paths itself. Merge this fragment into the existing `host` object
rather than discarding its category mapping and other defaults. Any explicit
port is accepted. A private Docker address such as `http://allure:3000` needs
`"allowPrivate": true` only on a trusted private network. A missing
`allowPrivate` means `false`.

TLS uses the system roots when `tls` is absent. An administrator can instead
configure `tls.mode: "customCA"` and a CA bundle through the connector
configuration. The plugin never disables certificate verification.

The manifest deliberately ships **no** `hostConfig.connectors` address. This
allows a user to save settings before the administrator configures Allure
without freezing a localhost default into the user's instance.

## Configure each user

1. In Allure, create an API token with the **Read my workouts** permission (the
   `read` scope). To send trails too, also tick **Import files** (the `import`
   scope), then copy the secret once. Import alone needs only `read`.
2. In wanderer, open the Allure plugin's settings and set the bearer secret
   field `token`. In 0.21.2 this window shows the token, category mapping and
   merge settings; it has **no Allure address field**. Planned import is
   provided by the manifest, completed-activity import is unavailable, and
   source privacy remains `original`. Leave auto-merge disabled for a
   one-to-one import.
3. Enable the plugin instance using the toggle on its plugin card.

There is no manual sync button for users in wanderer 0.21.2. An administrator
can open the PocketBase dashboard's **Settings → Crons** page and run the
`plugin-sync` job. It also runs automatically at
`POCKETBASE_CRON_SYNC_SCHEDULE`, default `0 2 * * *` (02:00 daily according to
the backend clock).

Alternatively, a superuser can trigger the same job through PocketBase 0.38's
cron API:

```sh
curl -X POST \
  -H "Authorization: Bearer $POCKETBASE_SUPERUSER_TOKEN" \
  https://wanderer.example/api/crons/plugin-sync
```

Either action runs asynchronously. Poll the user's `plugin_instances` record for
`status`, `last_error` and `last_sync_at`; a successful run ends in `configured`
with an empty `last_error`.

### If the administrator changes the address later

With wanderer 0.21.2, `installed_plugins` is a default. Saving an instance copies
the merged configuration into `plugin_instances.config`, and that copy wins on
later syncs. Changing only the administrator's record does not replace an address
already copied into an instance; an instance with no copied `host.connectors`
value inherits the current administrator value. Edit or clear
`host.connectors.allure` in each affected `plugin_instances` record in the
PocketBase dashboard, then run `plugin-sync`. The web settings window has no
connector field and submits the existing host configuration.

With later wanderer versions, connectors belong only to the administrator. They
are never copied into an instance, and older copies are ignored. The
administrator's new address therefore applies to every instance at the next sync;
no per-instance edit is needed.

Existing trails and external references are not rewritten by an address change.

## Send a trail

Sending needs the unreleased wanderer and Allure versions listed above. On
wanderer 0.21.2, import still works, but sending always fails and creates no route.

On a supported pair:

1. Open the trail's menu, choose **Send to...**, then **Allure**. It becomes a
   private route there. The trail name is sent in the query, so a different name
   or no name inside the GPX does not replace it.
2. The route key is `wanderer:<trailId>`, without the plugin instance ID. Sending
   the same unchanged trail again returns the existing route and creates nothing.
3. If the track changes, Allure refuses the reused key with `geometry_changed`.
   Delete that route in Allure before sending the edited trail again.

Allure accepts one GPX line of at most **20 000 points** and **5 MB** (5 MiB).
Touching parts whose ends are at most **10 metres** apart are joined; a larger
real gap is refused. The plugin does not second-guess Allure's track validation.
Names are optional, trimmed and limited to 120 characters.

Wanderer stores no link after sending. Routes whose keys start with `wanderer:`
are excluded from later imports, preventing an immediate copy back. Sending a
trail that originally came from Allure **can create a second route in Allure**.

Members see only **"Error sending trail"**, whatever the reason. Likely causes
and fixes are:

| Reason | What to do |
| --- | --- |
| wanderer is 0.21.2 or otherwise omits `trailId` | Upgrade to the first wanderer release after 0.21.2 that includes open-wanderer/wanderer#1645. |
| The token lacks `import` | In Allure, tick **Import files** as well as **Read my workouts**, then replace the token. |
| The trail has no GPX | Export or recreate the trail with a valid GPX track. |
| Parts have a real gap over 10 metres | Join only touching parts, or correct the track before sending. |
| The track has over 20 000 points or the file is over 5 MB | Simplify the track or reduce the GPX file. |
| The trail was edited after sending | Delete its route in Allure, then send it again. |
| The connector, hostname or token is rejected | `last_error` is written by a sync, not by a failed send. An administrator should run `plugin-sync`, then read it in PocketBase and check the address, Allure `ALLOWED_HOSTS` and token. |

## Categories

`metadata.providerCategory` carries the exact Allure sport slug. Alongside the
common cycling, running, hiking, walking, skiing and paddling mappings,
`halfbike` maps to **Biking**. `inline_skating`, `ice_skating`,
`open_water_swimming`, `swimrun`, `rowing`, `standup_paddleboarding`,
`windsurfing` and `paragliding` map to **Other**. Every listed sport has an
Allure-provided label in English, French, German, Spanish and Dutch.

Users can edit the wanderer category or subcategory for these listed sports.
The 0.21.2 settings window does not offer arbitrary additional slugs. Unlisted
sports and routes without a sport remain uncategorized rather than assigned an
invented activity or difficulty.

## Sync limits and errors

Wanderer requests 50 items per batch and caps a run at 100 batches. Routes that
already have an external reference are skipped rather than reimported; wanderer
can still fetch detail to backfill missing provider-category metadata. JSON
responses are capped at 4 MiB and GPX downloads at 16 MiB. Larger responses are
rejected rather than truncated.

Allure problem documents map to plugin errors: authentication and scope failures
become `unauthorized`, rate limits become `rate_limited` with
`retryAfterSeconds`, missing routes become `not_found`, and validation failures
become `invalid_request`. A 403 without an Allure problem document, such as
Rails host authorization, is reported as `provider_unavailable` with advice to
check the connector URL and Allure's allowed hosts rather than blaming the
token. Tokens and coordinates are never logged by the plugin.

### Large libraries and rate limits

Allure allows 300 requests per minute per token, and each new route normally
costs two requests (detail and GPX), plus list pagination. The first sync of a
large library can therefore stop after roughly 150 routes with `rate_limited`.
Nothing is lost: later syncs skip existing references and import the rest. With
the default daily schedule, that means roughly one batch per night unless an
administrator runs `plugin-sync` again from the Crons page or through the API.

### Troubleshooting

In wanderer 0.21.2, a failed sync does not show members any message. They only
see a red warning icon beside the date of the last sync, with the tooltip
"Setup error". The messages in this table are in the instance's `last_error`,
which an administrator reads in the PocketBase dashboard. A missing Allure
address is the most likely first-time configuration error.

| Message in `last_error` | Cause | Fix |
| --- | --- | --- |
| `Allure rejected the API token or its scopes: The API token is unknown, revoked or expired.` | The token is invalid, revoked or expired. | Issue a new `read` token in Allure and replace the instance's `token`. |
| `Allure rejected the API token or its scopes: This operation needs the read scope.` | The token lacks the `read` scope. | Issue a token with `read` scope and replace the instance's `token`. |
| `provider_unavailable: connector "allure" is not configured` | No Allure address is configured; this is common on the first sync. | Set `baseURL` in `installed_plugins`. With 0.21.2 only, also edit or clear any copied connector in the affected instance. |
| `provider_unavailable: Get "http://allure:3000/api/rest/v1/routes?limit=50": connector host resolved outside allowed IP policy` | The Allure address is private and `allowPrivate` is false or missing. | Use a public address, or set `allowPrivate: true` for a trusted private network in `installed_plugins`. With 0.21.2 only, also update the affected instance copy. |
| `Allure returned HTTP 403 without a problem document; check the connector baseURL and Allure allowed hosts (ALLOWED_HOSTS)` | The URL is not Allure, or Allure refuses the hostname. | Correct the root URL and add its hostname to Allure's `ALLOWED_HOSTS`. With 0.21.2 only, also update the affected instance copy. |
| `provider_unavailable: Get "http://allure:3000/api/rest/v1/routes?limit=50": failed to resolve connector host: lookup allure on 127.0.0.11:53: no such host` | Allure is stopped, its hostname does not resolve, or the network is unreachable. | Start Allure and check its address, DNS and network connectivity before running `plugin-sync` again. |
| `Wait for the Retry-After delay before sending more requests.` (`code: rate_limited`) | The token exceeded Allure's 300-request-per-minute limit. | Wait for `retry_not_before`, then run `plugin-sync` again; subsequent syncs import the remaining routes. |

## Contributing and DCO

See [CONTRIBUTING.md](CONTRIBUTING.md). Every commit must be created with
`git commit --signoff`, and `make check-signoff` must pass before every push or
pull request. Without an `origin/main`, the check covers every commit reachable
from `HEAD`.
