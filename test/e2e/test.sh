#!/bin/bash

set -e
cd "$(dirname "$0")"
. ../../scripts/utils
. tanzucli
retrieve_cyberark_ca_cert
cp -r ../../build_ca_certificate .

export HAMMER_TARGET_CONFIG="${HAMMER_TARGET_CONFIG:-"$(repo_root)/hammerfile.json"}"

function main() {
	set -e
	if [ ! -f "${HAMMER_TARGET_CONFIG}" ]; then
		echo "hammerfile not found in ${HAMMER_TARGET_CONFIG}!"
		exit 1
	fi
	announce "E2E Tests starting"
	# get tanzu credentials
	tanzucli ./test/e2e/tanzu_data.sh
	# load tanzu env data
	. tanzu_data
	# execute tests in docker
	./test_in_docker.sh
}

main
