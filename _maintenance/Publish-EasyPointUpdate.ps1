#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$ReleaseDirectory,

    [ValidateSet('test', 'stable')]
    [string]$Target = 'test',

    [string]$TestSignerSha256,

    [switch]$ValidateOnly
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security

function Read-SignedManifest {
    param([string]$Path)

    $manifestFile = Get-Item -LiteralPath $Path
    if ($manifestFile.PSIsContainer -or $manifestFile.Length -lt 1 -or $manifestFile.Length -gt 256KB) {
        throw "Invalid EasyPoint manifest size: $Path"
    }

    $bytes = [IO.File]::ReadAllBytes($manifestFile.FullName)
    $envelope = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json -ErrorAction Stop
    $payload = [Convert]::FromBase64String($envelope.payload)
    $signature = [Convert]::FromBase64String($envelope.signature)
    $content = [Security.Cryptography.Pkcs.ContentInfo]::new($payload)
    $cms = [Security.Cryptography.Pkcs.SignedCms]::new($content, $true)
    $cms.Decode($signature)
    $cms.CheckSignature($true)
    if ($cms.SignerInfos.Count -ne 1 -or !$cms.SignerInfos[0].Certificate) {
        throw "Expected one EasyPoint manifest signing certificate."
    }

    $manifest = [Text.Encoding]::UTF8.GetString($payload) | ConvertFrom-Json -ErrorAction Stop
    if ($manifest.schema -ne 1 -or $manifest.app -cne 'EasyPoint' -or
        $manifest.edition -cne 'standard' -or $manifest.platform -cne 'windows-x64' -or
        $manifest.channel -cne $Target -or $manifest.version -cnotmatch '\AV[0-9]{1,8}(\.[0-9]{1,8}){2}\z' -or
        $manifest.sha256 -cnotmatch '\A[0-9a-fA-F]{64}\z') {
        throw "This manifest does not match the current EasyPoint Standard x64 update format."
    }
    if ($manifest.packageUrl -cne "packages/EasyPoint-$($manifest.version)-x64-Setup.exe") {
        throw "Unexpected installer filename in the signed manifest."
    }

    $expiresValue = $manifest.expiresAt
    if ($expiresValue -is [DateTime] -or $expiresValue -is [DateTimeOffset]) {
        $expiresAt = [DateTimeOffset]$expiresValue
    }
    else {
        $expiresAt = [DateTimeOffset]::ParseExact([string]$expiresValue, 'yyyy-MM-ddTHH:mm:ssZ',
            [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal)
    }
    return [pscustomobject]@{
        Manifest = $manifest
        Bytes = $bytes
        ExpiresAt = $expiresAt
        Signer = $cms.SignerInfos[0].Certificate
    }
}

$urlBase = "https://easypoint.xyz/updates/$Target"
$releaseRoot = (Resolve-Path -LiteralPath $ReleaseDirectory).ProviderPath
$signed = Read-SignedManifest -Path (Join-Path $releaseRoot 'manifest.json')
$release = $signed.Manifest
if ($signed.ExpiresAt -le [DateTimeOffset]::UtcNow) { throw "The signed release manifest has expired." }
if ($Target -eq 'test' -and $release.manifestUrl -cne "$urlBase/manifest.json") {
    throw "Build a test installer for the official test feed before staging it here."
}

$sourceInstaller = Get-Item -LiteralPath (Join-Path $releaseRoot $release.packageUrl)
if ($sourceInstaller.PSIsContainer -or $sourceInstaller.Length -ne $release.size -or
    (Get-FileHash -LiteralPath $sourceInstaller.FullName -Algorithm SHA256).Hash -ine $release.sha256) {
    throw "The installer size or SHA-256 does not match the signed manifest."
}
if ($sourceInstaller.Length -gt 100MB) {
    throw "The installer exceeds the GitHub repository limit of 100 MiB."
}

if ($Target -eq 'test') {
    if ($TestSignerSha256 -notmatch '\A[0-9a-fA-F]{64}\z') {
        throw "Supply the test certificate SHA-256 fingerprint printed by the release script."
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $pin = ([BitConverter]::ToString($sha.ComputeHash($signed.Signer.RawData))).Replace('-', '')
    }
    finally {
        $sha.Dispose()
    }
    if ($pin -ine $TestSignerSha256) { throw "The manifest does not match the expected test signer." }
}
else {
    $installerSignature = Get-AuthenticodeSignature -LiteralPath $sourceInstaller.FullName
    if ($installerSignature.Status -ne 'Valid' -or !$installerSignature.TimeStamperCertificate -or
        $installerSignature.SignerCertificate.Thumbprint -ne $signed.Signer.Thumbprint) {
        throw "The installer must have a valid timestamped Authenticode signature from the manifest signer."
    }
}

$siteRoot = Split-Path -Parent $PSScriptRoot
$destination = Join-Path $siteRoot "updates\$Target"
$destinationInstaller = Join-Path $destination $release.packageUrl
$destinationManifest = Join-Path $destination 'manifest.json'

if ($ValidateOnly) {
    Write-Output "Validated EasyPoint $($release.version). Target manifest: $urlBase/manifest.json"
    return
}
if (!$PSCmdlet.ShouldProcess($destination, "Stage EasyPoint $($release.version) for GitHub Pages")) {
    return
}

$packages = Split-Path -Parent $destinationInstaller
New-Item -ItemType Directory -Force -Path $packages | Out-Null
$lockPath = Join-Path $destination '.publish.lock'
$lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
$pendingInstaller = Join-Path $packages ".setup-$([Guid]::NewGuid().ToString('N')).tmp"
$pendingManifest = Join-Path $destination ".manifest-$([Guid]::NewGuid().ToString('N')).tmp"
try {
    if (Test-Path -LiteralPath $destinationManifest) {
        $current = Read-SignedManifest -Path $destinationManifest
        $newVersion = [version]$release.version.Substring(1)
        $currentVersion = [version]$current.Manifest.version.Substring(1)
        if ($newVersion -lt $currentVersion) { throw "The target already lists a newer release." }
        if ($newVersion -eq $currentVersion -and
            ($release.sha256 -ine $current.Manifest.sha256 -or $signed.ExpiresAt -lt $current.ExpiresAt)) {
            throw "A same-version refresh must retain the installer and its manifest validity period."
        }
    }

    if (Test-Path -LiteralPath $destinationInstaller) {
        if ((Get-FileHash -LiteralPath $destinationInstaller -Algorithm SHA256).Hash -ine $release.sha256) {
            throw "This version already has a different installer in the website repository."
        }
    }
    else {
        [IO.File]::Copy($sourceInstaller.FullName, $pendingInstaller, $false)
        if ((Get-FileHash -LiteralPath $pendingInstaller -Algorithm SHA256).Hash -ine $release.sha256) {
            throw "The installer changed while copying."
        }
        [IO.File]::Move($pendingInstaller, $destinationInstaller)
    }

    [IO.File]::WriteAllBytes($pendingManifest, $signed.Bytes)
    if (Test-Path -LiteralPath $destinationManifest) {
        [IO.File]::Replace($pendingManifest, $destinationManifest, [NullString]::Value)
    }
    else {
        [IO.File]::Move($pendingManifest, $destinationManifest)
    }
}
finally {
    foreach ($pending in @($pendingInstaller, $pendingManifest)) {
        if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending -Force }
    }
    $lock.Dispose()
}

Write-Output "Installer: $urlBase/$($release.packageUrl)"
Write-Output "Manifest:  $urlBase/manifest.json"
Write-Output "The release is staged locally for review and GitHub Pages publication."
