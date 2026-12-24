# Contributing

## Development checks

Run the focused checks before submitting a change:

```sh
make tidy test vet build
make integration-test
make check-signoff
```

The integration test starts real Allure and wanderer containers, uses only
synthetic routes and throwaway credentials, and removes its own Compose project
on success or failure. Docker, Make and a POSIX shell are its only host
prerequisites. Use `KEEP=1 make integration-test` to inspect a failed or
successful stack; the optional browser profile and image overrides are
documented in the README. `make integration-rate-test` is the separate, longer
200-route rate-limit measurement; it is not part of the default run.

Keep generated `dist/` output out of Git. Update the README, changelog,
integration expectations and fixtures when the provider contract or its
limitations change.

## Releasing

1. Change `version` in `plugin.json` and add the matching section to
   `CHANGELOG.md` in the release pull request.
2. After the pull request merges, push the matching `v*` tag. The release
   workflow checks both versions, runs the tests and creates a **draft** release
   with `wanderer-plugin-allure.tar.gz` and `SHA256SUMS` attached.
3. Download the draft attachments, verify the checksum and extract the archive.
   Run `PLUGIN_BUNDLE=/path/to/extracted/allure make integration-test` against
   those extracted files.
4. Publish the draft release only after the attached archive passes that test.

## Developer Certificate of Origin

Every commit, including amendments and dependency-only changes, must carry a
Developer Certificate of Origin sign-off. Use your real name and an email
address where you can receive mail; a GitHub noreply address is acceptable.

Always commit with:

```sh
git commit --signoff -m "Describe the change"
```

Before **every** push or pull request, run:

```sh
make check-signoff
```

The script checks every commit ahead of `origin/main` when that ref exists.
Before the remote repository has been created, it checks every commit reachable
from `HEAD`, not just the tip.

If the trailer is missing from `HEAD`, amend before pushing:

```sh
git commit --amend --signoff --no-edit
make check-signoff
```

For an older commit, rebase and amend that commit instead; amending only the tip
does not repair the earlier history. Do not rely on CI to catch a missing
sign-off.
