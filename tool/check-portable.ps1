param(
    [string]$Zip = 'ReelTide-Windows-x64.zip',
    [string]$Dart = 'dart'
)
$ErrorActionPreference = 'Stop'
$archive = Get-Item -LiteralPath $Zip
$expected = (Get-Content -LiteralPath "$($archive.FullName).sha256" -Raw).Trim()
if ($expected -ne "$((Get-FileHash -LiteralPath $archive.FullName).Hash)  $($archive.Name)") {
    throw 'Portable ZIP checksum mismatch'
}
$project = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$stage = Join-Path $project ('build\映潮 portable ' + [guid]::NewGuid().ToString('N'))
[System.IO.Compression.ZipFile]::ExtractToDirectory($archive.FullName, $stage)
$exe = Join-Path $stage 'ReelTide.exe'
$profileFile = Join-Path $stage 'data\tvbox.json'
if (Test-Path -LiteralPath $profileFile) { throw 'Unexpected profile in ZIP' }
& (Join-Path $PSScriptRoot 'check-version.ps1') -Executable $exe
& $Dart (Join-Path $PSScriptRoot 'check_runtime.dart') $stage
if ($LASTEXITCODE -ne 0) { throw 'Runtime validation failed' }

function Test-PortableLaunch([switch]$Incomplete) {
    $child = Start-Process -FilePath $exe -WorkingDirectory $stage -WindowStyle Hidden -PassThru
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($child.WaitForExit(250)) { throw "Unexpected exit $($child.ExitCode)" }
            $child.Refresh()
            $modules = @($child.Modules)
            if ($Incomplete) {
                if ($watch.Elapsed.TotalSeconds -ge 3) { break }
            } elseif ($modules.ModuleName -contains 'media_kit_video_plugin.dll' -and
                      (Test-Path -LiteralPath $profileFile)) {
                break
            }
        } while ($watch.Elapsed.TotalSeconds -lt 15)
        if ($modules.ModuleName -notcontains 'flutter_windows.dll') { throw 'Engine did not load' }
        if ($Incomplete) {
            if ($modules.ModuleName -contains 'media_kit_video_plugin.dll' -or
                (Test-Path -LiteralPath $profileFile) -or (Test-Path -LiteralPath $dll)) {
                throw 'Incomplete installation loaded the plugin, installed a library or wrote a profile'
            }
            return
        }
        if (-not (Test-Path -LiteralPath $profileFile)) { throw 'Missing local profile' }
        foreach ($file in 'media_kit_video_plugin.dll','libmpv-2.dll','libEGL.dll','libGLESv2.dll') {
            if ($modules.FileName -notcontains (Join-Path $stage $file)) {
                throw "Failed to load $file from the extracted ZIP"
            }
        }
        if ($child.WaitForExit(1250)) { throw 'Unexpected exit after registration' }
    } finally {
        if (-not $child.HasExited) {
            [void]$child.CloseMainWindow()
            if (-not $child.WaitForExit(3000)) {
                $child.Kill()
                $child.WaitForExit()
            }
        }
        $child.Dispose()
    }
}

# Only the newly extracted copy is modified. No developer profile is accessed.
$dll = Join-Path $stage 'libmpv-2.dll'
Rename-Item -LiteralPath $dll -NewName 'libmpv-2.dll.saved'
Test-PortableLaunch -Incomplete
Rename-Item -LiteralPath "$dll.saved" -NewName 'libmpv-2.dll'
Write-Output 'PASS incomplete extraction does not download a replacement or initialize subscriptions'
Test-PortableLaunch
$profileData = Get-Content -LiteralPath $profileFile -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $profileData.sources) { throw 'No initial sample subscription' }
Write-Output 'PASS first launch loaded bundled DLLs and created a new profile'
Test-PortableLaunch
Write-Output 'PASS second launch'
[IO.File]::WriteAllText($profileFile, '{"appearance":"dark","sources":[],"favorites":[],"history":[],"parallel":3}')
$before = (Get-FileHash -LiteralPath $profileFile).Hash
Test-PortableLaunch
if ((Get-FileHash -LiteralPath $profileFile).Hash -ne $before) { throw 'Existing profile changed' }
Write-Output 'PASS existing profile preserved'
