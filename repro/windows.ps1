# Run by your normal account (userA). A second local standard account (userB) only has to exist:
# the script starts the client as userB itself and asks for its password once. userB runs nothing
# but bare.exe out of C:\repro, so it needs no Node, Git or build tools, only read access to
# C:\repro (the default for a new folder under C:\). Needs Node 22, Git and the Visual Studio C++
# build tools for userA: this script installs and compiles everything fresh.
#
#   powershell -ExecutionPolicy Bypass -File C:\repro\bare-pipe-repros\repro\windows.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
$barePipe = if ($env:BARE_PIPE) { $env:BARE_PIPE } else { Join-Path (Split-Path -Parent $here) 'bare-pipe' }
$evidence = Join-Path $here "evidence\windows-$env:PROCESSOR_ARCHITECTURE.txt"
Set-Location $here
Remove-Item $evidence -ErrorAction SilentlyContinue
# UTF-8, not Tee-Object: Windows PowerShell writes that as UTF-16.
function Log($line) { Write-Output $line; Add-Content -Path $evidence -Value $line -Encoding UTF8 }


# Always installed and built here: folders copied from another OS carry that OS's binaries.
Remove-Item -Recurse -Force node_modules, package-lock.json -ErrorAction SilentlyContinue
npm i --silent --no-save bare-runtime@1.33.4 bare-fs bare-pipe@4.3.1 | Out-Null
$bare = (Get-ChildItem -Recurse node_modules -Filter bare.exe | Where-Object { $_.FullName -like '*bare-runtime-win32-*' } | Select-Object -First 1).FullName
if (-not $bare) { throw 'bare.exe not found under node_modules\bare-runtime-win32-*' }

# The fix is used as a ready-made Windows binary when fix-prebuild\win32-x64\bare-pipe.bare sits next
# to this repo's README (the win32-x64 artifact of the fork's Prebuild workflow). Otherwise it is
# compiled here, which needs the Windows SDK ("Desktop development with C++" in Visual Studio).
$shipped = Join-Path $here 'fix-prebuild\win32-x64'
if (Test-Path $shipped) {
  New-Item -ItemType Directory -Force (Join-Path $barePipe 'prebuilds') | Out-Null
  Copy-Item -Recurse -Force $shipped (Join-Path $barePipe 'prebuilds')
}
function WinPrebuild { Get-ChildItem -Recurse (Join-Path $barePipe 'prebuilds') -Filter bare-pipe.bare -ErrorAction SilentlyContinue | Where-Object { $_.FullName -like '*win32-*' } }
Push-Location $barePipe
Remove-Item -Recurse -Force node_modules -ErrorAction SilentlyContinue
npm i --silent --omit=dev | Out-Null
if (-not (WinPrebuild)) {
  Remove-Item -Recurse -Force build, prebuilds -ErrorAction SilentlyContinue
  npm i --silent | Out-Null
  npm i --silent --no-save bare-make | Out-Null
  npx bare-make generate; npx bare-make build; npx bare-make install
}
Pop-Location
if (-not (WinPrebuild)) { throw 'no win32 build of the fix: see the comment above WinPrebuild' }
Log "fix binary: $((WinPrebuild | Select-Object -First 1).FullName)"

$other = Get-Credential -Message 'The second local account (userB), e.g. bare'
$otherName = ($other.UserName -split '\\')[-1]

# userB runs its programs from these folders, so it needs to read them; a folder moved here from a
# user profile keeps that profile's owner-only permissions. S-1-5-32-545 is the local Users group,
# named by SID so the grants work in any display language.
icacls (Split-Path -Parent $here) /grant '*S-1-5-32-545:RX' /Q | Out-Null
foreach ($dir in @($here, $barePipe)) { icacls $dir /grant '*S-1-5-32-545:(OI)(CI)RX' /T /Q | Out-Null }

