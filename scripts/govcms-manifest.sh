#!/usr/bin/env bash
#
# govcms-manifest.sh
#
# Measure how far a plain Composer build of GovCMS drifts from what the
# published govcms/govcms image actually ships.
#
# Requirements: docker, jq, git. No host PHP or Composer needed (Composer runs
# in the official composer:2 image). Works with macOS's default bash 3.2.
#
# Commands:
#   extract  <tag> [outdir]
#       Pull govcms/govcms:<tag> and copy out its manifest without running the
#       site: composer.json, composer.lock, custom/, scripts/, sites/all/modules,
#       settings.php, plus PHP version and extension list (meta.json, php-modules.txt).
#
#   resolve  <manifest-dir> [outdir]
#       Take the composer.json (and custom/) from <manifest-dir> and resolve it
#       again from scratch, exactly as the image build does
#       (composer update --no-dev), but lock-only. Writes outdir/composer.lock.
#       Shows what "option 2 using the image's own manifest" would get today.
#
#   scaffold <govcms-version> [lagoon-ref] [outdir]
#       Build a manifest from the govCMS/lagoon repo with no image involved
#       (fully decoupled option 2). lagoon-ref defaults to 4.x-develop.
#       Writes composer.json, custom/, modules/ to outdir, then run 'resolve'.
#
#   compare  <lock-a> <lock-b>
#       Diff two composer.lock files. Exit code 1 if they differ.
#
#   check    <tag> [lagoon-ref]
#       All of the above: extract the image, scaffold from the repo at the same
#       GovCMS version, resolve both, compare each against the image lock, and
#       diff the platform modules.
#
# Examples:
#   ./govcms-manifest.sh check 11.x-latest
#   ./govcms-manifest.sh extract 11.x-latest ./image-manifest
#   ./govcms-manifest.sh compare image-manifest/composer.lock fresh/composer.lock

set -euo pipefail

IMAGE_REPO="${GOVCMS_IMAGE_REPO:-govcms/govcms}"
LAGOON_GIT="${GOVCMS_LAGOON_GIT:-https://github.com/govCMS/lagoon.git}"
COMPOSER_IMAGE="${COMPOSER_IMAGE:-composer:2}"

