#!/bin/sh
set -eu

# Docker, Make and a POSIX shell are the only host prerequisites. All HTTP
# drivers and Allure seeds run in disposable containers from the Allure image.
cd "$(dirname "$0")/.."
MODE=${1:-default}
COMPOSE_FILE=integration/compose.yaml
SUPER_EMAIL=admin@example.test
SUPER_PASSWORD=integration-superuser-password

if [ "$MODE" = "send" ] && { [ -z "${WANDERER_DB_IMAGE:-}" ] || [ -z "${ALLURE_IMAGE:-}" ]; }; then
  printf '%s\n' 'integration-send-test requires WANDERER_DB_IMAGE and ALLURE_IMAGE to be set to the unreleased images' >&2
  exit 2
fi

NEXT_WANDERER=${NEXT_WANDERER:-0}
if [ -n "${WANDERER_DB_IMAGE:-}" ]; then
  NEXT_WANDERER=1
fi

compose() {
  docker compose --project-name wanderer-allure-it -f "$COMPOSE_FILE" "$@"
}

cleanup() {
  status=$?
  trap - EXIT
  if [ "${KEEP:-0}" = "1" ]; then
    printf '%s\n' "KEEP=1: leaving the wanderer-allure-it stack in place"
    printf '%s\n' "Open the web UI with: docker compose --project-name wanderer-allure-it -f $COMPOSE_FILE --profile browser up -d web"
  else
    compose --profile browser down --volumes --remove-orphans
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Only this file's own Compose project is ever removed.
compose --profile browser down --volumes --remove-orphans >/dev/null 2>&1 || true
compose up -d --wait --wait-timeout "${STARTUP_TIMEOUT:-900}" allure-db search allure
# Create the superuser before the server logs its one-time installation URL.
compose run --rm --no-deps -T wanderer superuser upsert "$SUPER_EMAIL" "$SUPER_PASSWORD" --dir=/pb_data
compose up -d --wait --wait-timeout "${STARTUP_TIMEOUT:-900}" wanderer

run_driver() {
  compose run --rm --no-deps -T -u root \
    -e IT_PHASE="$1" \
    -e ROUTE_COUNT="${ROUTE_COUNT:-55}" \
    -e SYNC_TIMEOUT="${SYNC_TIMEOUT:-600}" \
    -e WANDERER_URL=http://wanderer:8090 \
    -e ALLURE_URL=http://allure:3000 \
    -e NEXT_WANDERER="$NEXT_WANDERER" \
    allure ruby /integration/test.rb
}

case "$MODE" in
  default)
    run_driver main
    compose stop allure
    run_driver stopped
    compose up -d --wait --wait-timeout "${STARTUP_TIMEOUT:-900}" allure
    run_driver after-stop
    ;;
  rate)
    ROUTE_COUNT=${ROUTE_COUNT:-200}
    export ROUTE_COUNT
    run_driver rate
    ;;
  send)
    ROUTE_COUNT=0
    export ROUTE_COUNT
    run_driver send
    ;;
  *)
    printf 'usage: %s [default|rate|send]\n' "$0" >&2
    exit 2
    ;;
esac

printf 'Integration %s run passed\n' "$MODE"
