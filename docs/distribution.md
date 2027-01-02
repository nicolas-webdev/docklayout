# Publish a release

CI builds an ad-hoc signed disk image for every pull request. The one people download should instead be signed with an Apple Developer ID and notarized, so macOS opens it without the trip to Privacy & Security. The [Signed draft release](../.github/workflows/release.yml) workflow builds that image and leaves it in a draft release. Publishing stays a button you press.

v0.6.0 and earlier were published ad-hoc signed.

## Once: the certificate and the key

You need a membership in the [Apple Developer Program](https://developer.apple.com/programs/enroll/). An individual membership is enough, and its legal name is the one macOS shows as the developer.

1. **Certificate.** On your Mac, open Xcode → Settings → Accounts → Manage Certificates, click **+** and choose **Developer ID Application**. Or create it [on Apple's site](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). In Keychain Access, under My Certificates, export it as a `.p12` with a password. The export must include the private key under it.
2. **Notary key.** In App Store Connect, open Users and Access → Integrations → App Store Connect API → **Team Keys** and generate a key with the Developer role. Apple's notary tool [doesn't take individual keys](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api). The `.p8` downloads once.
3. **Secrets.** Store five secrets in an environment named `release` that only version tags can use.

   | Secret | Value |
   | --- | --- |
   | `APPLE_CERTIFICATE` | The `.p12` file in base64 |
   | `APPLE_CERTIFICATE_PASSWORD` | Its password |
   | `APPLE_API_KEY` | The key ID |
   | `APPLE_API_ISSUER` | The issuer ID, shown above the list of keys |
   | `APPLE_API_KEY_CONTENT` | The text of the `.p8` file |

   ```sh
   repo=nicolas-webdev/docklayout
   gh api -X PUT "repos/$repo/environments/release" \
     -F 'deployment_branch_policy[protected_branches]=false' \
     -F 'deployment_branch_policy[custom_branch_policies]=true'
   gh api -X POST "repos/$repo/environments/release/deployment-branch-policies" -f name='v*' -f type=tag
   base64 < certificate.p12 | gh secret set APPLE_CERTIFICATE --env release --repo "$repo"
   gh secret set APPLE_CERTIFICATE_PASSWORD --env release --repo "$repo"
   gh secret set APPLE_API_KEY --env release --repo "$repo"
   gh secret set APPLE_API_ISSUER --env release --repo "$repo"
   gh secret set APPLE_API_KEY_CONTENT --env release --repo "$repo" < AuthKey_XXXXXXXXXX.p8
   ```

   The three commands without input ask for the value. Keep the `.p12`, its password and the `.p8` in a password manager, then delete the files.

### The same certificate for another app

A Developer ID belongs to the developer, not to an app. One certificate and one team key sign everything you ship. GitHub keeps secrets per repository, so run the block above again with `repo` set to the other one.

[nikothine](https://github.com/nicolas-webdev/nikothine)'s release workflow already reads these five names from its own `release` environment, so it needs the secrets and no code. For a new app, copy `scripts/with-apple-signing.sh` and `scripts/notarize.sh`. Neither mentions RubberDock. The first loads the certificate into a temporary keychain, runs your build command with `APPLE_SIGNING_IDENTITY`, `APPLE_KEYCHAIN` and the notary key set, and removes everything afterwards.

## Every release

1. Set the version in `Sources/DockLayoutCore/Version.swift`, `package.json` and `Tests/cli-output.golden`, write its section in `CHANGELOG.md`, and merge that to `main`.
2. Tag the merged commit and push the tag. A tag publishes nothing.

   ```sh
   git switch main && git pull --ff-only
   git tag v0.6.1 && git push origin v0.6.1
   ```

3. Build the draft, and watch it.

   ```sh
   gh workflow run release.yml --ref v0.6.1
   gh run watch
   ```

   It stops before building if the tag, the version or the changelog don't agree, or if the tag already has a release or a draft. Apple's log is printed in the run. Read it for warnings even when the build passes. The first submission of a new account can wait for hours. If the run times out, start it again.
4. Download the image **from the draft, in a browser**, so macOS quarantines it like anyone's download. On a Mac, or a clean account, check what CI can't:
   - Opening it and dragging the app to Applications brings no warning beyond “downloaded from the Internet”.
   - **Settings → Start at Login** is on, and the app is there after you log in again.
   - Coming from an older version, your layouts and sync settings are still there. For Dock Layout, follow [the upgrade steps](../README.md#upgrade).
5. Press **Publish release** on the draft. `npx` and **Check for Updates…** offer it from that moment.
6. Point `Formula/docklayout.rb` at the new tag: change `url`, and set `sha256` to the output of `curl -fsSL <url> | shasum -a 256`.

Keep the file name `DockLayout-<version>.dmg`. Installed copies look for exactly that name.

## Check an image

```sh
scripts/check-dmg.sh --distribution "DockLayout-<version>.dmg"
```

This needs a Mac, but no certificate or account. It checks the contents and both architectures, the Developer ID signature and hardened runtime, Apple's ticket on the image and on the app, and that Gatekeeper accepts both as notarized. It prints the SHA-256 to compare with the one GitHub shows.

## Without GitHub Actions

On a Mac with the certificate in its keychain and a notary profile made with `xcrun notarytool store-credentials`:

```sh
export APPLE_SIGNING_IDENTITY="Developer ID Application: <name> (<team ID>)" NOTARY_PROFILE=<profile>
scripts/build-app.sh && scripts/make-dmg.sh
```
