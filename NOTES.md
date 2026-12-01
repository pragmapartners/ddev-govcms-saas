# Open questions for the spike

Decided: themes symlinked (only themes/config are committed); Mutagen left at
DDEV defaults; nightly DB image is the only DB source; GitHub for the add-on.

1. **First start ordering.** The docroot doesn't exist until the post-start
   hook runs. Check DDEV doesn't complain or create a stray settings.php.
2. **Behat config.** Our behat.yml modernises GovCMS's (BrowserKit instead of
   Goutte, DrevOps namespaces). Check it against the dev packages in the lock.
3. **PHPUnit config.** Copied from GovCMS's test image; it uses the old
   `<listeners>`/`<whitelist>` format, which PHPUnit 10+ may reject.
4. **Extensions.** `php8.4-tidy` added; brotli accepted as a known gap.
   Confirm with `ddev govcms-parity`.
5. **Database image.** amd64 only, emulated on Apple Silicon. Confirm whether
   GovCMS sanitises it.
6. **Stage file proxy.** Set STAGE_FILE_PROXY_URL per project in .ddev/.env.
7. **SaaS+.** build.sh mirrors Dockerfile.saasplus (merge custom repos, drop
   lock, resolve). Private packages need GOVCMS_GITHUB_TOKEN in .ddev/.env.
   Test against a real SaaS+ project.
8. **Shipshape version.** Pinned in Dockerfile.govcms; should come from the
   manifest instead (record SHIPSHAPE_VERSION in meta.json at extract time).
9. **Seed manifest.** The first commit needs govcms/manifests/11.x-latest/
   (run `scripts/govcms-manifest.sh extract 11.x-latest govcms/manifests/11.x-latest`
   or trigger the manifests workflow by hand).
