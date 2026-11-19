#!/bin/bash

set -e
cd "$(dirname "$0")"

# allow overwriting the hammerfile.json location
export HAMMER_TARGET_CONFIG="${HAMMER_TARGET_CONFIG:-"$PWD/../../hammerfile.json"}"

# The selfservice API stores credentials as a JSON-encoded string inside the
# outer JSON object.  Unwrap it so hammer receives a plain JSON/YAML mapping.
jq -r '.' "${HAMMER_TARGET_CONFIG}" > "${HAMMER_TARGET_CONFIG}.tmp" && \
    mv "${HAMMER_TARGET_CONFIG}.tmp" "${HAMMER_TARGET_CONFIG}"

CF_LOGIN_SCRIPT=$(hammer cf-login --file | tail -n1)
# shellcheck source=/dev/null
. "${CF_LOGIN_SCRIPT}" >/dev/null

CF_API_URL=$(cf api | head -n1 | awk '{print $NF}')

# store the tanzu env details in a file
cat >./tanzu_data <<EOL
export CF_USERNAME=${CF_USERNAME}
export CF_PASSWORD=${CF_PASSWORD}
export CF_API_URL=${CF_API_URL}
EOL
