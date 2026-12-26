# macOS distribution

CI produces an ad-hoc development image. The publishable image requires an Apple Developer ID Application signature, hardened runtime on the app and bundled CLI, and an Apple notarization ticket stapled to the signed disk image. See [Apple's packaging guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

**Exception for v0.6.0:** no Developer ID identity was available, so v0.6.0 ships the ad-hoc image that CI built from the tagged commit. It fails the `--distribution` check below by design, and the README and changelog say that macOS blocks the first open. Later releases follow this guide.

## Build a release candidate

Use the intended release commit in a clean checkout. The version in `Sources/DockLayoutCore/Version.swift` and `package.json` must match the release tag. Keep the asset name `DockLayout-<version>.dmg` for existing updaters. The mounted volume and app are named RubberDock.

On an authorized signing Mac, set `SIGN_IDENTITY` to the Developer ID Application identity and `NOTARY_PROFILE` to the provisioned notarytool profile. With both exported in that session, build the universal app and image.

```sh
scripts/build-app.sh
scripts/make-dmg.sh
```

The build signs the CLI before the app with hardened runtime and a secure timestamp. Packaging signs the DMG, waits for an Accepted result, staples it, and verifies the exact candidate before moving it to `dist/`. Review the submission log for warnings using the submission ID from the build and the authorized notarytool profile.

## Verify and publish the same bytes

Verification takes only the candidate path and requires no signing identity or notary account.

```sh
scripts/check-dmg.sh --distribution "dist/DockLayout-<version>.dmg"
```

The check mounts the DMG read-only, checks its installer identity and universal binaries, requires Developer ID Application signatures and hardened runtime, validates its stapled ticket, and asks Gatekeeper to assess both the image and its embedded app. It prints the candidate SHA-256 on success. Any failed check blocks publication. Keep the exact file with that SHA-256.

On a clean test Mac or VM, download those same bytes through a browser, leave quarantine intact, and test drag-install and first launch from Applications as a regular user. Test the [Dock Layout upgrade steps](../README.md#install) separately and confirm the existing layouts and sync settings are still available. The ad-hoc installer tests exercise copy and rollback in scratch folders. Real signed Gatekeeper acceptance and the installed app’s real Login Items behavior require these release checks.

After verification, attach that exact DMG to the matching GitHub release. Confirm that GitHub's published filename, size and SHA-256 match before advertising the release. The updater requires a single asset at the versioned URL with a valid GitHub digest. Existing release assets and URLs stay as published.
