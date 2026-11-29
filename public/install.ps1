# Installs the redvars CLI on Windows, from PowerShell:
#
#   irm https://redvars.com/install.ps1 | iex
#   & ([scriptblock]::Create((irm https://redvars.com/install.ps1))) preview    # or a version, such as 0.10.0
#
# The CLI is an npm package, run by Node 26 or later, which this needs with its npm. It reads the
# version and the package's SHA-256 from the store (v1/cli/<stable|preview|version>.txt on
# https://store.redvars.com), downloads the package from the store's releases
# (https://store.redvars.com/releases), checks the digest, and gives the file to "npm install -g".
# The package carries its dependencies, so npm reads no registry. Run it again to upgrade;
# "npm uninstall -g @redvars/cli" removes the CLI.
#
# PLATFORM_STORE_URL and PLATFORM_RELEASES_URL point it at a mirror of the store and its releases.

param(
  [Parameter(Position = 0)]
  [string]$Target = "stable"
)

# A script block, so nothing is left defined in the session that ran `iex`, and no `exit`, which
# would close it.
& {
  param([string]$Target)
  $ErrorActionPreference = "Stop"
  $ProgressPreference = "SilentlyContinue"
  $VersionPattern = '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$'
  $NodeMajor = 26

  function Fail([string]$Message) { throw "install.ps1: $Message" }

  function Get-Text([string]$Url) {
    $content = (Invoke-WebRequest -UseBasicParsing -Uri $Url).Content
    if ($content -is [byte[]]) { return [Text.Encoding]::UTF8.GetString($content) }
    return $content
  }

  $work = $null
  try {
    if ($Target -ne "stable" -and $Target -ne "preview" -and $Target -notmatch $VersionPattern) {
      Fail "the version is stable, preview or a version such as 0.10.0, not `"$Target`""
    }
    $store = if ($env:PLATFORM_STORE_URL) { $env:PLATFORM_STORE_URL } else { "https://store.redvars.com" }
    $releases = if ($env:PLATFORM_RELEASES_URL) { $env:PLATFORM_RELEASES_URL } else { "https://store.redvars.com/releases" }
    # Windows PowerShell 5.1 may offer only TLS 1.0, which today's servers refuse.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    # npm is npm.cmd here: a script policy that blocks npm.ps1 does not block it.
    $node = Get-Command node.exe -ErrorAction SilentlyContinue
    $npm = Get-Command npm.cmd -ErrorAction SilentlyContinue
    if (-not $node -or -not $npm) {
      Fail "redvars runs on Node $NodeMajor or later, with its npm; install it from https://nodejs.org, open a new terminal and run this again"
    }
    $nodeVersion = (& $node.Source --version).TrimStart("v")
    if ([int]($nodeVersion -split "\.")[0] -lt $NodeMajor) {
      Fail "redvars runs on Node $NodeMajor or later; this is Node $nodeVersion ($($node.Source)). Install a newer one from https://nodejs.org and run this again"
    }

    $index = try { Get-Text "$store/v1/cli/$Target.txt" } catch { $null }
    if (-not $index) {
      if ($Target -eq "stable") {
        Fail "the store has no stable release of the CLI yet; for the newest preview: & ([scriptblock]::Create((irm https://redvars.com/install.ps1))) preview"
      }
      Fail "the store has no CLI release `"$Target`" ($store/v1/cli/$Target.txt)"
    }
    $lines = @($index -split "`r?`n" | Where-Object { $_ })
    $version = $lines[0]
    if ($version -notmatch $VersionPattern) { Fail "the store's list for $Target is not one this installer reads" }
    # The package runs wherever Node does, so the store lists it for any system.
    $entry = $lines | Select-Object -Skip 1 | ForEach-Object { , ($_ -split " ") } | Where-Object { $_[0] -eq "any-any" } | Select-Object -First 1
    if (-not $entry) {
      Fail "redvars $version is not an npm package; versions before 0.10.0 were executables, which this installer no longer installs"
    }
    $digest, $file = $entry[1], $entry[2]
    if ($digest -notmatch '^[0-9a-f]{64}$' -or $file -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\.tgz$') {
      Fail "the store's list for $Target is not one this installer reads"
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) "redvars-install-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $work | Out-Null
    $package = Join-Path $work ($file -split "/")[1]
    Write-Host "Downloading redvars $version"
    try { Invoke-WebRequest -UseBasicParsing -Uri "$releases/$file" -OutFile $package }
    catch { Fail "could not download $releases/$file ($($_.Exception.Message))" }
    # The digest is the download's, so npm unpacks nothing unchecked.
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $package).Hash.ToLowerInvariant()
    if ($actual -ne $digest) { Fail "the download's SHA-256 is $actual, not $digest as the store lists it; nothing was installed" }

    $prefix = (& $npm.Source prefix -g | Select-Object -Last 1).Trim()
    # npm writes its notices to stderr, which must not stop this script.
    $ErrorActionPreference = "Continue"
    & $npm.Source install -g $package
    $installed = $LASTEXITCODE -eq 0
    $ErrorActionPreference = "Stop"
    if (-not $installed) { Fail "npm could not install redvars $version into $prefix; nothing was installed. If that folder needs it, run this from an elevated terminal" }
    Write-Host "Installed redvars $version in $prefix"

    # The executable an earlier installer put on the Path, which would run instead of this one.
    foreach ($old in @((Join-Path $env:USERPROFILE ".local\bin\redvars.exe"), (Join-Path $env:ProgramFiles "redvars\redvars.exe"))) {
      if (Test-Path -LiteralPath $old) {
        try {
          Remove-Item -LiteralPath $old -Force
          Write-Host "Removed the redvars executable an earlier installer put at $old"
        } catch {
          Write-Host "An earlier redvars executable is at $old; delete it so that it does not run instead: del `"$old`""
        }
      }
    }

    if (($env:Path -split ";") | Where-Object { $_.TrimEnd("\") -ieq $prefix.TrimEnd("\") }) {
      Write-Host "Run: redvars --help"
    } else {
      Write-Host "$prefix, where npm puts commands, is not on your Path. Add it, then run: redvars --help"
    }
  } catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    # install.cmd exits with it.
    $global:LASTEXITCODE = 1
  } finally {
    if ($work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
  }
} $Target
