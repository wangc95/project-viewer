$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$Pubspec = Get-Content (Join-Path $Root 'pubspec.yaml')
$VersionLine = $Pubspec | Where-Object { $_ -match '^version:\s*' } | Select-Object -First 1
if (-not $VersionLine) { throw 'pubspec.yaml is missing the application version.' }
$Version = ($VersionLine -replace '^version:\s*', '').Split('+')[0].Trim()
if ($env:APP_VERSION -and $env:APP_VERSION -ne $Version) {
  throw "Tag version $env:APP_VERSION does not match pubspec version $Version."
}

$Release = Join-Path $Root 'build\windows\x64\runner\Release'
$Parser = Join-Path $Root 'build\mpp-parser'
if (-not (Test-Path (Join-Path $Release 'projectviewer.exe'))) {
  throw 'Run flutter build windows --release before packaging.'
}
if (-not (Test-Path (Join-Path $Parser 'runtime\bin\java.exe'))) {
  throw 'Run scripts/build-mpp-parser.ps1 before packaging.'
}

$BundledParser = Join-Path $Release 'parser'
if (Test-Path $BundledParser) { Remove-Item $BundledParser -Recurse -Force }
Copy-Item $Parser $BundledParser -Recurse -Force
Copy-Item (Join-Path $Root 'LICENSE') (Join-Path $Release 'LICENSE.txt') -Force
Copy-Item (Join-Path $Root 'assets\fonts\LICENSE.txt') (Join-Path $Release 'FONT-LICENSE.txt') -Force
Copy-Item (Join-Path $Root 'assets\examples\sample-project.xml') (Join-Path $Release 'sample-project.xml') -Force

$Dist = Join-Path $Root 'dist'
New-Item -ItemType Directory -Force -Path $Dist | Out-Null
$Portable = Join-Path $Dist "ProjectViewer-$Version-windows-x64"
if (Test-Path $Portable) { Remove-Item $Portable -Recurse -Force }
Copy-Item $Release $Portable -Recurse -Force
$Zip = Join-Path $Dist "ProjectViewer-$Version-windows-x64-portable.zip"
if (Test-Path $Zip) { Remove-Item $Zip -Force }
Compress-Archive -Path (Join-Path $Portable '*') -DestinationPath $Zip -CompressionLevel Optimal

$Compiler = $env:ISCC_PATH
if (-not $Compiler) {
  $Candidates = @(
    (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
    (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe')
  )
  $Compiler = $Candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Compiler -or -not (Test-Path $Compiler)) {
  throw 'Inno Setup 6 compiler not found. Install Inno Setup 6 or set ISCC_PATH.'
}
& $Compiler "/DAppVersion=$Version" (Join-Path $Root 'packaging\windows.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed to build the Windows installer.' }
$Installer = Join-Path $Dist "ProjectViewer-$Version-windows-x64-setup.exe"
if (-not (Test-Path $Installer)) { throw 'Inno Setup did not create the installer.' }
$Checksums = @($Zip, $Installer) | ForEach-Object {
  $Hash = (Get-FileHash $_ -Algorithm SHA256).Hash.ToLowerInvariant()
  "$Hash  $(Split-Path $_ -Leaf)"
}
Set-Content -Path (Join-Path $Dist 'SHA256SUMS-windows-x64.txt') -Value $Checksums -Encoding ascii

Write-Host "Windows portable package: $Zip"
Write-Host "Windows installer: $Installer"
