<!-- #ddev-generated -->
# GovCMS manifests

One folder per govcms/govcms image tag, captured by CI with
`scripts/govcms-manifest.sh extract <tag> govcms/manifests/<tag>`:

    11.x-latest/
      composer.json  composer.lock  meta.json  php-modules.txt
      custom/  scripts/  web/sites/all/modules/

Do not edit by hand. The weekly workflow opens a PR when GovCMS publishes a new build.
