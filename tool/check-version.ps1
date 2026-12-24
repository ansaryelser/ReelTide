param(
    [string]$Tag,
    [string]$Executable
)
$ErrorActionPreference = 'Stop'
$pubspec = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../pubspec.yaml') -Raw
if ($pubspec -cnotmatch '(?m)^version:\s*((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))\+([0-9]+)\s*$') {
    throw 'Expected pubspec.yaml version MAJOR.MINOR.PATCH+BUILD.'
}
$version = $Matches[1]
$build = $Matches[2]
if ($PSBoundParameters.ContainsKey('Tag') -and $Tag -cne "v$version") {
    throw "The tag must match pubspec.yaml. Expected v$version."
}
if ($Executable) {
    $actual = (Get-Item -LiteralPath $Executable).VersionInfo.ProductVersion
    if ($actual -cne "$version+$build") {
        throw "Windows product version $actual does not match $version+$build."
    }
}
Write-Output $version