# Started through .NET rather than Start-Process: Windows PowerShell's Start-Process -Credential
# fails with "Access is denied" once -Wait or a hidden window is asked for, and this also hands back
# the output directly. Returns the process's stdout lines.
function AsOther($file, $arguments) {
  $si = New-Object System.Diagnostics.ProcessStartInfo $file, $arguments
  $si.UserName = $otherName
  $si.Domain = $env:COMPUTERNAME
  $si.Password = $other.Password
  $si.UseShellExecute = $false
  $si.RedirectStandardOutput = $true
  $si.LoadUserProfile = $true
  $si.WorkingDirectory = $here
  $p = [System.Diagnostics.Process]::Start($si)
  $out = $p.StandardOutput.ReadToEnd()
  $p.WaitForExit()
  return ($out -split "`r?`n" | Where-Object { $_ })
}

try {
  $version = AsOther $bare '--version'
} catch {
  throw "cannot start $bare as ${otherName}: $($_.Exception.Message)"
}
if (-not ($version -match '^v\d')) {
  throw "$otherName ran $bare but it printed no version (got: $version)"
}

$release = Join-Path $here 'node_modules\bare-pipe'

function Client($label, $pipe, $module, $asOther) {
  $script = Join-Path $here 'repro\client.js'
  Log "-- $label connects:"
  if ($asOther) {
    AsOther $bare "`"$script`" `"$pipe`" `"$module`"" | ForEach-Object { Log $_ }
  } else {
    $out = New-TemporaryFile
    Start-Process -FilePath $bare -ArgumentList @($script, $pipe, $module) -RedirectStandardOutput $out -Wait -NoNewWindow -WorkingDirectory $here
    Get-Content $out | ForEach-Object { Log $_ }
    Remove-Item $out
  }
}

function Run($label, $module, $mode, $attempts = 1) {
  $pipe = "\\.\pipe\repro-$(Get-Random)"
  $out = New-TemporaryFile
  Log ''
  Log "=== $label (server mode $mode)"
  $server = Start-Process -FilePath $bare -ArgumentList @((Join-Path $here 'repro\server.js'), $pipe, $mode, $module, 30000) -RedirectStandardOutput $out -PassThru -NoNewWindow -WorkingDirectory $here
  Start-Sleep -Milliseconds 500
  # More attempts than libuv's four pending instances, so later instances are covered as well.
  for ($i = 1; $i -le $attempts; $i++) { Client "userB (attempt $i)" $pipe $module $true }
  # libuv's client asks for read plus FILE_WRITE_ATTRIBUTES even when it falls back to read-only, so
  # the attempts above cannot tell whether a plain read-only open gets in. cmd's `type` opens the
  # pipe with GENERIC_READ only, which is what any program can do.
  Log '-- userB opens it read-only (cmd type):'
  AsOther 'cmd.exe' "/d /c type `"$pipe`" 2>&1" | ForEach-Object { Log $_ }
  Client "userA ($env:USERNAME)" $pipe $module $false
  $server.WaitForExit()
  Get-Content $out | ForEach-Object { Log $_ }
  Remove-Item $out
}

Log "$((Get-CimInstance Win32_OperatingSystem).Caption) build $([Environment]::OSVersion.Version), $env:PROCESSOR_ARCHITECTURE"
Log "bare $(& $bare --version)"
Log "userA SID $(([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value)"
Log 'release = bare-pipe@4.3.1 (npm)'
Log "fix     = $(git -C $barePipe log -1 --format='%h %s')"

Run 'release' $release 'plain'
Run 'release, ownerOnly asked for' $release 'owner-only'
Run 'fix' $barePipe 'plain'
Run 'fix, ownerOnly' $barePipe 'owner-only' 6
Log ''
Log 'Manual: run repro\client.js once from an elevated prompt against a fix server, and once from a'
Log 'second machine as \\<host>\pipe\repro-..., and record both outcomes here.'
