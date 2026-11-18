#!/bin/bash

#
# executes conjur-service-broker E2E tests in docker
# usage: ./test/e2e/test_in_docker.sh
set -ex
cd "$(dirname "$0")"
. ../../scripts/utils

# with that we would use the docker image compatible with test/e2e/go.mod go version
DOCKER_FLAGS=("--build-arg" "BUILDER_IMAGE_VERSION=$(go_version "$(repo_root)/test/e2e")-alpine")

if [[ -z "${CF_API_URL:-}" ]]; then
	echo "ERROR: CF_API_URL is not set. Run test.sh (not test_in_docker.sh) directly, or export CF_API_URL first."
	exit 1
fi
SYS_DOMAIN="${CF_API_URL#https://api.}"
DOCKER_FLAGS+=("--build-arg" "SYS_DOMAIN=${SYS_DOMAIN}")

function main() {
	test_in_docker
}

function test_in_docker() {
	set -e
	announce "Executing E2E tests in Docker"
	# build the test image
	IMAGE_ID=$(docker build \
		--pull \
		-q \
		"${DOCKER_FLAGS[@]}" \
		--file "Dockerfile.test" \
		.)
	# copy the release artifact to the test directory
	# goreleaser name_template is "{{ .ProjectName }}_{{ .Env.VERSION }}" (no OS/arch suffix)
	cp ../../dist/goreleaser/cyberark-conjur-service-broker_*.zip cyberark-conjur-service-broker.zip

	# execute the tests, inject the CF credentials, mount the artifact and results report.
	# entrypoint.sh deploys its own Conjur (and PostgreSQL) as CF apps and exports the
	# PCF_CONJUR_* settings itself, so no external Conjur or Conjur secrets are needed.
	docker run \
		-v "$PWD"/reports:/opt/e2e/reports \
		-v "$PWD"/cyberark-conjur-service-broker.zip:/opt/e2e/cyberark-conjur-service-broker.zip:ro \
		-e CF_USERNAME \
		-e CF_PASSWORD \
		-e CF_API_URL \
		--rm \
		"$IMAGE_ID"
}

main
