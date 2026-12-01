# ddev-govcms-saas (sketch)

Run GovCMS SaaS projects on DDEV without Ahoy, Pygmy or the GovCMS containers,
while installing exactly the package versions production runs.

```
ddev config --project-type=drupal11      # once per project
ddev add-on get pragmapartners/ddev-govcms-saas
ddev start                               # builds .govcms/ on first start
ddev govcms-pull-db && ddev govcms-deploy
```

## How it fits together

```
 GovCMS publishes govcms/govcms:11.x-latest
              │
              ▼  weekly CI (.github/workflows/manifests.yml)
 add-on repo: govcms/manifests/11.x-latest/{composer.json,composer.lock,...}
              │  PR with drift report, merged, released
              ▼  ddev add-on get
 project .ddev/govcms/manifests/...
              │  post-start hook → build.sh (in web container)
              ▼
 .govcms/                    (gitignored via .git/info/exclude)
   composer.json/.lock       from manifest → composer install
   vendor/  web/core/ ...    identical package versions to production
   web/sites/all/modules/    GovCMS platform modules from manifest
   web/themes/custom  ──────▶ ../../../themes   (the project's code)
   config             ──────▶ ../config
   web/sites/default/settings.php        scaffold-tooling (production file)
   web/sites/default/settings.local.php  DDEV DB + local overrides
 /app ──▶ /var/www/html/.govcms   (so GovCMS's hard-coded /app paths work)
```

The SaaS repo's own files (docker-compose.yml, .lagoon.yml, .docker/, .env,
.gitlab-ci.yml) are never modified. Lagoon deploys exactly as before.

## Ahoy → DDEV

| Ahoy                 | DDEV                               |
|----------------------|------------------------------------|
| up / down / stop     | ddev start / stop / poweroff       |
| cli / run / drush    | ddev ssh / ddev exec / ddev drush  |
| login                | ddev drush uli                     |
| govcms-deploy        | ddev govcms-deploy                 |
| refresh-db           | ddev govcms-pull-db (snapshots first, skips if unchanged) |
| mysql-import / dump  | ddev import-db / export-db         |
| lint                 | ddev govcms-lint                   |
| test-behat           | ddev govcms-test-behat             |
| test-phpunit         | ddev govcms-test-phpunit           |
| ship-shape           | ddev govcms-shipshape              |
| pull                 | ddev add-on get (new manifests)    |
| (new)                | ddev govcms-parity, govcms-build   |

Pygmy's jobs (proxy, SSH agent, mail) are covered by DDEV's router,
`ddev auth ssh` (for git) and Mailpit.

## Database

The only source is GovCMS's nightly production snapshot image (no Lagoon SSH
access needed). One-off: `docker login gitlab-registry-production.govcms.amazee.io`
with a GitLab token that can read the registry. Then `ddev govcms-pull-db`:
pull image → skip if digest unchanged → `ddev snapshot` → start throwaway
container → mysqldump → `ddev import-db` → `drush cr`. Follow with
`ddev govcms-deploy`. Files come from stage_file_proxy (set
`STAGE_FILE_PROXY_URL` in .ddev/.env).

## Tests and linting

SaaS projects only commit `tests/behat/features`, `tests/behat/screenshots`
and `tests/phpunit/tests`; GovCMS's scaffold strips the config. As GovCMS's
test container does, the add-on supplies `phpcs.xml`, `behat.yml`,
`FeatureContext.php` and the PHPUnit config, and build.sh links the project's
test folders in. Behat runs against DDEV's web container; JS scenarios need
`ddev add-on get ddev/ddev-selenium-standalone-chrome`.

## CI (GitHub Actions)

| Workflow        | When                          | Does                                              |
|-----------------|-------------------------------|---------------------------------------------------|
| `manifests.yml` | Weekly (Mon 7:17am Sydney)    | Extracts image manifest, opens PR with drift report |
| `tests.yml`     | Every PR, main, nightly       | Fresh scaffold project + add-on, end to end (amd64 + arm64) |
| `release.yml`   | Tests pass on main            | Tags a release so `ddev add-on get` picks it up   |

Secret needed: `MANIFEST_BOT_TOKEN` (GitHub App token or fine-grained PAT),
because PRs opened with the default token don't trigger the tests.
If the repo is private, developers need `GITHUB_TOKEN` set to install.

## Status: sketch, untested

Needs a spike against a real SaaS repo. Open questions are in NOTES.md.
