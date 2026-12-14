# Ephemeris release checklist

## One-time Sparkle setup — DONE (2026-07-07)

The EdDSA keypair was generated on 2026-07-07 with Sparkle's `generate_keys`.
The private key lives in the login Keychain of the signing Mac ("Private key for
signing Sparkle updates") — keep it safe, anyone with it can push updates to your
users. The public key is baked into `Ephemeris/Info.plist` → `SUPublicEDKey`, so
the updater now starts in normal builds. It still stays off inside test hosts,
and would go dormant again if the key were ever removed from Info.plist.

To sign releases from a different Mac, export/import the key first:
`generate_keys -x private.key` on this machine, `generate_keys -f private.key`
on the new one, then delete the exported file.

## Every release

> Status note (updated 2026-12-13): 2.1 shipped (tag `v2.1` on `aa2385e`, build 6; built, signed, and notarized on the MacBook Air; deltas from all five prior builds, each verified with `BinaryDelta apply`; the feed redirect pointed at `v2.1` on the first check). `generate_appcast` needed `--download-url-prefix https://github.com/Raddock/ephemeris/releases/latest/download/`. The help book was reviewed against everything since 2.0 and the index rebuilt before archiving. The update path was proven the same day: the owner's installed copy in /Applications on the MacBook Air took 2.1 through Check for Updates, and afterwards read 2.1 (6), notarized, with an intact signature (which prior version it updated from, and whether it used a delta, were not recorded). Not done for 2.1: the Sidecar refresh of `README.md` and `docs/PROJECT_STATE.md` (both still describe 2.0.4) has to be run on the Studio.
>
> 2.0.4 shipped (tag `v2.0.4` on `39a60b7`; deltas from all four prior builds, each verified with `BinaryDelta apply`). After publishing, `releases/latest/download/appcast.xml` (the feed URL in the app) kept redirecting to the previous release for about 15 seconds while the zip and deltas already resolved; check the redirect's `location` header points at the new tag before declaring a release live.
>
> 2.0.3 shipped the same day as 2.0.2 (tag `v2.0.3` on `a4bf137`; deltas from 2.0, 2.0.1, and 2.0.2). Before publishing, each delta was checked with Sparkle's `BinaryDelta apply` against the unzipped prior release and compared to the signed app (`diff -r`: identical), and the signed build opened a real ASIAir log and re-ingested it. `generate_appcast` drops the oldest full entry past three versions; that is harmless because clients read only the newest item, which carries the deltas.
>
> 2.0.2 shipped: tagged `v2.0.2` on `main` (development for it happened on `main`), published to GitHub Releases with the cumulative appcast and deltas from 2.0 and 2.0.1. Built, signed, and notarized on the MacBook Air. No prior zips were kept locally, so `Ephemeris-2.0.zip`, `Ephemeris-2.0.1.zip`, and the live `appcast.xml` were downloaded from their GitHub releases into the `generate_appcast` folder (`gh release download vX -p ...`); their sizes and signatures matched the live feed. The next release starts again at step 1.
>
> Lessons from 2.0.2: when help pages change, rebuild the help index (step 8) **before** archiving, or the shipped index is stale. On the MacBook Air, `EphemerisUITestsLaunchTests.testLaunch` times out in one appearance waiting on `com.adobe.AdobeCRDaemon` (an Adobe background process, unrelated to Ephemeris); the other UI tests launch the app normally.

1. Merge the working branch to `main`, confirm the full test suite passes
   (`xcodebuild test` for the app plus `swift test` in `tools/ephemeris-mcp/`),
   and tag `vX.Y` on `main` — releases and the appcast feed are cut from `main`.
2. Bump `MARKETING_VERSION` (and `CURRENT_PROJECT_VERSION`) in the project.
   After the bump, run the Sidecar refresh (see CLAUDE.md, "After a version bump").
3. Archive with the Release configuration (Developer ID identity). The bundling
   phase builds the MCP helper universal and signs it with a secure timestamp.
4. **Re-sign Sparkle's nested code before notarizing** (learned on the 2.0
   release — notarization rejects the archive without this). With manual
   Developer ID signing, Xcode leaves Sparkle's own distribution signature on
   the framework's nested executables, which lacks a secure timestamp. Sign
   inside-out with the Developer ID identity, `--options runtime --timestamp`:
   Downloader.xpc and Installer.xpc (both with
   `--preserve-metadata=entitlements`), then Updater.app, Autoupdate, the
   framework itself, and finally the app (re-supplying its entitlements, which
   can be extracted from the existing signature with
   `codesign -d --entitlements - --xml`).
