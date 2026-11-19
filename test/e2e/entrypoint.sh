#!/bin/sh
# Entrypoint for the E2E test Docker container
#
# The service broker is a CF app, so it needs a Conjur reachable from inside CF.  Rather than
# depend on an external Conjur (blocked from CF cells by firewalls), this script deploys its
# own: PostgreSQL and Conjur OSS as CF Docker apps in a temporary space, creates the 'pcf'
# account, loads the broker's policy, points the tests at it, runs them, and deletes
# everything on exit.

set -euo pipefail

DB_APP="conjur-e-db-$$"
SRV_APP="conjur-e-srv-$$"
SPACE="conjur-e-cf-space-$$"
ASG_NAME="allow-conjur-$$"
PG_PASSWORD=$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')
CONJUR_DATA_KEY=$(dd if=/dev/urandom bs=32 count=1 2>/dev/null | base64 | tr -d '\n')
DATABASE_URL="postgres://postgres:${PG_PASSWORD}@${DB_APP}.apps.internal:5432/postgres"
POLICY_FILE="$(dirname "$0")/policy.yml"
CREATED_SPACE=false

cleanup() {
    echo "=== Cleaning up CF resources ==="
    cf auth "${CF_USERNAME:-}" 2>/dev/null || true
    if "${CREATED_SPACE}"; then
        cf delete-space -f "${SPACE}" -o system 2>/dev/null || true
    fi
    cf delete-security-group -f "${ASG_NAME}" 2>/dev/null || true
}
trap cleanup EXIT

dump_logs() {
    for app in "${SRV_APP}" "${DB_APP}"; do
        echo "--- ${app} logs ---"
        cf logs "${app}" --recent 2>/dev/null | tail -30 || true
    done
}

die() {
    echo "ERROR: $*" >&2
    dump_logs
    exit 1
}

wait_until() {
    _tries=$1
    shift
    _n=1
    while [ "${_n}" -le "${_tries}" ]; do
        if "$@"; then
            return 0
        fi
        echo "... waiting for '$*' (${_n}/${_tries}) ..."
        sleep 5
        _n=$((_n + 1))
    done
    return 1
}

create_app() {
    _name=$1 _image=$2 _user=$3 _mem=$4
    shift 4
    cf push "${_name}" --docker-image "${_image}" --no-start \
        --health-check-type process -m "${_mem}" --no-manifest "$@"
    _guid=$(cf app "${_name}" --guid)
    _procs=$(cf curl "/v3/apps/${_guid}/processes?types=web")
    _pguid=$(printf '%s' "${_procs}" | tr -d '\n' | \
        sed 's/.*"resources"[^[]*\[[^{]*{"guid" *: *"\([^"]*\)".*/\1/')
    printf '%s' "${_pguid}" | grep -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' >/dev/null ||
        die "could not find the web process of ${_name}; response: $(printf '%s' "${_procs}" | head -c 500)"
    _resp=$(cf curl "/v3/processes/${_pguid}" -X PATCH -d "{\"user\":\"${_user}\"}")
    case "${_resp}" in
        *'"errors"'*) echo "WARNING: setting process user of ${_name} to ${_user} failed: ${_resp}" ;;
    esac
}

postgres_running() {
    [ "$(cf app "${DB_APP}" | awk '/^#0/{print $2}' | head -1)" = "running" ]
}

postgres_accepting() {
    cf logs "${DB_APP}" --recent >/tmp/pg-logs-"$$" 2>/dev/null || true
    grep "database system is ready to accept connections" /tmp/pg-logs-"$$" >/dev/null
}

conjur_serving() {
    _code=$(curl -sk --connect-timeout 5 --max-time 8 -o /dev/null \
        -w "%{http_code}" "https://${ROUTE}/info") || _code=000
    [ "${_code}" = "200" ] || [ "${_code}" = "401" ]
}

create_account() {
    _script=$(cat <<'REMOTE_EOF'
for _pid in $(ls /proc | grep -E '^[0-9]+$'); do
    [ "${_pid}" = "$$" ] && continue
    if tr '\0' ' ' < "/proc/${_pid}/cmdline" 2>/dev/null | grep -qE 'puma|conjurctl server|rails'; then
        _PP=$(tr '\0' '\n' < "/proc/${_pid}/environ" 2>/dev/null | grep -m1 '^PATH=' | cut -d= -f2-)
        [ -n "${_PP}" ] && { export PATH="${_PP}:${PATH}"; break; }
    fi
done
if ! command -v ruby >/dev/null 2>&1; then
    _R=$(find / -name ruby -type f -perm -u+x 2>/dev/null | head -1)
    [ -n "${_R}" ] && export PATH="$(dirname "${_R}"):${PATH}"
fi
_C=$(command -v conjurctl || find / -name conjurctl -type f 2>/dev/null | head -1)
[ -d /opt/conjur-server ] && cd /opt/conjur-server
"${_C:-conjurctl}" account create pcf 2>&1
REMOTE_EOF
)
    _out=$(cf ssh "${SRV_APP}" -c \
        "export DATABASE_URL='${DATABASE_URL}' CONJUR_DATA_KEY='${CONJUR_DATA_KEY}'; ${_script}" 2>&1) || true
    ADMIN_KEY=$(printf '%s\n' "${_out}" | sed -n 's/.*API key for admin: *//p' | tr -d '[:space:]')
    if [ -z "${ADMIN_KEY}" ]; then
        # Redact secrets before echoing to the CI log.
        printf '%s\n' "${_out}" | sed -e "s|${CONJUR_DATA_KEY}|***|g" -e "s|${PG_PASSWORD}|***|g" | tail -15
        return 1
    fi
}

