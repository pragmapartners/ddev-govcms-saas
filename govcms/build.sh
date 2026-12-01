#!/usr/bin/env bash
#ddev-generated
#
# Assemble the GovCMS codebase in .govcms/ from a pinned manifest
# (composer.json + composer.lock captured from the govcms/govcms image by CI).
# Runs inside the DDEV web container.
#
#   build.sh               rebuild
#   build.sh --if-needed   only if the manifest changed (used by post-start)
set -euo pipefail

ROOT=/var/www/html
APP="$ROOT/.govcms"
CFG=/mnt/ddev_config/govcms

# Which image tag is this project on? Same lookup order as docker-compose.yml.
tag="$(grep -E '^GOVCMS_IMAGE_VERSION=' "$ROOT/.env" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '"' || true)"
if [ -z "$tag" ]; then
  major="$(grep -E '^version:' "$ROOT/.version.yml" | awk '{print $2}')"
  tag="${major}.x-latest"
fi

M="$CFG/manifests/$tag"
[ -f "$M/composer.lock" ] || {
  echo "No manifest for govcms/govcms:$tag in .ddev/govcms/manifests." >&2
  echo "Update the add-on (ddev add-on get pragmapartners/ddev-govcms-saas) or add one with scripts/govcms-manifest.sh extract." >&2
  exit 1
}

# SaaS+: the project adds packages via custom/composer (see Dockerfile.saasplus).
saasplus=false
if [ -f "$ROOT/custom/composer/composer.json" ] \
   && jq -e '(.require // {}) | length > 0' "$ROOT/custom/composer/composer.json" >/dev/null; then
  saasplus=true
fi

# Rebuild when the manifest (or, for SaaS+, the project's extra packages) changes.
# SaaS projects have no custom/composer/ (scaffold-init deletes it), so the glob
# must be allowed to match nothing; a failing cat here would kill the script silently.
shopt -s nullglob
extra=("$ROOT"/custom/composer/*.json)
shopt -u nullglob
want="$(cat "$M/composer.lock" ${extra[@]+"${extra[@]}"} | sha256sum | cut -c1-16)"
if [ "${1:-}" = "--if-needed" ] && [ "$(cat "$APP/.manifest" 2>/dev/null)" = "$want" ]; then
  exit 0
fi

echo "Building GovCMS codebase for govcms/govcms:$tag ($(jq -r '"GovCMS \(.govcms_version), core \(.drupal_core)"' "$M/meta.json"))"
mkdir -p "$APP"

# 1. Manifest and the bits composer scripts need.
cp "$M/composer.json" "$M/composer.lock" "$APP/"
rsync -a --delete "$M/scripts/" "$APP/scripts/"

if [ "$saasplus" = true ]; then
  # 2a. SaaS+: do what GovCMS's Dockerfile.saasplus does on every Lagoon build:
  #     use the project's custom/, merge its repositories, drop the lock, resolve.
  #     Production SaaS+ isn't locked either, so this matches it as closely as it can.
  echo "SaaS+ project: resolving with the project's custom/composer packages (no exact lock)."
  rsync -a --delete "$ROOT/custom/" "$APP/custom/"
  if [ -n "${GOVCMS_GITHUB_TOKEN:-}" ]; then
    composer config --global github-oauth.github.com "$GOVCMS_GITHUB_TOKEN"
  fi
  jq -s '.[1].repositories = (.[0].repositories + .[1].repositories) | .[1]' \
    "$APP/custom/composer/composer.json" "$APP/composer.json" > /tmp/composer.json
  mv /tmp/composer.json "$APP/composer.json"
  rm -f "$APP/composer.lock"
  composer install -d "$APP" --no-interaction --no-progress
else
  # 2b. SaaS: install exactly what the image ships (dev tools included, for lint/behat).
  rsync -a --delete "$M/custom/" "$APP/custom/"
  composer install -d "$APP" --no-interaction --no-progress
fi

# 3. Platform modules GovCMS drops into sites/all/modules (not Composer packages).
mkdir -p "$APP/web/sites/all"
# Git doesn't keep empty dirs, so the manifest may have none; clear any stale copy.
if [ -d "$M/web/sites/all/modules" ]; then
  rsync -a --delete "$M/web/sites/all/modules/" "$APP/web/sites/all/modules/"
else
  rm -rf "$APP/web/sites/all/modules"
fi

# 4. The project's own code, linked where the SaaS Dockerfile copies it.
ln -sfn ../../../themes   "$APP/web/themes/custom"
ln -sfn ../config         "$APP/config"

# 4b. Test tooling. Mirrors GovCMS's test container: platform config from the
#     add-on, project features/screenshots/phpunit tests linked from the repo.
T="$APP/tests"
rm -rf "$T"; mkdir -p "$T/behat" "$T/phpunit"
cp "$CFG/tests/phpcs.xml" "$T/phpcs.xml"
cp "$CFG/tests/behat/behat.yml" "$T/behat/behat.yml"
cp -R "$CFG/tests/behat/bootstrap" "$T/behat/bootstrap"
mkdir -p "$ROOT/tests/behat/features" "$ROOT/tests/behat/screenshots"
ln -sfn ../../../tests/behat/features    "$T/behat/features"
ln -sfn ../../../tests/behat/screenshots "$T/behat/screenshots"
cp "$CFG/tests/phpunit/phpunit.xml" "$CFG/tests/phpunit/bootstrap.php" "$T/phpunit/"
[ -d "$ROOT/tests/phpunit/tests" ] && ln -sfn ../../../tests/phpunit/tests "$T/phpunit/tests"
[ -f "$ROOT/favicon.ico" ] && cp "$ROOT/favicon.ico" "$APP/web/favicon.ico"

# 5. Settings: production settings.php, plus a local file for DDEV's DB.
SD="$APP/web/sites/default"
mkdir -p "$SD/files/private/tmp"
cp "$APP/vendor/govcms/scaffold-tooling/drupal/settings/settings.php" "$SD/settings.php"
cp "$CFG/settings.local.php" "$SD/settings.local.php"

echo "$want" > "$APP/.manifest"
echo "GovCMS codebase ready."
