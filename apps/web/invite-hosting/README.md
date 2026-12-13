# Website routing

Shared routing serves the landing page, invitation fallback and Apple association document. Opening an invitation page never redeems its token. The Vercel function uses a read-only metadata RPC to obtain only the inviter's approved display name for the link preview. Missing configuration, unavailable invitations and lookup failures use a generic friend invitation.

Production uses Vercel with `apps/web` as the project root. Run `bash scripts/check.sh web` to install locked dependencies and check the site, then `npm --prefix apps/web run build:vercel` to create `.vercel/output`. Public assets stay on the CDN. The Node function handles invitations, Passport links and errors. Vercel runs the website tests before every build and publishes `main` automatically.

The original `npm run build`, `npm test` and `npm run validate` commands still exercise the Worker package. Ignored local routing files override the examples for that legacy build. `scripts/prepare_site.py` preserves the old Sites delivery format for archival use, not production publishing.

See [the deployment guide](../../../docs/deployment.md) for the GitHub workflow, live checks and rollback.

## Passport links

Every GET or HEAD on a Passport page (`/p/`), the native payload (`/p-data/`), the original print (`/p-card/`) or the [Messages preview](https://developer.apple.com/documentation/technotes/tn3156-create-rich-previews-for-messages) (`/p-og/`) checks the same capability afresh. The page has no scripts or tracking. The function renders PNGs with resvg WASM, Libre Baskerville, IBM Plex Mono and the app’s [Natural Earth geography](../../../licenses/NATURAL-EARTH.md). Only the 1 to 12 selected countries, design, format and palette can enter this path.

The production runtime uses the existing invitation URL and public key for the read-only `passport_link_preview` RPC. Other environments cannot proxy Passport lookups. Use the isolated synthetic checks in `npm --prefix apps/web run build:vercel` to exercise the packaged function, image decoding and revocation. Missing configuration or an unavailable RPC shows a temporary error. Expired, revoked and invalid links return the same unavailable page.

Before authorizing link creation, verify the migration, public origin and redaction or exclusion of capability paths in provider and access logs. Never copy a real URL into diagnostics. The no-store and no-index directives cannot remove previews saved by recipients or messaging services.

The default association file keeps only the existing invitation route. After compatible iOS builds are available, set `WORLDNICHE_PASSPORT_APP_LINKS=1` at website build time to add the 64-character Passport page path and [Smart App Banner](https://developer.apple.com/documentation/webkit/promoting-apps-with-smart-app-banners). Verify both AASA endpoints, a fresh and upgraded install, and a device without the app. Older builds can claim the associated domain without understanding the new path. Leave the flag off while that risk is unacceptable.
