$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$Maven = Get-Command mvn -ErrorAction SilentlyContinue
if (-not $Maven) { throw 'MPP parser build requires Maven on PATH.' }
if (-not $env:JAVA_HOME) { throw 'MPP parser build requires JAVA_HOME (JDK 21 with jlink).' }
$Java = Join-Path $env:JAVA_HOME 'bin\java.exe'
$Jlink = Join-Path $env:JAVA_HOME 'bin\jlink.exe'
if (-not (Test-Path $Java) -or -not (Test-Path $Jlink)) {
  throw 'MPP parser build requires a complete JDK 21 installation with jlink.'
}

$Pom = Join-Path $Root 'native\mpp-parser\pom.xml'
& $Maven.Source -B -f $Pom clean package
if ($LASTEXITCODE -ne 0) { throw 'Maven parser build or tests failed.' }

$Target = Join-Path $Root 'native\mpp-parser\target'
$Output = Join-Path $Root 'build\mpp-parser'
if (Test-Path $Output) { Remove-Item $Output -Recurse -Force }
$Lib = Join-Path $Output 'lib'
$Source = Join-Path $Output 'source\src'
$Licenses = Join-Path $Output 'licenses'
New-Item -ItemType Directory -Force -Path $Lib, $Source, $Licenses | Out-Null
Get-ChildItem $Output -File -Filter '*-mpp-parser.jar' | Remove-Item -Force
Copy-Item (Join-Path $Target 'projectviewer-mpp-parser.jar') $Output
Copy-Item (Join-Path $Target 'lib\*.jar') $Lib
Copy-Item (Join-Path $Root 'native\mpp-parser\src\*') $Source -Recurse -Force
Copy-Item (Join-Path $Root 'native\mpp-parser\pom.xml') (Join-Path $Output 'source\pom.xml')
Copy-Item (Join-Path $Root 'native\mpp-parser\LICENSE-MPXJ.txt') (Join-Path $Output 'licenses\LICENSE-MPXJ.txt') -Force
Copy-Item (Join-Path $env:JAVA_HOME 'release') (Join-Path $Output 'licenses\JAVA-release.txt') -Force

$Runtime = Join-Path $Output 'runtime'
& $Jlink --add-modules java.base,java.desktop,java.logging,java.xml,java.sql,java.naming,jdk.unsupported,jdk.charsets `
  --strip-debug --no-header-files --no-man-pages --compress=zip-6 --output $Runtime
if ($LASTEXITCODE -ne 0) { throw 'Could not create the bundled Java runtime.' }
# Generate base CDS archive so AppCDS can layer on top of it.
& (Join-Path $Runtime 'bin\java.exe') -Xshare:dump *> $null

$Python = Get-Command python -ErrorAction SilentlyContinue
if (-not $Python) { throw 'Python 3 is required to prepare bundled parser notices and source archives.' }
& $Python.Source (Join-Path $Root 'scripts\parser-licenses.py') $Output
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare parser license notices and source archives.' }

$Fixture = Join-Path $Root 'test\fixtures\mpp\baseline.mpp'
$SmokeOutput = Join-Path $Root 'build\mpp-parser-smoke.json'
$SortedJars = Get-ChildItem $Lib -File -Filter '*.jar' |
  Sort-Object -Property { $_.Name } |
  ForEach-Object { "lib\$($_.Name)" }
$Classpath = (@('projectviewer-mpp-parser.jar') + $SortedJars) -join ';'
$JsaPath = Join-Path $Output 'mpp-parser.jsa'
if (Test-Path $JsaPath) { Remove-Item $JsaPath -Force }
Push-Location $Output
try {
  # Pass the JVM flags as an array: an unquoted -Djava.awt.headless=true token is
  # split at the first dot by PowerShell's argument parser into two arguments.
  $JavaArgs = @('-Xmx512m', '-Djava.awt.headless=true', '-XX:ArchiveClassesAtExit=mpp-parser.jsa',
    '-cp', $Classpath, 'com.projectviewer.parser.MppParser', $Fixture, $SmokeOutput)
  & (Join-Path $Runtime 'bin\java.exe') @JavaArgs
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $SmokeOutput)) {
    if (Test-Path $JsaPath) { Remove-Item $JsaPath -Force }
    $FallbackArgs = @('-Xmx512m', '-Djava.awt.headless=true', '-cp', $Classpath,
      'com.projectviewer.parser.MppParser', $Fixture, $SmokeOutput)
    & (Join-Path $Runtime 'bin\java.exe') @FallbackArgs
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $SmokeOutput)) {
      throw 'Bundled Windows Java runtime failed the MPP parser smoke test.'
    }
  }
} finally {
  Pop-Location
}
Write-Host "Windows MPP parser prepared at $Output"