die() { echo "error: $*" >&2; exit 2; }
log() { echo ">> $*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || die "'$1' is required but not installed"; }

# ---------------------------------------------------------------------------
cmd_extract() {
  local tag="${1:?usage: extract <tag> [outdir]}"
  local out="${2:-./manifest-image-${tag}}"
  local image="${IMAGE_REPO}:${tag}"
  need docker; need jq

  log "Pulling ${image}"
  docker pull -q "$image" >/dev/null

  mkdir -p "$out/web/sites/all" "$out/web/sites/default"
  local cid
  cid="$(docker create "$image" true)"
  # shellcheck disable=SC2064
  trap "docker rm -f '$cid' >/dev/null 2>&1 || true" RETURN

  log "Copying manifest out of the image (nothing is run)"
  docker cp -q "$cid:/app/composer.json" "$out/composer.json"
  docker cp -q "$cid:/app/composer.lock" "$out/composer.lock" \
    || die "image has no /app/composer.lock"
  docker cp -q "$cid:/app/custom" "$out/custom" 2>/dev/null || mkdir -p "$out/custom"
  docker cp -q "$cid:/app/scripts" "$out/scripts" 2>/dev/null || mkdir -p "$out/scripts"
  docker cp -q "$cid:/app/web/sites/all/modules" "$out/web/sites/all/modules" 2>/dev/null || true
  docker cp -q "$cid:/app/web/sites/default/settings.php" "$out/web/sites/default/settings.php" 2>/dev/null || true

  log "Reading PHP version and extensions"
  local php_version
  php_version="$(docker run --rm --entrypoint php "$image" -r 'echo PHP_VERSION;')"
  docker run --rm --entrypoint php "$image" -m | grep -v '^\[' | grep -v '^$' | sort -u > "$out/php-modules.txt"

  local digest
  digest="$(docker image inspect --format '{{if .RepoDigests}}{{index .RepoDigests 0}}{{end}}' "$image")"

  jq -n \
    --arg image "$image" \
    --arg digest "$digest" \
    --arg php "$php_version" \
    --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --slurpfile lock "$out/composer.lock" \
    'def v($n): ($lock[0].packages + ($lock[0]["packages-dev"] // []))
                | map(select(.name == $n)) | .[0].version // null;
     {image: $image, digest: $digest, extracted_at: $at, php_version: $php,
      govcms_version: v("govcms/govcms"),
      drupal_core: v("drupal/core"),
      scaffold_tooling: v("govcms/scaffold-tooling"),
      drush: v("drush/drush")}' > "$out/meta.json"

  cat "$out/meta.json"
  log "Manifest written to $out"
}

# ---------------------------------------------------------------------------
cmd_resolve() {
  local src="${1:?usage: resolve <manifest-dir> [outdir]}"
  local out="${2:-${src%/}-resolved}"
  need docker; need jq
  [ -f "$src/composer.json" ] || die "$src/composer.json not found"

  local php_version="${PHP_PLATFORM:-}"
  if [ -z "$php_version" ] && [ -f "$src/meta.json" ]; then
    php_version="$(jq -r '.php_version // empty' "$src/meta.json")"
  fi
  php_version="${php_version:-8.4.0}"

  rm -rf "$out"; mkdir -p "$out"
  cp "$src/composer.json" "$out/composer.json"
  if [ -d "$src/custom" ]; then cp -R "$src/custom" "$out/custom"; else mkdir -p "$out/custom/composer"; fi
  # Path repo used by GovCMS must exist for resolution.
  [ -f "$out/custom/composer/composer.json" ] \
    || echo '{"name":"govcms/govcms-custom","require":{}}' > "$out/custom/composer/composer.json"

  # Resolve as the image's PHP would see it, regardless of the composer image's PHP.
  local tmp; tmp="$(mktemp)"
  jq --arg php "$php_version" '.config.platform.php = $php' "$out/composer.json" > "$tmp" && mv "$tmp" "$out/composer.json"

  log "Resolving fresh (composer update --no-dev, lock only, platform php ${php_version})"
  docker run --rm \
    -u "$(id -u):$(id -g)" \
    -v "$(cd "$out" && pwd):/app" -w /app \
    -e COMPOSER_HOME=/tmp/composer \
    -e COMPOSER_MEMORY_LIMIT=-1 \
    -e COMPOSER_NO_SECURITY_BLOCKING=1 \
    ${COMPOSER_AUTH:+-e COMPOSER_AUTH} \
    "$COMPOSER_IMAGE" \
    update --no-dev --no-install --no-scripts --no-plugins --no-audit \
           --ignore-platform-req='ext-*' --ignore-platform-req='lib-*' \
           --no-interaction --quiet

  log "Lock written to $out/composer.lock"
}

# ---------------------------------------------------------------------------
cmd_scaffold() {
  local version="${1:?usage: scaffold <govcms-version> [lagoon-ref] [outdir]}"
  local ref="${2:-4.x-develop}"
  local out="${3:-./manifest-repo-${version}}"
  need git; need jq

  local tmp; tmp="$(mktemp -d)"
  log "Cloning govCMS/lagoon at ${ref}"
  git clone -q --depth 1 --branch "$ref" "$LAGOON_GIT" "$tmp/lagoon"

  rm -rf "$out"; mkdir -p "$out/web/sites/all"
  # Same substitution the image Dockerfile does (sed on the govcms/govcms line).
  jq --arg v "$version" '.require["govcms/govcms"] = $v' "$tmp/lagoon/composer.json" > "$out/composer.json"
  cp -R "$tmp/lagoon/custom" "$out/custom"
  cp -R "$tmp/lagoon/modules" "$out/web/sites/all/modules"
  rm -rf "$tmp"

  jq -n --arg v "$version" --arg ref "$ref" \
    '{source: "govCMS/lagoon", ref: $ref, govcms_version: $v}' > "$out/meta.json"
  log "Repo manifest written to $out"
}

# ---------------------------------------------------------------------------
# Prints a human-readable diff of two lock files. Exit 1 if they differ.
cmd_compare() {
  local a="${1:?usage: compare <lock-a> <lock-b>}"
  local b="${2:?usage: compare <lock-a> <lock-b>}"
  need jq
  [ -f "$a" ] || die "$a not found"
  [ -f "$b" ] || die "$b not found"

  local report
  report="$(jq -rn --slurpfile A "$a" --slurpfile B "$b" --arg an "$a" --arg bn "$b" '
    def pkgs($l): ($l.packages // []) | map({key: .name, value: .version}) | from_entries;
    def devpkgs($l): ($l["packages-dev"] // []) | map({key: .name, value: .version}) | from_entries;
    # "Pinned" = required directly by GovCMS itself or scaffold-tooling (or root).
    def pinned($l): [ ($l.packages // [])[]
                      | select(.name == "govcms/govcms" or .name == "govcms/scaffold-tooling")
                      | (.require // {}) | keys[] ] | unique;
    def diffset($x; $y; $pin):
      ([$x, $y] | map(keys) | add | unique) as $names
      | [ $names[]
          | . as $n
          | select($x[$n] != $y[$n])
          | {name: $n, a: ($x[$n] // "-"), b: ($y[$n] // "-"),
             kind: (if ($pin | index($n)) then "pinned" else "transitive" end)} ];

    (pinned($A[0]) + pinned($B[0]) | unique) as $pin
    | diffset(pkgs($A[0]); pkgs($B[0]); $pin) as $prod
    | diffset(devpkgs($A[0]); devpkgs($B[0]); $pin) as $dev
    | (pkgs($A[0]) | length) as $total
    | "A: \($an)\nB: \($bn)\n",
      "Production packages: \($total) in A, \($prod | length) differ " +
        "(\($prod | map(select(.kind == "pinned")) | length) pinned by GovCMS, " +
        "\($prod | map(select(.kind == "transitive")) | length) transitive)",
      "Dev packages differing: \($dev | length)\n",
      (if ($prod | length) > 0 then
         "KIND        PACKAGE                                            A                    B",
         ($prod | sort_by(.kind, .name)[]
           | "\(.kind | . + (" " * (12 - length)))\(.name | . + (" " * ([51 - length, 1] | max)))\(.a | . + (" " * ([21 - length, 1] | max)))\(.b)")
       else "No production drift." end),
      "__COUNT__=\($prod | length)"
  ')"

  local count
  count="$(printf '%s\n' "$report" | sed -n 's/^__COUNT__=//p')"
  printf '%s\n' "$report" | grep -v '^__COUNT__='
  [ "$count" = "0" ]
}

# ---------------------------------------------------------------------------
cmd_check() {
  local tag="${1:?usage: check <tag> [lagoon-ref]}"
  local ref="${2:-4.x-develop}"
  local base="./govcms-drift-${tag}-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$base"

  cmd_extract "$tag" "$base/image"
  local version php
  version="$(jq -r '.govcms_version' "$base/image/meta.json")"
  php="$(jq -r '.php_version' "$base/image/meta.json")"
  [ "$version" != "null" ] || die "could not find govcms/govcms in the image lock"

  cmd_resolve "$base/image" "$base/image-fresh"
  cmd_scaffold "$version" "$ref" "$base/repo"
  PHP_PLATFORM="$php" cmd_resolve "$base/repo" "$base/repo-fresh"

  local rc=0 report="$base/report.txt"
  {
    echo "GovCMS drift report for ${IMAGE_REPO}:${tag} (GovCMS ${version}, PHP ${php})"
    echo
    echo "=== 1. Image manifest, resolved fresh today (option 2 using image's composer.json) ==="
  } > "$report"
  cmd_compare "$base/image/composer.lock" "$base/image-fresh/composer.lock" >> "$report" || rc=1
  {
    echo
    echo "=== 2. govCMS/lagoon@${ref} at GovCMS ${version} (fully decoupled option 2) ==="
  } >> "$report"
  cmd_compare "$base/image/composer.lock" "$base/repo-fresh/composer.lock" >> "$report" || rc=1
  {
    echo
    echo "=== 3. Platform modules (web/sites/all/modules): image vs repo ==="
  } >> "$report"
  if diff -rq "$base/image/web/sites/all/modules" "$base/repo/web/sites/all/modules" >> "$report"; then
    echo "Identical." >> "$report"
  else
    rc=1
  fi
  {
    echo
    echo "=== 4. PHP extensions in the image (for matching DDEV) ==="
    tr '\n' ' ' < "$base/image/php-modules.txt"; echo
  } >> "$report"

  cat "$report"
  log "Everything saved under $base (report.txt has the summary)"
  return $rc
}

# ---------------------------------------------------------------------------
main() {
  local cmd="${1:-}"; shift || true
  case "$cmd" in
    extract)  cmd_extract "$@" ;;
    resolve)  cmd_resolve "$@" ;;
    scaffold) cmd_scaffold "$@" ;;
    compare)  cmd_compare "$@" ;;
    check)    cmd_check "$@" ;;
    *) sed -n '3,36p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
}

main "$@"
