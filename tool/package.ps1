param(
    [string]$Flutter = 'flutter',
    [string]$Dart = 'dart',
    [string]$OutputDirectory,
    [switch]$VerifyCompanion,
    [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$project = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Push-Location $project
try {
    if (-not $SkipBuild) {
        & $Flutter build windows --release --target lib/main.dart
        if ($LASTEXITCODE -ne 0) { throw 'Flutter build failed' }
    }
    $source = Join-Path $project 'build\windows\x64\runner\Release'
    & (Join-Path $PSScriptRoot 'check-version.ps1') -Executable (Join-Path $source 'ReelTide.exe') | Out-Null
    $stage = Join-Path $project ('build\package-' + [guid]::NewGuid().ToString('N'))
    $data = Join-Path $stage 'data'
    New-Item -ItemType Directory -Path $data -Force | Out-Null
    # Ship only these binaries. The first-run screen fetches libmpv and ANGLE.
    $binary = @(
        'ReelTide.exe', 'flutter_windows.dll', 'media_kit_video_plugin.dll',
        'media_kit_libs_windows_video_plugin.dll', 'volume_controller_plugin.dll'
    )
    foreach ($file in $binary) {
        Copy-Item -LiteralPath (Join-Path $source $file) -Destination $stage
    }
    $native = Join-Path $source 'native_assets.json'
    if (Test-Path -LiteralPath $native) { Copy-Item -LiteralPath $native -Destination $stage }
    # The rest of data/ may contain personal subscriptions, history and API keys.
    foreach ($asset in 'app.so', 'icudtl.dat', 'flutter_assets') {
        Copy-Item -LiteralPath (Join-Path $source "data\$asset") -Destination $data -Recurse
    }
    foreach ($doc in 'LICENSE', 'docs\START-HERE.txt', 'docs\third-party.md') {
        Copy-Item -LiteralPath $doc -Destination $stage
    }

    # Separate, opt-in CLI. The player never launches it from a subscription.
    $tools = Join-Path $stage 'tools'
    New-Item -ItemType Directory -Path $tools | Out-Null
    & $Dart compile exe tool/bridge/server.dart -o (Join-Path $tools 'ReelTide-Bridge.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Bridge build failed' }
    $bridgeFiles = @('hosts/host.mjs','hosts/host.py','hosts/Host.java',
                     'samples/media.mjs','samples/media.py','samples/Sample.java')
    foreach ($dir in 'hosts','samples') {
        New-Item -ItemType Directory -Path (Join-Path $tools $dir) | Out-Null
    }
    foreach ($file in $bridgeFiles) {
        Copy-Item -LiteralPath (Join-Path 'tool/bridge' $file) -Destination (Join-Path $tools $file)
    }
    # Keep relative links in the offline guides usable after extraction.
    $guides = @('docs/usage.md','docs/sources.md','docs/devices.md',
                'docs/images/guide.png','docs/images/drawer.png')
    New-Item -ItemType Directory -Path (Join-Path $stage 'docs/images') -Force | Out-Null
    foreach ($file in $guides) {
        Copy-Item -LiteralPath $file -Destination (Join-Path $stage $file)
    }
    $binary += 'tools/ReelTide-Bridge.exe'
    $name = 'ReelTide-Windows-x64.zip'
    if (-not $OutputDirectory) { $OutputDirectory = $project }
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    $output = Join-Path $OutputDirectory $name
    $tmp = Join-Path $project ('build\' + $name)
    Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $tmp -CompressionLevel Optimal -Force
    $zip = [System.IO.Compression.ZipFile]::OpenRead($tmp)
    try {
        $entries = $zip.Entries.FullName -replace '\\','/'
        $required = $binary + $guides + @($bridgeFiles | ForEach-Object { "tools/$_" }) + @(
            'data/app.so','data/icudtl.dat','data/flutter_assets/assets/public-sources.json',
            'data/flutter_assets/NOTICES.Z', 'LICENSE', 'START-HERE.txt', 'third-party.md'
        )
        foreach ($file in $required) {
            if ($entries -notcontains $file) { throw "Missing file $file" }
        }
        foreach ($file in $entries) {
            if ($file -match '\.(exe|dll|7z|zip)$' -and $file -notin $binary) {
                throw "Unexpected binary $file"
            }
            if ($file -match '(^|/)(tvbox\.json|.*\.tmp|.*\.log|.*\.damaged-.*|\.env.*|.*\.(pem|key|pfx))$') {
                throw "Found private data in portable build: $file"
            }
        }
    } finally { $zip.Dispose() }
    if ($VerifyCompanion) {
        # Resolve hosts relative to the installed EXE, including paths with spaces.
        $expanded = Join-Path $project ('build\portable test ' + [guid]::NewGuid().ToString('N'))
        [System.IO.Compression.ZipFile]::ExtractToDirectory($tmp, $expanded)
        & $Flutter test --no-pub --reporter expanded "--dart-define=PORTABLE_CHECK=$expanded" tool/package_test.dart
        if ($LASTEXITCODE -ne 0) { throw 'Portable companion validation failed' }
    }
    Copy-Item -LiteralPath $tmp -Destination $output -Force
    $hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash
    "$hash  $name" | Set-Content -LiteralPath "$output.sha256" -Encoding Ascii
    Write-Output $output
    Write-Output $hash
} finally {
    Pop-Location
}
