<#
Creates the key that signs the release APKs and stores it as secrets of the GitHub environment "release".
Run it once, yourself, on your own machine (needs a JDK for keytool and gh logged in with admin on the repo):

    powershell -ExecutionPolicy Bypass -File tools\release\setup-signing.ps1

What it does:
  1. Makes a PKCS12 keystore with a random password in a folder outside the repository
     (default: %USERPROFILE%\.edge-jevification-signing). The password never shows on screen.
  2. Stores the keystore (base64), the password and the alias as secrets of the "release" environment with gh.
     Only the Release workflow can read them, and only for tags v*.
  3. Writes signing.properties next to the keystore, so a local release build can use the same key:
     set EJ_SIGNING_PROPERTIES to its path before building.

Back up that folder somewhere safe and offline (a password manager, an encrypted drive). Android installs an update
over an installed app only when both are signed with the same key: lose it and every user has to uninstall, losing
the downloaded models, to get the next version.
#>
param(
    [string]$Repo = "felipe-dpmedeiros/edge-jevification",
    [string]$Dir = (Join-Path $env:USERPROFILE ".edge-jevification-signing"),
    [string]$Alias = "release"
)
$ErrorActionPreference = "Stop"

function Find-Keytool {
    if ($env:JAVA_HOME) {
        $k = Join-Path $env:JAVA_HOME "bin\keytool.exe"
        if (Test-Path $k) { return $k }
    }
    $cmd = Get-Command keytool -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw "keytool not found: install a JDK (the build uses 17) and set JAVA_HOME to it."
}

gh auth status *> $null
if ($LASTEXITCODE -ne 0) { throw "gh is not logged in: run 'gh auth login' first." }

$keystore = Join-Path $Dir "release.jks"
if (Test-Path $keystore) {
    throw "$keystore already exists. Keep using it: a new key cannot update apps signed with the old one."
}
New-Item -ItemType Directory -Force -Path $Dir | Out-Null

# 32 characters from a cryptographic random generator, letters and digits only
$bytes = New-Object byte[] 24
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$password = [Convert]::ToBase64String($bytes).Replace("+", "x").Replace("/", "y").TrimEnd("=")

$keytool = Find-Keytool
$env:EJ_SIGNING_TMP = $password
try {
    & $keytool -genkeypair -keystore $keystore -storetype PKCS12 -alias $Alias -keyalg RSA -keysize 4096 `
        -validity 10000 -dname "CN=Edge Jevification" -storepass:env EJ_SIGNING_TMP -keypass:env EJ_SIGNING_TMP
    if ($LASTEXITCODE -ne 0) { throw "keytool failed" }
    $fingerprint = (& $keytool -list -v -keystore $keystore -alias $Alias -storepass:env EJ_SIGNING_TMP |
        Select-String "SHA256:" | Select-Object -First 1).ToString().Trim()
} finally {
    Remove-Item Env:EJ_SIGNING_TMP -ErrorAction SilentlyContinue
}

$storeFile = $keystore.Replace("\", "/")
Set-Content -Path (Join-Path $Dir "signing.properties") -Encoding ASCII -Value @(
    "storeFile=$storeFile",
    "storePassword=$password",
    "keyAlias=$Alias",
    "keyPassword=$password"
)

$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystore))
gh secret set ANDROID_KEYSTORE_BASE64 --env release --repo $Repo --body $b64
if ($LASTEXITCODE -ne 0) { throw "gh secret set failed (does the 'release' environment exist?)" }
gh secret set ANDROID_KEYSTORE_PASSWORD --env release --repo $Repo --body $password
gh secret set ANDROID_KEY_ALIAS --env release --repo $Repo --body $Alias

Write-Host ""
Write-Host "Done. The release environment of $Repo now holds the signing key."
Write-Host "Certificate $fingerprint"
Write-Host "Back up $Dir somewhere safe and offline: without it no update can install over this version."
