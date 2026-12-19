# An owner-only server drops a client that connects as soon as it starts. Counts how often, for the
# released bare-pipe, the released bare-pipe with a client that waits first, and a build of the fix.
# With -Trace it also runs a build that prints the times the server compares (apply
# windows-fast-client-trace.patch to bare-pipe 4.4.2 and build it).
#
# Server and clients run as the same user in the same session. Needs Node and the Visual Studio C++
# build tools; run from a developer PowerShell so that cl is found.
#
#   powershell -ExecutionPolicy Bypass -File repro\windows-fast-client.ps1 -Fix C:\repro\bare-pipe-fix [-Trace C:\repro\bare-pipe-trace]
param([Parameter(Mandatory)][string]$Fix, [string]$Trace, [int]$Runs = 200)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
$evidence = Join-Path $here "evidence\windows-fast-client-$env:PROCESSOR_ARCHITECTURE.txt"
$work = Join-Path $here 'fast-client-work'
New-Item -ItemType Directory -Force $work | Out-Null
Set-Location $work
Remove-Item $evidence -ErrorAction SilentlyContinue
function Log($line) { Write-Output $line; Add-Content -Path $evidence -Value $line -Encoding UTF8 }

if (-not (Test-Path package.json)) { npm init -y | Out-Null }
npm i --silent --no-save bare-runtime bare-pipe@4.4.2 | Out-Null
$bare = (Get-ChildItem -Recurse node_modules -Filter bare.exe | Where-Object { $_.FullName -like '*bare-runtime-win32-*' } | Select-Object -First 1).FullName
$released = Join-Path $work 'node_modules\bare-pipe'
$client = Join-Path $work 'windows-fast-client.exe'
cl /nologo /O2 "/Fe$client" "/Fo$work\" (Join-Path $here 'repro\windows-fast-client.c') | Out-Null
if (-not (Test-Path $client)) { throw 'the client did not build: run from a developer PowerShell' }
$server = Join-Path $here 'repro\windows-fast-client-server.js'

function Case($label, $module, $waitMs, $count, $showTimes) {
  $pipe = "\\.\pipe\repro-$(Get-Random)"
  $out = Join-Path $work 'server-out.txt'; $err = Join-Path $work 'server-err.txt'
  if ($showTimes) { $env:BARE_PIPE_ACL_TRACE = '1' } else { Remove-Item Env:BARE_PIPE_ACL_TRACE -ErrorAction SilentlyContinue }
  $process = Start-Process -FilePath $bare -ArgumentList "`"$server`" `"$pipe`" `"$module`" 600000" -RedirectStandardOutput $out -RedirectStandardError $err -NoNewWindow -PassThru
  Start-Sleep -Seconds 2
  $served = 0; $dropped = 0
  for ($i = 0; $i -lt $count; $i++) {
    if ($waitMs -gt 0) { $result = & $client $pipe $waitMs } else { $result = & $client $pipe }
    if ($result -like 'served*') { $served++ } else { $dropped++ }
    Start-Sleep -Milliseconds (Get-Random -Minimum 20 -Maximum 90)
  }
  Stop-Process -Id $process.Id -Force
  Log "$label`: served $served, dropped $dropped of $count"
  if ($showTimes) { Get-Content $err | ForEach-Object { Log "  $_" } }
}

Log "$((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version), bare-runtime $((Get-Content node_modules\bare-runtime\package.json | ConvertFrom-Json).version)"
Case 'bare-pipe 4.4.2, client connects at once' $released 0 $Runs $false
Case 'bare-pipe 4.4.2, client waits 100 ms first' $released 100 40 $false
if ($Trace) { Case 'bare-pipe 4.4.2 printing the times (100 ns units), client connects at once' $Trace 0 20 $true }
Case 'fix, client connects at once' $Fix 0 $Runs $false
