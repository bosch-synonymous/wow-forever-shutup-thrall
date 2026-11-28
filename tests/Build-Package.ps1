[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$addonName = 'ShutUpThrall'
$sourceRoot = Join-Path $repositoryRoot "src/$addonName"
$expectedFiles = @('ShutUpThrall.toc', 'Data.lua', 'Core.lua', 'Capture.lua', 'Main.lua', 'README.md', 'Icon.tga')
$distributionFiles = @('LICENSE', 'CHANGELOG.md')
$expectedLoadOrder = @('Data.lua', 'Core.lua', 'Capture.lua', 'Main.lua')
$packageSources = @{}

function Assert-Package([bool] $condition, [string] $message) {
    if (-not $condition) { throw $message }
}

Assert-Package (Test-Path -LiteralPath $sourceRoot -PathType Container) "Missing addon directory: $sourceRoot"
$sourceDirectory = Get-Item -LiteralPath $sourceRoot
Assert-Package (($sourceDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'Addon directory must not be a reparse point.'
$sourceEntries = @(Get-ChildItem -LiteralPath $sourceRoot -Force)
Assert-Package ($sourceEntries.Count -eq $expectedFiles.Count) 'Addon directory contains unexpected or missing files.'
foreach ($fileName in $expectedFiles) {
    $exactMatches = @($sourceEntries | Where-Object { [string]::Equals($_.Name, $fileName, [StringComparison]::Ordinal) })
    Assert-Package ($exactMatches.Count -eq 1 -and -not $exactMatches[0].PSIsContainer) "Missing or incorrectly cased addon file: $fileName"
    Assert-Package (($exactMatches[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) "Addon file must not be a reparse point: $fileName"
    $packageSources[$fileName] = $exactMatches[0].FullName
}

# License and changelog are canonical repository documents, copied into the
# installed addon only while staging. They do not belong in the runtime tree.
foreach ($fileName in $distributionFiles) {
    $distributionPath = Join-Path $repositoryRoot $fileName
    Assert-Package (Test-Path -LiteralPath $distributionPath -PathType Leaf) "Missing distribution document: $fileName"
    $distributionFile = Get-Item -LiteralPath $distributionPath -Force
    Assert-Package ([string]::Equals($distributionFile.Name, $fileName, [StringComparison]::Ordinal)) "Incorrectly cased distribution document: $fileName"
    Assert-Package (($distributionFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) "Distribution document must not be a reparse point: $fileName"
    Assert-Package ($distributionFile.Length -gt 0) "Empty distribution document: $fileName"
    $packageSources[$fileName] = $distributionFile.FullName
}

$toc = @(Get-Content -LiteralPath (Join-Path $sourceRoot 'ShutUpThrall.toc'))
$loadOrder = @($toc | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
Assert-Package ($loadOrder.Count -eq $expectedLoadOrder.Count) 'Unexpected TOC runtime file count.'
for ($index = 0; $index -lt $expectedLoadOrder.Count; $index++) {
    Assert-Package ([string]::Equals($loadOrder[$index], $expectedLoadOrder[$index], [StringComparison]::Ordinal)) "Unexpected TOC load order at position $index"
}
Assert-Package (@($toc | Where-Object { $_ -ceq '## Interface: 16001' }).Count -eq 1) 'Expected Forever loading interface 16001.'
Assert-Package (@($toc | Where-Object { $_ -ceq '## SavedVariables: ShutUpThrallDB' }).Count -eq 1) 'Unexpected SavedVariables declaration.'
Assert-Package (@($toc | Where-Object { $_ -ceq '## IconTexture: Interface\AddOns\ShutUpThrall\Icon' }).Count -eq 1) 'Unexpected addon icon texture path.'
$authorLines = @($toc | Where-Object { $_ -cmatch '^##\s*Author\s*:' })
Assert-Package ($authorLines.Count -eq 1 -and $authorLines[0] -ceq '## Author: Synonymous_Bosch') 'Expected author Synonymous_Bosch.'
$licenseLines = @($toc | Where-Object { $_ -cmatch '^##\s*X-License\s*:' })
Assert-Package ($licenseLines.Count -eq 1 -and $licenseLines[0] -ceq '## X-License: MIT') 'Expected MIT license metadata.'

# The installed icon is an uncompressed, power-of-two true-color TGA. PNG
# masters stay outside the runtime package because WoW does not load PNG here.
$iconBytes = [IO.File]::ReadAllBytes((Join-Path $sourceRoot 'Icon.tga'))
Assert-Package ($iconBytes.Length -ge 18) 'Truncated TGA icon header.'
$iconWidth = [int] $iconBytes[12] + 256 * [int] $iconBytes[13]
$iconHeight = [int] $iconBytes[14] + 256 * [int] $iconBytes[15]
$iconDepth = [int] $iconBytes[16]
Assert-Package ($iconBytes[0] -eq 0 -and $iconBytes[1] -eq 0 -and $iconBytes[2] -eq 2) 'Expected uncompressed true-color TGA without an image ID or color map.'
Assert-Package ($iconWidth -eq 256 -and $iconHeight -eq 256) 'Expected a 256 by 256 addon icon.'
Assert-Package ($iconDepth -eq 24 -or $iconDepth -eq 32) 'Expected 24-bit or 32-bit true-color TGA.'
Assert-Package (($iconBytes[17] -band 0xC0) -eq 0) 'Unsupported TGA pixel interleaving.'
$alphaBits = $iconBytes[17] -band 0x0F
Assert-Package (($iconDepth -eq 24 -and $alphaBits -eq 0) -or ($iconDepth -eq 32 -and ($alphaBits -eq 0 -or $alphaBits -eq 8))) 'Unexpected TGA alpha descriptor.'
$expectedIconBytes = 18 + $iconWidth * $iconHeight * ($iconDepth / 8)
Assert-Package ($iconBytes.Length -eq $expectedIconBytes) 'TGA pixel payload size does not match its header.'
$versionLines = @($toc | Where-Object { $_ -cmatch '^## Version: [0-9]+\.[0-9]+\.[0-9]+$' })
Assert-Package ($versionLines.Count -eq 1) 'Missing or ambiguous package version.'
$version = $versionLines[0].Substring('## Version: '.Length)
$dataBuildLines = @($toc | Where-Object { $_ -cmatch '^## X-Data-Build: [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' })
Assert-Package ($dataBuildLines.Count -eq 1) 'Missing or ambiguous client-data provenance build.'
$dataBuild = $dataBuildLines[0].Substring('## X-Data-Build: '.Length)
$dataText = Get-Content -LiteralPath (Join-Path $sourceRoot 'Data.lua') -Raw
$runtimeVersions = [regex]::Matches($dataText, '(?m)^\s*Version\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+)"\s*,?\s*$')
$runtimeBuilds = [regex]::Matches($dataText, '(?m)^\s*SourceBuild\s*=\s*"([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)"\s*,?\s*$')
Assert-Package ($runtimeVersions.Count -eq 1 -and $runtimeVersions[0].Groups[1].Value -eq $version) 'Runtime/TOC version mismatch.'
Assert-Package ($runtimeBuilds.Count -eq 1 -and $runtimeBuilds[0].Groups[1].Value -eq $dataBuild) 'Runtime/TOC data provenance mismatch.'

$licenseText = Get-Content -LiteralPath $packageSources['LICENSE'] -Raw
Assert-Package ($licenseText.Contains('MIT License') -and $licenseText.Contains('Copyright (c) 2026 Synonymous_Bosch')) 'Distribution license must contain the selected MIT license and author copyright.'
$changelogText = Get-Content -LiteralPath $packageSources['CHANGELOG.md'] -Raw
$versionHeading = '(?m)^## ' + [regex]::Escape($version) + '(?:[ \t].*)?\r?$'
Assert-Package ([regex]::Matches($changelogText, $versionHeading).Count -eq 1) 'Changelog must contain one heading for the current version.'

$manifestFiles = foreach ($fileName in ($expectedFiles + $distributionFiles)) {
    $sourcePath = $packageSources[$fileName]
    [ordered] @{
        path = "$addonName/$fileName"
        bytes = (Get-Item -LiteralPath $sourcePath).Length
        sha256 = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash
    }
}

# Each build gets a new scratch directory. No source or game files are replaced.
$buildName = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
$outputRoot = Join-Path $repositoryRoot "scratch/package/$buildName"
$stageRoot = Join-Path $outputRoot 'stage'
$stagedAddon = Join-Path $stageRoot $addonName
$archivePath = Join-Path $outputRoot "$addonName-$version.zip"
New-Item -ItemType Directory -Path $stagedAddon | Out-Null

foreach ($entry in $manifestFiles) {
    $fileName = $entry.path.Substring($addonName.Length + 1)
    $stagedPath = Join-Path $stagedAddon $fileName
    Copy-Item -LiteralPath $packageSources[$fileName] -Destination $stagedPath
    Assert-Package ((Get-FileHash -LiteralPath $stagedPath -Algorithm SHA256).Hash -eq $entry.sha256) "Staged hash mismatch: $fileName"
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stageRoot, $archivePath, [IO.Compression.CompressionLevel]::Optimal, $false)
$archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
try {
    Assert-Package ($archive.Entries.Count -eq $manifestFiles.Count) 'Archive has unexpected entries.'
    foreach ($entry in $manifestFiles) {
        $matches = @($archive.Entries | Where-Object { [string]::Equals($_.FullName, $entry.path, [StringComparison]::Ordinal) })
        Assert-Package ($matches.Count -eq 1) "Missing, duplicate, or incorrectly cased archive entry: $($entry.path)"
        Assert-Package ($matches[0].Length -eq $entry.bytes) "Archive size mismatch: $($entry.path)"
        $stream = $matches[0].Open()
        $hasher = [Security.Cryptography.SHA256]::Create()
        try {
            $archiveHash = [BitConverter]::ToString($hasher.ComputeHash($stream)).Replace('-', '')
        }
        finally {
            $hasher.Dispose()
            $stream.Dispose()
        }
        Assert-Package ($archiveHash -eq $entry.sha256) "Archive hash mismatch: $($entry.path)"
    }
}
finally {
    $archive.Dispose()
}

$receipt = [ordered] @{
    addon = $addonName
    version = $version
    loadingInterface = 16001
    dataSourceBuild = $dataBuild
    createdUtc = [DateTime]::UtcNow.ToString('o')
    sourceDirectory = $sourceRoot
    archive = $archivePath
    archiveSha256 = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash
    nativeClientVerified = $false
    files = @($manifestFiles)
}
$receiptPath = Join-Path $outputRoot 'manifest.json'
$receipt | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $receiptPath -Encoding utf8
[ordered] @{
    result = 'passed'
    archive = $archivePath
    manifest = $receiptPath
    files = $manifestFiles.Count
    archiveSha256 = $receipt.archiveSha256
} | ConvertTo-Json -Compress
