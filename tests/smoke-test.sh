#!/bin/bash
# Smoke test of a GeoNetwork image, run by the CI before publishing and usable locally:
#
#   tests/smoke-test.sh <image> [schema ...]
#
# Starts the image as OpenShift does (arbitrary UID in group 0, read-only root filesystem,
# no capabilities, writable paths on tmpfs and a volume for the data dir) and checks:
# - the health check passes (Jeeves started and the database answers; H2 here);
# - the arbitrary UID is registered through nss_wrapper in the Tomcat process;
# - the static file used by the chart probes answers;
# - every schema given as argument is registered (/srv/api/standards);
# - after a restart, the schema plugins are synced from the image to the data dir.
#
# STARTUP_TIMEOUT (seconds, default 600) bounds each start.
set -euo pipefail

IMAGE=${1:?usage: $0 <image> [schema ...]}
shift
SCHEMAS=("$@")
STARTUP_TIMEOUT=${STARTUP_TIMEOUT:-600}
RUN_UID=1000680000

NAME="gn-smoke-$$"
VOLUME="gn-smoke-data-$$"

cleanup() {
    docker rm -f "$NAME" > /dev/null 2>&1 || true
    docker volume rm "$VOLUME" > /dev/null 2>&1 || true
}
trap cleanup EXIT

fail() {
    echo "FAIL: $*" >&2
    echo "----- container logs (last 200 lines) -----" >&2
    docker logs --tail 200 "$NAME" >&2 || true
    exit 1
}

ok() {
    echo "ok: $*"
}

# Waits for the image health check; fails if the container stops or the timeout expires
wait_healthy() {
    local start=$SECONDS
    until docker exec "$NAME" healthcheck > /dev/null 2>&1; do
        if [[ $(docker inspect -f '{{.State.Running}}' "$NAME") != "true" ]]; then
            fail "container stopped (exit code $(docker inspect -f '{{.State.ExitCode}}' "$NAME"))"
        fi
        if (( SECONDS - start > STARTUP_TIMEOUT )); then
            fail "not healthy after ${STARTUP_TIMEOUT}s"
        fi
        sleep 5
    done
    ok "healthy after $(( SECONDS - start ))s"
}

# The named volume starts with the image content and modes of the data dir (group 0 writable),
# like a volume prepared for an arbitrary UID in group 0
docker volume create "$VOLUME" > /dev/null

echo "== $IMAGE: start as UID $RUN_UID:0 with a read-only root filesystem"
docker run -d --name "$NAME" \
    --user "$RUN_UID:0" \
    --read-only \
    --tmpfs /tmp \
    --tmpfs /usr/local/tomcat/temp \
    --tmpfs /usr/local/tomcat/work \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    -v "$VOLUME:/srv/geonetwork/data" \
    "$IMAGE" > /dev/null

wait_healthy

[[ $(docker exec "$NAME" id -u) == "$RUN_UID" ]] || fail "not running as UID $RUN_UID"
ok "running as UID $RUN_UID"

# kubectl/docker exec sessions do not inherit LD_PRELOAD: read it from the Tomcat process
user=$(docker exec "$NAME" bash -c \
    'env $(tr "\0" "\n" < /proc/1/environ | grep -E "^(LD_PRELOAD|NSS_WRAPPER_PASSWD|NSS_WRAPPER_GROUP)=") whoami') \
    || fail "nss_wrapper: whoami failed in the Tomcat environment"
[[ $user == "geonetwork" ]] || fail "nss_wrapper: expected user geonetwork, got $user"
ok "nss_wrapper registers UID $RUN_UID as geonetwork"

code=$(docker exec "$NAME" curl -s -o /dev/null -w '%{http_code}' \
    http://localhost:8080/geonetwork/images/logos/favicon.png)
[[ $code == "200" ]] || fail "favicon.png answered $code"
ok "favicon.png answers 200"

standards=$(docker exec "$NAME" curl -fsS -H 'Accept: application/json' \
    http://localhost:8080/geonetwork/srv/api/standards) || fail "/srv/api/standards failed"
for schema in "${SCHEMAS[@]}"; do
    grep -Eq "\"name\" *: *\"${schema//./\\.}\"" <<< "$standards" || fail "schema $schema not registered"
    ok "schema $schema registered"
done

# First start: GeoNetwork itself copied the schemas, so the entrypoint had nothing to sync
if docker logs "$NAME" 2>&1 | grep -q 'WARNING: schema plugins'; then
    fail "schema sync warning on the first start"
fi

echo "== $IMAGE: restart with the same data dir"
docker restart "$NAME" > /dev/null
wait_healthy

logs=$(docker logs "$NAME" 2>&1)
grep -q 'Schema plugins synced from the image' <<< "$logs" || fail "schema plugins not synced on restart"
if grep -q 'WARNING: schema plugins' <<< "$logs"; then
    fail "schema sync warning on restart"
fi
ok "schema plugins synced on restart"

echo "== $IMAGE: smoke test passed"
