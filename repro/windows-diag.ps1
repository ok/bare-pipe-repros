# Finds out how this machine lets one account start a process as another. Run as your normal
# account from a desktop session; it asks for the second account's password once and prints a
# report to paste back.
#
#   powershell -ExecutionPolicy Bypass -File C:\repro\bare-pipe-repros\repro\windows-diag.ps1
$ErrorActionPreference = 'Continue'
$name = Read-Host 'Second account name (without .\)'
$cred = Get-Credential -UserName ".\$name" -Message 'Password of the second account'
$tmp = Join-Path (Split-Path -Parent $PSScriptRoot) 'tmp'
New-Item -ItemType Directory -Force $tmp | Out-Null
icacls $tmp /grant '*S-1-5-32-545:(OI)(CI)M' /Q | Out-Null

function Section($title) { ''; "=== $title" }

Section 'this session'
"user: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
"elevated: $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
"session name: $env:SESSIONNAME"
"PowerShell: $($PSVersionTable.PSVersion)"

Section 'Secondary Logon service'
Get-Service seclogon | Format-List Status, StartType | Out-String

Section "account $name"
net user $name 2>&1 | Select-String 'Account active|Password required|Password expires|User may change|Logon hours|Workstations|Local Group|Password last set'

Section 'A: Start-Process -Credential (no -Wait, no hidden window)'
try {
  $p = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', "whoami > `"$tmp\a.txt`"" -Credential $cred -WorkingDirectory $env:SystemRoot -PassThru
  $p.WaitForExit(15000) | Out-Null
  "started, exit $($p.ExitCode); whoami: $(Get-Content "$tmp\a.txt" -ErrorAction SilentlyContinue)"
} catch { "FAILED: $($_.Exception.GetType().Name): $($_.Exception.Message) (native $($_.Exception.InnerException.NativeErrorCode))" }

Section 'B: .NET Process.Start with credentials'
try {
  $si = New-Object System.Diagnostics.ProcessStartInfo 'cmd.exe', '/c whoami'
  $si.UserName = $name
  $si.Domain = $env:COMPUTERNAME
  $si.Password = $cred.Password
  $si.UseShellExecute = $false
  $si.RedirectStandardOutput = $true
  $si.LoadUserProfile = $true
  $si.WorkingDirectory = $env:SystemRoot
  $p = [System.Diagnostics.Process]::Start($si)
  $out = $p.StandardOutput.ReadToEnd()
  $p.WaitForExit()
  "started, exit $($p.ExitCode); whoami: $($out.Trim())"
} catch { "FAILED: $($_.Exception.GetType().Name): $($_.Exception.Message) (native $($_.Exception.InnerException.NativeErrorCode))" }

Section 'C: runas (type the password when asked)'
runas /user:"$env:COMPUTERNAME\$name" "cmd /c whoami > `"$tmp\c.txt`""
Start-Sleep -Seconds 3
"whoami: $(Get-Content "$tmp\c.txt" -ErrorAction SilentlyContinue)"
