param(
    [Parameter(Mandatory)] [string] $CrtDirectory,
    [string] $Compiler = 'ISCC.exe'
)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')
$bundle = 'build/windows/x64/runner/Release'
if (!(Test-Path "$bundle/dayloom.exe")) { throw 'Run flutter build windows --release first' }
New-Item -ItemType Directory -Force dist | Out-Null
foreach ($name in @('msvcp140.dll','msvcp140_1.dll','msvcp140_2.dll','vcruntime140.dll','vcruntime140_1.dll')) {
    Copy-Item -LiteralPath (Join-Path $CrtDirectory $name) -Destination $bundle
}
$files = Get-ChildItem -LiteralPath $bundle | Where-Object { $_.Name -ne 'UserData' }
Compress-Archive -LiteralPath $files.FullName -DestinationPath dist/Dayloom-windows-x64.zip -Force
& $Compiler /Qp installer/dayloom.iss
if ($LASTEXITCODE) { throw 'Inno Setup failed' }

