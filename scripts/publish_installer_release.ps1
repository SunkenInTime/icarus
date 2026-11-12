param(
    [string]$MetadataDir = 'release/metadata',
    [string]$Repository = 'SunkenInTime/icarus'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'common_release.ps1')
$repoRoot = Get-RepoRoot -ScriptDirectory $PSScriptRoot
$version = Get-VersionInfo -RepoRoot $repoRoot
$installer = Join-Path $repoRoot "release/out/desktop/$($version.FullVersion)/icarus-setup.exe"
Assert-AuthenticodeSignatures -Path $installer
$pendingMetadata = & git -C $repoRoot status --porcelain -- pubspec.yaml lib/const/settings.dart $MetadataDir
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect release source status.' }
if (-not [string]::IsNullOrWhiteSpace(($pendingMetadata | Out-String))) {
    throw 'Commit the release version and metadata before publishing, so the release tag identifies the built source.'
}
$metadata = Get-Content (Join-Path $repoRoot "$MetadataDir/$($version.FullVersion).json") -Raw | ConvertFrom-Json
$tag = "desktop-stable-v$($version.FullVersion)"
$releaseList = & gh release list --repo $Repository --limit 100 --json tagName,isDraft
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect existing GitHub releases.' }
$releases = $releaseList | ConvertFrom-Json
# Re-running an old failed release must not take the update feed backwards.
$newer = @($releases | Where-Object {
    -not $_.isDraft -and
    $_.tagName -cmatch "^desktop-stable-v\d+\.\d+\.\d+\+(\d+)$" -and
    [int]$Matches[1] -gt $version.BuildNumber
})
if ($newer.Count -gt 0) {
    throw "$tag is older than $($newer[0].tagName), which is already public. Start a new release instead of re-running this one."
}
$existing = @($releases | Where-Object { $_.tagName -eq $tag })
if ($existing.Count -gt 0 -and -not $existing[0].isDraft) {
    $retryDirectory = Join-Path ([IO.Path]::GetTempPath()) ('icarus-release-retry-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $retryDirectory | Out-Null
    $publishedInstaller = Join-Path $retryDirectory 'icarus-setup.exe'
    try {
        Invoke-RepoCommand -WorkingDirectory $repoRoot -Command 'gh' -Arguments @(
            'release', 'download', $tag, '--repo', $Repository,
            '--pattern', 'icarus-setup.exe', '--dir', $retryDirectory
        )
        Assert-AuthenticodeSignatures -Path $publishedInstaller
        if ((Get-FileHash -LiteralPath $publishedInstaller).Hash -ne (Get-FileHash -LiteralPath $installer).Hash) {
            throw "Release $tag contains different bytes. Use a new build number instead of replacing a public installer."
        }
        Write-Host "The identical signed installer is already public at $tag. Continuing Pages publication."
        return
    }
    finally {
        Remove-Item -LiteralPath $publishedInstaller -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $retryDirectory -Force
    }
}
$draftExists = $existing.Count -gt 0
# Built by release-desktop.yml's linux job (scripts/build_linux_release.ps1).
# A new release goes public with both platforms or not at all.
$appImage = Join-Path $repoRoot "release/out/linux/$($version.FullVersion)/icarus-x86_64.AppImage"
if (-not (Test-Path -LiteralPath $appImage -PathType Leaf)) {
    throw "Linux AppImage not found at $appImage. Download the linux job's artifact before publishing."
}
$notesFile = Join-Path ([IO.Path]::GetTempPath()) ("icarus-release-notes-" + [guid]::NewGuid() + '.md')
try {
    @($metadata.changes | ForEach-Object { '- ' + $_.message }) | Set-Content -LiteralPath $notesFile -Encoding UTF8
    if (-not $draftExists) {
        $target = (& git -C $repoRoot rev-parse HEAD).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Could not resolve release commit.' }
        Invoke-RepoCommand -WorkingDirectory $repoRoot -Command 'gh' -Arguments @(
            'release', 'create', $tag, '--repo', $Repository, '--target', $target,
            '--title', $metadata.title, '--notes-file', $notesFile, '--draft'
        )
    }
    Invoke-RepoCommand -WorkingDirectory $repoRoot -Command 'gh' -Arguments @(
        'release', 'upload', $tag, $installer, $appImage, '--repo', $Repository, '--clobber'
    )
    Invoke-RepoCommand -WorkingDirectory $repoRoot -Command 'gh' -Arguments @(
        'release', 'edit', $tag, '--repo', $Repository, '--draft=false', '--latest=true'
    )
}
finally {
    Remove-Item -LiteralPath $notesFile -Force -ErrorAction SilentlyContinue
}
