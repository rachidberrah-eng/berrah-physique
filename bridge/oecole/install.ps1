# Berrah School - install the oEcole3 -> Supabase bridge on the school PC
#   powershell -ExecutionPolicy Bypass -File install.ps1
# 1) creates bridge.config.json with a new secret token
# 2) prints the SQL line to register that token in Supabase
# 3) creates the scheduled task "BerrahOecoleBridge" (every 2 minutes, hidden)
param([int]$EveryMinutes = 2)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfgPath = Join-Path $here 'bridge.config.json'

if (-not (Test-Path $cfgPath)) {
  $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
  $b = New-Object byte[] 32; $rng.GetBytes($b)
  $token = ($b | ForEach-Object { $_.ToString('x2') }) -join ''
  $cfg = [ordered]@{
    supabaseUrl = 'https://exouvznkkgptvgqanawf.supabase.co'
    supabaseKey = 'sb_publishable_IdnTKrLy_ldau3GYfDyqCw_gKE9s-vi'
    bridgeToken = $token
    oecoleDir   = 'D:\OptimIT\LOGICIEL\oEcole3'
    sqlServer   = ''      # empty = read from oEcole network.ini (.\CORE3)
    sqlDatabase = ''      # empty = read from oEcole network.ini (OECOLE + year, e.g. OECOLE2027)
    sqlUser     = ''      # empty = Windows authentication
    sqlPassword = ''
    windowDays  = 60
  }
  ($cfg | ConvertTo-Json) | Set-Content -Path $cfgPath -Encoding UTF8
  Write-Host "bridge.config.json created." -ForegroundColor Green
} else {
  $token = (Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json).bridgeToken
  Write-Host "bridge.config.json already exists (token kept)." -ForegroundColor Yellow
}

$sha = [System.Security.Cryptography.SHA256]::Create()
$hash = ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($token)) | ForEach-Object { $_.ToString('x2') }) -join ''
$sqlLine = "insert into public.school_bridge_tokens(token_hash, label) values ('$hash', 'school-pc') on conflict do nothing;"
Set-Content -Path (Join-Path $here 'register-token.sql') -Value $sqlLine -Encoding UTF8
Write-Host ""
Write-Host "Run this line ONCE in Supabase > SQL Editor (also saved in register-token.sql):" -ForegroundColor Cyan
Write-Host $sqlLine
Write-Host ""

# hidden launcher (no console window every 2 minutes)
$vbs = Join-Path $here 'run-hidden.vbs'
$ps1 = Join-Path $here 'oecole-bridge.ps1'
@"
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -File ""$ps1""", 0, True
"@ | Set-Content -Path $vbs -Encoding ASCII

# scheduled task: every N minutes, indefinitely, also on battery (the old one never ran: 'do not start on battery')
$action   = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$vbs`""
$trigger  = New-ScheduledTaskTrigger -Once -At (Get-Date).Date.AddMinutes([math]::Ceiling((Get-Date).TimeOfDay.TotalMinutes) + 1) `
            -RepetitionInterval (New-TimeSpan -Minutes $EveryMinutes)
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
            -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName 'BerrahOecoleBridge' -Action $action -Trigger $trigger -Settings $settings `
            -Principal $principal -Force | Out-Null
Write-Host "Scheduled task BerrahOecoleBridge: every $EveryMinutes minutes." -ForegroundColor Green
Write-Host "Test now:  powershell -ExecutionPolicy Bypass -File `"$ps1`" -Inspect"
