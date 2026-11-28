param(
    [string] $LuaPath,
    [string] $AddonRoot = (Join-Path $PSScriptRoot '..\src\ShutUpThrall')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$AddonRoot = (Resolve-Path -LiteralPath $AddonRoot).Path
$tocFiles = @(Get-ChildItem -LiteralPath $AddonRoot -File -Filter '*.toc')
if ($tocFiles.Count -ne 1 -or $tocFiles[0].Name -cne 'ShutUpThrall.toc') {
    throw 'Expected exactly one ShutUpThrall.toc; the test target is ambiguous.'
}
if (-not $LuaPath) {
    $localRuntime = Join-Path $PSScriptRoot '..\scratch\lua51\dist\Lua51vs_rel_pdb\lua.exe'
    if (Test-Path -LiteralPath $localRuntime -PathType Leaf) {
        $LuaPath = $localRuntime
    } else {
        $command = Get-Command lua5.1, lua51, lua -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) { $LuaPath = $command.Source }
    }
}
if (-not $LuaPath) { throw 'Lua 5.1 is required. Supply -LuaPath with an existing interpreter.' }
$LuaPath = (Resolve-Path -LiteralPath $LuaPath).Path
$luaVersion = & $LuaPath -e 'io.write(_VERSION)'
if ($LASTEXITCODE -ne 0 -or $luaVersion -ne 'Lua 5.1') {
    throw 'The tests require Lua 5.1, matching the addon language baseline.'
}
$receiptRoot = Join-Path $PSScriptRoot '..\scratch\test-results'
New-Item -ItemType Directory -Path $receiptRoot -Force | Out-Null
$testScript = Join-Path $PSScriptRoot 'addon-tests.lua'
& $LuaPath $testScript $AddonRoot $tocFiles[0].FullName 2>&1 |
    Tee-Object -FilePath (Join-Path $receiptRoot 'addon-tests.log')
$result = $LASTEXITCODE
if ($result -ne 0) { throw "Mocked-host addon tests failed with exit code $result." }
$hashes = [ordered] @{}
Get-ChildItem -LiteralPath $AddonRoot -File | Sort-Object Name | ForEach-Object {
    $hashes[$_.Name] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
}
[ordered] @{
    kind = 'lua51_mocked_host_not_native_client'
    result = 'passed'
    interpreter = $LuaPath
    interpreterSHA256 = (Get-FileHash -LiteralPath $LuaPath -Algorithm SHA256).Hash
    addonRoot = $AddonRoot
    toc = $tocFiles[0].Name
    sourceSHA256 = $hashes
    nativeClientTest = 'not_run'
} | ConvertTo-Json -Depth 5 |
    Set-Content -LiteralPath (Join-Path $receiptRoot 'receipt.json') -Encoding utf8
