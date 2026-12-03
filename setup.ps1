param(
  [switch]$DryRun,
  [switch]$Offline,
  [switch]$Reconfigure,
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$Paths
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Get-EnvValue([string]$Name) {
  if (Test-Path .env) {
    $line = Get-Content .env | Where-Object { $_.StartsWith("$Name=") } | Select-Object -Last 1
    if ($line) { return $line.Substring($Name.Length + 1) }
  }
  return ''
}

function Resolve-CodePath([string]$Path) {
  if (-not [IO.Path]::IsPathRooted($Path)) {
    $Path = Join-Path (Get-Location).Path $Path
  }
  $resolved = [IO.Path]::GetFullPath($Path)
  if (-not (Test-Path -LiteralPath $resolved -PathType Container)) {
    throw "No such directory: $resolved"
  }
  return $resolved.TrimEnd('\')
}

$containerRoot = '/mcr-root'

function To-ContainerPath([string]$Path, [string]$HostRoot) {
  $normalizedRoot = $HostRoot.TrimEnd('\', '/')
  $comparison = [StringComparison]::OrdinalIgnoreCase
  if ($Path.Equals($normalizedRoot, $comparison)) { return $containerRoot }
  $prefix = $normalizedRoot + '\'
  if (-not $Path.StartsWith($prefix, $comparison)) {
    throw "$Path is outside MCR_ROOT ($HostRoot)"
  }
  $relative = $Path.Substring($prefix.Length)
  return "$containerRoot/" + ($relative -replace '\\', '/')
}

function Get-CommonParent([string[]]$Paths) {
  $candidate = Split-Path $Paths[0] -Parent
  while ($candidate -and @($Paths | Where-Object {
    $_ -ne $candidate -and -not $_.StartsWith($candidate.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
  }).Count) {
    $parent = Split-Path $candidate -Parent
    if ($parent -eq $candidate) { return $candidate }
    $candidate = $parent
  }
  return $candidate
}

function Find-Repositories([string]$Directory, [int]$Depth = 0) {
  if (Test-Path -LiteralPath (Join-Path $Directory '.git')) {
    $Directory
    return
  }
  if ($Depth -ge 3) { return }
  Get-ChildItem -LiteralPath $Directory -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne '.git' -and $_.Name -notin @('node_modules', 'vendor', 'bin', 'obj', 'target', 'dist', 'build') } |
    ForEach-Object { Find-Repositories $_.FullName ($Depth + 1) }
}

function Read-Answer([string]$Prompt, [string]$Default) {
  $answer = Read-Host $Prompt
  if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
  return $answer
}

$repos = @()
foreach ($path in ($Paths | Where-Object { $_ })) {
  $repos += Resolve-CodePath $path
}

if (-not (Test-Path .env)) { New-Item -ItemType File .env | Out-Null }
$root = if ($env:MCR_ROOT) { $env:MCR_ROOT } else { Get-EnvValue 'MCR_ROOT' }
$rootConfigured = -not [string]::IsNullOrEmpty($root)
if (-not $root -and $repos.Count) { $root = Get-CommonParent $repos }
if (-not $root) {
  $sourceRoot = Join-Path $env:USERPROFILE 'Source'
  $root = if (Test-Path $sourceRoot) { $sourceRoot } else { Split-Path $PSScriptRoot -Parent }
}
$port = if ($env:MCR_PORT) { $env:MCR_PORT } else { Get-EnvValue 'MCR_PORT' }
$scan = Get-EnvValue 'MCR_SCAN'
$skip = Get-EnvValue 'MCR_SKIP_PROFILES'

Remove-Item Env:COMPOSE_PROFILES, Env:MCR_PROFILES, Env:MCR_JEV -ErrorAction SilentlyContinue
$interactive = ((-not [Console]::IsInputRedirected) -and -not $env:CI) -or $env:MCR_SETUP_INTERACTIVE -eq '1'
$asking = $interactive -and $repos.Count -eq 0 -and ($Reconfigure -or [string]::IsNullOrEmpty($scan) -and -not (Select-String -Quiet -Path .env -Pattern '^MCR_SCAN='))

if ($asking) {
  Write-Host "First-time setup. The answers go to .env; .\setup.ps1 -Reconfigure asks again."
  $root = Read-Answer "Where is your code? Everything you review must be under it. [$root]" $root
  $root = Resolve-CodePath $root
  $available = @(Find-Repositories $root | Sort-Object)
  $scan = ''
  if ($available.Count) {
    for ($i = 0; $i -lt $available.Count; $i++) {
      $display = [IO.Path]::GetRelativePath($root, $available[$i])
      Write-Host ('  {0,2}) {1}' -f ($i + 1), $display)
    }
    $picks = Read-Answer 'Numbers separated by spaces, or Enter for all' ''
    $selected = @()
    foreach ($pick in ($picks -split '\s+')) {
      if (-not $pick) { continue }
      $number = 0
      if (-not [int]::TryParse($pick, [ref]$number) -or $number -lt 1 -or $number -gt $available.Count) {
        Write-Host "  skipped '$pick': not in the list"
        continue
      }
      $selected += $available[$number - 1]
    }
    $scan = $selected -join ';'
  }
} else {
  $root = Resolve-CodePath $root
}
if (-not $rootConfigured -and $repos.Count) {
  Write-Host "Using $root as MCR_ROOT so the selected repos can be mounted."
}

if ($repos.Count -eq 0 -and $scan) {
  $repos = @($scan -split ';')
  if (-not $asking) { Write-Host 'Repos from .env (MCR_SCAN); .\setup.ps1 -Reconfigure to change.' }
} elseif ($repos.Count -gt 0) {
  $scan = $repos -join ';'
}

$env:MCR_ROOT = $root
$env:MCR_HOST_ROOT = $root
$env:MCR_CONTAINER_ROOT = $containerRoot
$env:MCR_NUGET_PACKAGES = '/nuget/packages'
$env:MCR_HOST_NUGET_PACKAGES = Join-Path $env:USERPROFILE '.nuget\packages'
$env:MCR_GOMODCACHE = '/go/pkg/mod'
$env:MCR_HOST_GOMODCACHE = Join-Path $env:USERPROFILE 'go\pkg\mod'
if ($port) { $env:MCR_PORT = $port }

New-Item -ItemType Directory -Force secrets | Out-Null
foreach ($secret in @('llm_api_key', 'typesafe_api_key')) {
  if (-not (Test-Path -LiteralPath "secrets\$secret" -PathType Leaf)) {
    if (Test-Path -LiteralPath "secrets\$secret" -PathType Container) {
      if (@(Get-ChildItem -LiteralPath "secrets\$secret" -Force).Count) {
        throw "secrets\$secret is a non-empty directory"
      }
      Remove-Item -LiteralPath "secrets\$secret"
    }
    New-Item -ItemType File "secrets\$secret" | Out-Null
  }
}

Write-Host 'Building the gateway image...'
& docker compose build -q review-mcp
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$scanTargets = if ($repos.Count) { @($repos | ForEach-Object { To-ContainerPath $_ $root }) } else { @($containerRoot) }
Write-Host ("Scanning {0}..." -f (($scanTargets -join ', ')))
$detected = @(& docker compose run --rm --no-deps -T review-mcp node src/setup.ts $scanTargets)
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$profiles = (($detected | Where-Object { $_ -match '^COMPOSE_PROFILES=' } | Select-Object -Last 1) -replace '^COMPOSE_PROFILES=', '')

if ($asking -and $profiles) {
  $skip = Read-Answer "Found: $profiles. Skip any? jvm and dotnet are the heaviest. Profiles, comma-separated, or Enter to keep all" ''
  $skip = $skip -replace '\s', ''
}

$hasLlmSecret = (Test-Path -LiteralPath 'secrets\llm_api_key' -PathType Leaf) -and
  ((Get-Item -LiteralPath 'secrets\llm_api_key').Length -gt 0)
if ($Offline) {
  Write-Host 'Offline: no LLM reviewers and no Jev; no code leaves the machine.'
} elseif ($hasLlmSecret) {
  $profiles = @($profiles, 'llm') | Where-Object { $_ } | Select-Object -Unique
  $profiles = $profiles -join ','
  Write-Host 'LLM reviewers on.'
} else {
  Write-Host 'No secrets/llm_api_key: the harness model reviews what the analyzers cannot.'
}

if ($skip) {
  $skipped = @($skip -split ',' | Where-Object { $_ })
  $profiles = @($profiles -split ',' | Where-Object { $_ -and $_ -notin $skipped }) -join ','
  Write-Host "Skipping (MCR_SKIP_PROFILES): $skip"
}

$hadScan = Select-String -Quiet -Path .env -Pattern '^MCR_SCAN='
$kept = @(Get-Content .env | Where-Object {
  $_ -notmatch '^(COMPOSE_PROFILES|MCR_PROFILES|MCR_ROOT|MCR_HOST_ROOT|MCR_CONTAINER_ROOT|MCR_JEV|MCR_SCAN|MCR_SKIP_PROFILES|MCR_NUGET_PACKAGES|MCR_HOST_NUGET_PACKAGES|MCR_GOMODCACHE|MCR_HOST_GOMODCACHE)='
})
$kept += "MCR_ROOT=$root"
$kept += "MCR_HOST_ROOT=$root"
$kept += "MCR_CONTAINER_ROOT=$containerRoot"
$kept += "MCR_NUGET_PACKAGES=$($env:MCR_NUGET_PACKAGES)"
$kept += "MCR_HOST_NUGET_PACKAGES=$($env:MCR_HOST_NUGET_PACKAGES)"
$kept += "MCR_GOMODCACHE=$($env:MCR_GOMODCACHE)"
$kept += "MCR_HOST_GOMODCACHE=$($env:MCR_HOST_GOMODCACHE)"
if ($asking -or $scan -or $hadScan) { $kept += "MCR_SCAN=$scan" }
if ($skip) { $kept += "MCR_SKIP_PROFILES=$skip" }
$kept += "COMPOSE_PROFILES=$profiles"
$kept += "MCR_PROFILES=$profiles"
if ($Offline) { $kept += 'MCR_JEV=off' }
$utf8NoBom = New-Object Text.UTF8Encoding $false
[IO.File]::WriteAllLines((Join-Path (Get-Location).Path '.env'), [string[]]$kept, $utf8NoBom)

$env:COMPOSE_PROFILES = $profiles
$env:MCR_PROFILES = $profiles
if ($Offline) { $env:MCR_JEV = 'off' }
Write-Host ("Wrote .env: COMPOSE_PROFILES={0}" -f $(if ($profiles) { $profiles } else { '(core only)' }))
if ($DryRun) { exit 0 }

Write-Host 'Starting analyzers...'
& docker compose up -d --build --remove-orphans
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$healthPort = if ($env:MCR_PORT) { $env:MCR_PORT } else { '7700' }
for ($attempt = 0; $attempt -lt 60; $attempt++) {
  try {
    $health = Invoke-RestMethod "http://127.0.0.1:$healthPort/healthz"
    Write-Host "Ready: http://127.0.0.1:$healthPort/mcp"
    Write-Host "  $($health | ConvertTo-Json -Compress)"
    exit 0
  } catch {
    Start-Sleep -Seconds 1
  }
}
Write-Host "The gateway did not answer on :$healthPort; see: docker compose logs review-mcp"
exit 1
