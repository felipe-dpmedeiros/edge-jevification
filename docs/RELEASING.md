# Releasing Edge Jevification

An APK release is a tag: pushing `vX.Y.Z` runs `.github/workflows/release.yml`, which builds the APK from that
commit, checks it, signs it with the project key, attests where it was built and publishes it on the Releases page.

## How the repository is protected

- **`main`** changes only through pull requests whose CI checks (`Flutter`, `Android`) pass; force pushes and
  deleting the branch are blocked.
- **Tags `v*` and `weights-*`** can only be created by the maintainers, and cannot be moved or deleted once
  pushed. **Releases are immutable**: once published, their files cannot be replaced or added to.
- **The signing key** exists only as secrets of the `release` environment, which accepts nothing but tags `v*`.
  Pull requests, from forks or not, never see it; CI builds are signed with a throwaway debug key.
- **GitHub Actions** get a read-only token by default, may only use GitHub's own actions (pinned by commit SHA and
  kept current by Dependabot), and workflows from outside contributors wait for a maintainer's approval.
- Secret scanning with push protection, Dependabot alerts and security updates, CodeQL and private vulnerability
  reporting ([SECURITY.md](../SECURITY.md)) are on.

## 1. Once: the signing key

On your own machine, with a JDK (for `keytool`) and `gh` logged in:

```powershell
powershell -ExecutionPolicy Bypass -File tools\release\setup-signing.ps1
```

It creates a PKCS12 key with a random password in `%USERPROFILE%\.edge-jevification-signing` (outside the
repository), stores it as the secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` and
`ANDROID_KEY_ALIAS` of the `release` environment and prints the certificate's SHA-256.

**Back that folder up somewhere safe and offline.** Android only installs an update over an installed app signed
with the same key: without it, every user would have to uninstall (and download the models again) to update.

On other systems, the same by hand:

```sh
keytool -genkeypair -keystore release.jks -storetype PKCS12 -alias release -keyalg RSA -keysize 4096 \
  -validity 10000 -dname "CN=Edge Jevification"
gh secret set ANDROID_KEYSTORE_BASE64 --env release --body "$(base64 -w0 release.jks)"
gh secret set ANDROID_KEYSTORE_PASSWORD --env release     # prompts for the value
gh secret set ANDROID_KEY_ALIAS --env release --body release
```

## 2. Each release

1. In a pull request, raise `version:` in `pubspec.yaml`, for example from `0.1.0+1` to `0.1.1+2`. The number
   after `+` is Android's version code and must always grow. Merge it once CI passes.
2. Tag the merged commit and push the tag:

   ```sh
   git checkout main && git pull
   git tag v0.1.1
   git push origin v0.1.1
   ```

3. Follow the Release workflow under **Actions**. It refuses a tag that does not match `pubspec.yaml`, an APK
   where R8 removed the engine's JNI callbacks and an APK signed with a debug key. The release gets the APK,
   `SHA256SUMS.txt` and, in its notes, the certificate's SHA-256.

## The weights

The APK does not carry the models. It downloads the backbone from Hugging Face and the converted Jeveration
weights from the `weights-v1` release of this repository (`docs/BUILDING.md`, "The weights"). That release is
made by hand, once per set of weights, after checking each file's SHA-256 against
`android/app/src/main/kotlin/io/github/felipedpmedeiros/edgejevification/engine/ModelCatalog.kt`:

```sh
gh release create weights-v1 jev-heads.gguf jev-lora.gguf jev-source.gguf \
  --title "Weights v1" --notes-file release-notes-weights-v1.md
```

Upload every file in that one command: the release is immutable once published. Changing or adding a file
means a new release (`weights-v2`) and new hashes in `ModelCatalog.kt`, which also keeps installed apps from
downloading a file that fails their check.