echo "=== CF auth and space setup ==="
cf api "${CF_API_URL}"
cf auth "${CF_USERNAME}"
cf target -o system

CREATED_SPACE=true
cf create-space "${SPACE}" -o system
cf target -o system -s "${SPACE}"

printf '[{"protocol":"tcp","destination":"0.0.0.0/0","ports":"443,8800","description":"Allow Conjur ports (443 HTTPS + 8800 HTTP) outbound for E2E tests"}]\n' \
    > /tmp/conjur-asg-"$$".json
cf create-security-group "${ASG_NAME}" /tmp/conjur-asg-"$$".json
rm -f /tmp/conjur-asg-"$$".json
cf bind-security-group "${ASG_NAME}" system --space "${SPACE}" --lifecycle running

echo "=== Deploying PostgreSQL ==="
create_app "${DB_APP}" postgres:15 postgres 256M --no-route
cf set-env "${DB_APP}" POSTGRES_PASSWORD "${PG_PASSWORD}" >/dev/null
cf set-env "${DB_APP}" PGDATA "/tmp/pgdata/data" >/dev/null
cf set-env "${DB_APP}" POSTGRES_INITDB_ARGS "--no-sync" >/dev/null
cf start "${DB_APP}" || true
cf map-route "${DB_APP}" apps.internal --hostname "${DB_APP}" ||
    echo "WARNING: map-route apps.internal for PostgreSQL failed"
wait_until 18 postgres_running || echo "WARNING: PostgreSQL not running after 90s"
wait_until 12 postgres_accepting || die "PostgreSQL never became ready"

echo "=== Deploying Conjur ==="
create_app "${SRV_APP}" cyberark/conjur:latest conjur 512M -c "conjurctl server"
cf set-env "${SRV_APP}" CONJUR_DATA_KEY "${CONJUR_DATA_KEY}" >/dev/null
cf set-env "${SRV_APP}" DATABASE_URL "${DATABASE_URL}" >/dev/null
cf add-network-policy "${SRV_APP}" "${DB_APP}" --port 5432 --protocol tcp ||
    echo "WARNING: add-network-policy failed - Conjur may not reach PostgreSQL"
cf start "${SRV_APP}" || true

ROUTE=$(cf app "${SRV_APP}" | grep -oE '[a-z0-9-]+\.(apps|cfapps)\.[a-z0-9.-]+' | head -1) || ROUTE=""
[ -n "${ROUTE}" ] || die "could not determine Conjur CF app route"
echo "=== Conjur CF route: ${ROUTE} ==="

wait_until 36 conjur_serving || die "Conjur CF app did not become ready in 3 minutes"

echo "=== creating Conjur account 'pcf' ==="
ADMIN_KEY=""
_n=1
until create_account; do
    [ "${_n}" -lt 4 ] || die "failed to create Conjur account via cf ssh"
    echo "... account create attempt ${_n}/4 failed"
    _n=$((_n + 1))
    sleep 10
done

echo "=== loading service broker policy ==="
TOKEN_RAW=$(curl -sk --max-time 15 -X POST \
    "https://${ROUTE}/authn/pcf/admin/authenticate" --data-binary "${ADMIN_KEY}") || TOKEN_RAW=""
case "${TOKEN_RAW}" in
    '{'*'"protected"'*) TOKEN=$(printf '%s' "${TOKEN_RAW}" | base64 | tr -d '[:space:]') ;;
    *) die "failed to authenticate to Conjur" ;;
esac

POLICY_HTTP=$(curl -sk --max-time 15 -o /dev/null -w "%{http_code}" -X PUT \
    "https://${ROUTE}/policies/pcf/policy/root" \
    -H "Authorization: Token token=\"${TOKEN}\"" \
    -H "Content-Type: application/x-yaml" \
    --data-binary "@${POLICY_FILE}") || POLICY_HTTP=000
case "${POLICY_HTTP}" in
    200|201) echo "=== policy loaded (HTTP ${POLICY_HTTP}) ===" ;;
    *) echo "WARNING: policy load failed (HTTP ${POLICY_HTTP}); proceeding" ;;
esac

export PCF_CONJUR_ACCOUNT="pcf"
export PCF_CONJUR_APPLIANCE_URL="https://${ROUTE}"
export PCF_CONJUR_CF_APPLIANCE_URL="https://${ROUTE}"
export PCF_CONJUR_USERNAME="admin"
export PCF_CONJUR_API_KEY="${ADMIN_KEY}"
echo "=== READY — using https://${ROUTE} ==="

echo "=== Running E2E tests ==="
go test --timeout 30m
