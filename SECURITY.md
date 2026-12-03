# Security policy

## Reporting a vulnerability

Please report security problems privately: open the **Security** tab of this repository and choose **Report a
vulnerability**. Do not open a public issue for them. Include what you found, how to reproduce it and which
release or commit you tested.

Only the latest release gets fixes.

## Scope

- The Android app and its native engine (`native/lumenjev`), including how it reads photos and model files.
- The model downloads: the app fetches each file over HTTPS from Hugging Face, at a pinned revision, and checks
  it against the SHA-256 pinned in `ModelCatalog.kt` before using it. The converted Jeveration weights are in
  [felipedpm/Jeveration-GGUF](https://huggingface.co/felipedpm/Jeveration-GGUF).
- The build and release pipeline in `.github/workflows`.

Problems in llama.cpp, Flutter or the models themselves belong to those projects, though a report here is welcome
when the app is affected.

## Verifying a release

Every APK on the Releases page is built by the Release workflow from a tagged commit and signed with the project
key. To check one you downloaded:

```sh
sha256sum -c SHA256SUMS.txt
gh attestation verify edge-jevification-vX.Y.Z-arm64.apk --repo felipe-dpmedeiros/edge-jevification
```

The release notes also give the SHA-256 of the signing certificate; every release is signed with the same one,
so Android installs updates over the previous version. Releases are immutable: once published, their files cannot
be replaced.
