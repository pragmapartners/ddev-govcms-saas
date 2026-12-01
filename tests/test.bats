#!/usr/bin/env bats
#
# End-to-end tests: build a fresh GovCMS SaaS project from GovCMS's own
# scaffold, install this add-on, and check the harness does what it promises.
#
# Run locally (needs bats-core, bats-assert, bats-file, bats-support):
#   bats ./tests/test.bats
#   bats ./tests/test.bats --filter-tags '!release'

setup_file() {
  export GITHUB_REPO=pragmapartners/ddev-govcms-saas
  export GOVCMS_MAJOR="${GOVCMS_MAJOR:-11}"
  export SCAFFOLD_REF="${SCAFFOLD_REF:-develop}"
}

setup() {
  set -eu -o pipefail
  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH:-}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-file
  bats_load_library bats-support

  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"
  export PROJNAME="govcms-saas-test"
  mkdir -p "${HOME}/tmp"
  export TESTDIR="$(mktemp -d "${HOME}/tmp/${PROJNAME}.XXXXXX")"
  export DDEV_NONINTERACTIVE=true DDEV_NO_INSTRUMENTATION=true CI=true
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1 || true

  # A real SaaS project, made the way GovCMS makes them.
  git clone -q --depth 1 --branch "${SCAFFOLD_REF}" https://github.com/govCMS/scaffold.git "${TESTDIR}"
  cd "${TESTDIR}"
  bash scripts/scaffold-init.sh -n "${PROJNAME}" -t saas -v "${GOVCMS_MAJOR}" >/dev/null
  cp -R "${DIR}/tests/testdata/themes/ddevtest" themes/ddevtest
  mkdir -p tests/behat/features
  cp "${DIR}/tests/testdata/features/homepage.feature" tests/behat/features/
  rm -rf .git && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init

  # Fingerprint every file Lagoon deploys from, to prove we never touch them.
  find . -path ./.git -prune -o -path ./.ddev -prune -o -path ./.govcms -prune -o -type f -print0 \
    | sort -z | xargs -0 sha256sum > "${HOME}/tmp/${PROJNAME}.before"

  run ddev config --project-name="${PROJNAME}" --project-tld=ddev.site
  assert_success
}

teardown() {
  set -eu -o pipefail
  ddev delete -Oy "${PROJNAME}" >/dev/null 2>&1 || true
  if [ -n "${GITHUB_ENV:-}" ]; then
    [ -e "${GITHUB_ENV:-}" ] && echo "TESTDIR=${TESTDIR}" >> "${GITHUB_ENV}"
  else
    [ "${TESTDIR}" != "" ] && rm -rf "${TESTDIR}"
  fi
}

health_checks() {
  # Codebase built from the pinned lock, byte for byte.
  tag="$(grep -E '^GOVCMS_IMAGE_VERSION=' .env | cut -d= -f2-)"
  run cmp .govcms/composer.lock ".ddev/govcms/manifests/${tag}/composer.lock"
  assert_success

  # Generated codebase is ignored by git; Lagoon files are untouched.
  run git check-ignore -q .govcms
  assert_success
  find . -path ./.git -prune -o -path ./.ddev -prune -o -path ./.govcms -prune -o -type f -print0 \
    | sort -z | xargs -0 sha256sum > "${HOME}/tmp/${PROJNAME}.after"
  run diff "${HOME}/tmp/${PROJNAME}.before" "${HOME}/tmp/${PROJNAME}.after"
  assert_success

  # Production settings.php is in use, with DDEV's database.
  run ddev exec cmp /app/web/sites/default/settings.php /app/vendor/govcms/scaffold-tooling/drupal/settings/settings.php
  assert_success

  # Install GovCMS and switch to the project's (symlinked) theme.
  run ddev drush site:install govcms -y --account-pass=admin
  assert_success
  run ddev drush status --field=db-status
  assert_output --partial "Connected"
  run ddev drush theme:enable ddevtest -y
  assert_success
  run ddev drush config:set system.theme default ddevtest -y
  assert_success
  run ddev drush php:eval "echo \Drupal\Core\Site\Settings::get('config_sync_directory');"
  assert_output "../config/default"

  run curl -sfk "https://${PROJNAME}.ddev.site/"
  assert_success
  assert_output --partial "Rendered by the ddevtest theme"

  # Tooling commands.
  run ddev govcms-lint
  assert_success
  # JS scenarios need the selenium add-on; CI runs the non-JS ones.
  run ddev govcms-test-behat --tags='~@javascript'
  assert_success
  run ddev govcms-test-phpunit
  assert_success
  run ddev govcms-parity
  assert_success
}

@test "install from directory" {
  set -eu -o pipefail
  echo "# ddev add-on get ${DIR} with project ${PROJNAME} in $(pwd)" >&3
  run ddev add-on get "${DIR}"
  assert_success
  run ddev start -y
  assert_success
  health_checks
}

@test "build is skipped when nothing changed" {
  set -eu -o pipefail
  run ddev add-on get "${DIR}"
  assert_success
  run ddev start -y
  assert_success
  run ddev exec /mnt/ddev_config/govcms/build.sh --if-needed
  assert_success
  refute_output --partial "Building GovCMS codebase"
}

# bats test_tags=release
@test "install from release" {
  set -eu -o pipefail
  echo "# ddev add-on get ${GITHUB_REPO} with project ${PROJNAME} in $(pwd)" >&3
  run ddev add-on get "${GITHUB_REPO}"
  assert_success
  run ddev start -y
  assert_success
  health_checks
}