5. Notarize and staple as usual; zip as `Ephemeris-x.y.zip`.
6. **Generate the appcast** over a folder containing the zip:
   ```
   .../SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast /path/to/release-folder
   ```
   This signs the archive with the Keychain key and writes/updates `appcast.xml`.
7. Create the GitHub release and attach **both** `Ephemeris-x.y.zip` and `appcast.xml`.
   The feed URL baked into the app is
   `https://github.com/Raddock/ephemeris/releases/latest/download/appcast.xml`,
   which always resolves to the newest release's asset — no separate hosting needed.
   (Caveat: because the feed always points at the *latest* release's appcast, keep
   each release's appcast.xml cumulative — `generate_appcast` does this automatically
   if you keep prior zips in the folder.)
8. Update the help book index if any help pages changed:
   ```
   cd "Ephemeris/Ephemeris Help.help/Contents/Resources/en.lproj"
   hiutil -C -a -f "Ephemeris Help.helpindex" .
   ```

## Notes

- `SUEnableAutomaticChecks` is deliberately **not set** in Info.plist. Sparkle
  only shows its standard consent prompt (second launch, user chooses) when the
  key is absent — setting it to either value suppresses the prompt and pins the
  behavior globally. Don't add the key.
- Update-path verification status (2026-11-18): the full Sparkle path is
  proven on both Macs. An installed 2.0 on the Mac Studio found 2.0.1 in the
  live appcast, downloaded it, passed EdDSA verification, and completed the
  sandboxed install (2026-10-23). On the MacBook Air, an installed 2.0.3 in
  /Applications was offered 2.0.4 by Check for Updates, installed it through
  the delta, and relaunched as 2.0.4 (5), still notarized and with an intact
  signature (2026-11-18). On the same Mac, Check for Updates installed 2.1 (6)
  on 2026-12-13, again notarized and with an intact signature.
- `generate_appcast` emits a delta (`EphemerisN-M.delta`) when the prior zip is
  in the folder; attach it to the release alongside the zip and appcast.
- Notarization credentials on the signing Mac: keychain profile
  `ephemeris-notary` (`xcrun notarytool submit ... --keychain-profile ephemeris-notary --wait`).
- v1.0 shipped without Sparkle, so 1.0 users will not auto-update — the 2.0
  announcement needs to reach them through release notes / the website.

## Store status and docs (added 2026-07-28; tightened same day after the Meridian 1.0.1 exercise)

When this app's store status changes (submitted, approved, released, rejected,
removed), in the SAME session and in this order:

1. **Update every canonical surface that asserts release state.** Known
   surfaces: `docs/PROJECT_STATE.md` (distribution and release identity,
   including any "awaiting" items), `README.md` (current status and
   distribution), `docs/CHANGELOG.md` (retitle in-development sections when
   they ship; add the release boundary), `docs/FEEDBACK.md` (dated status
   line if a submission thread lives there), and `CLAUDE.md` (implementation
   status). Then grep the repo for the previous status wording to catch any
   surface this list misses.
2. **Record only what is known.** Date-stamp in-flight status ("as of
   YYYY-MM-DD"). If a submission date or review detail is not known, write
   that it is unrecorded; never infer it.
3. **Only after the docs are corrected**, hand-run the Sidecar overview
   refresh on the Studio: `overview-check`, regenerate, `overview-validate`,
   `overview-commit`, `overview-push`. Regenerating against stale source
   restamps a stale claim with a fresh date, which is worse than leaving it.

Why this is manual for now: `docs/decisions/2026-07-28-store-status-staleness.md`.
A checklist fires only when a human runs it, and App Review acts
asynchronously; ASC-as-source remains the real fix.
