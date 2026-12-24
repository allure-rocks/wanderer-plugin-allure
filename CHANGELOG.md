# Changelog

All notable changes to this plugin are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Send wanderer trails to Allure as private routes with stable
  `wanderer:<trailId>` keys, multipart GPX upload and local request validation.
- Keep routes sent from wanderer out of later imports, and add real-instance
  send coverage for replay, edited tracks, track gaps and token permissions.

## [0.1.0] - 2026-12-24

First release: copy your planned routes from Allure into wanderer. It needs
wanderer 0.21.2 and Allure 0.10.7 or later.

### Added

- Routes saved in Allure become private wanderer trails, with their track, name,
  description, distance, elevation and sport category. New routes arrive with
  each automatic sync.
- Category mapping for 32 sports, with labels in English, French, German,
  Spanish and Dutch.
- Each member connects with their own Allure API token, which only needs the
  permission to read.

### Known limits

- Activities are never copied. A route changed or deleted in Allure is not
  updated in wanderer.
- Members cannot enter the address of the Allure server: an administrator sets
  it in the PocketBase dashboard.
- The first sync of a library of more than about 150 routes can take several
  runs, because Allure limits the number of requests per minute.
- Sending trails from wanderer to Allure is not available yet.
