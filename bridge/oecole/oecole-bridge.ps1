# Berrah School - oEcole3 -> Supabase receipts bridge
# READ-ONLY on the oEcole database: it only runs SELECT queries, never writes to oEcole.
#
#   powershell -ExecutionPolicy Bypass -File oecole-bridge.ps1 -Inspect   # show DB, columns, last receipts (no upload)
#   powershell -ExecutionPolicy Bypass -File oecole-bridge.ps1 -Export    # write receipts.csv (no upload)
#   powershell -ExecutionPolicy Bypass -File oecole-bridge.ps1            # sync once (used by the scheduled task)
param([switch]$Inspect, [switch]$Export, [int]$Days = 0)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfgPath = Join-Path $here 'bridge.config.json'
$logDir = Join-Path $here 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$logFile = Join-Path $logDir ('bridge-' + (Get-Date -Format 'yyyy-MM') + '.log')
function Log($msg) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $msg
  Add-Content -Path $logFile -Value $line -Encoding UTF8
  if ($Inspect -or $Export -or [Environment]::UserInteractive) { Write-Host $line }
}

# one run at a time
$mutex = New-Object System.Threading.Mutex($false, 'Local\BerrahOecoleBridge')
if (-not $mutex.WaitOne(0)) { exit 0 }

try {
  if (Test-Path $cfgPath) { $cfg = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json }
  elseif ($Inspect -or $Export) { $cfg = New-Object psobject }   # read-only modes work before install
  else { throw "bridge.config.json missing: run install.ps1 first" }

  # --- where is the oEcole database? (read from oEcole's own network.ini, follows the school year) ---
  $oDir = if ($cfg.oecoleDir) { $cfg.oecoleDir } else { 'D:\OptimIT\LOGICIEL\oEcole3' }
  $ini = @{}
  $iniPath = Join-Path $oDir 'network.ini'
  if (Test-Path $iniPath) {
    foreach ($l in Get-Content $iniPath) { if ($l -match '^\s*([^=]+)=(.*)$') { $ini[$matches[1].Trim().ToUpper()] = $matches[2].Trim() } }
  }
  $server = if ($cfg.sqlServer) { $cfg.sqlServer } else {
    $s = if ($ini['SERVER']) { $ini['SERVER'] } else { '.' }
    if ($ini['INSTANCE']) { "$s\$($ini['INSTANCE'])" } else { $s }
  }
  $database = if ($cfg.sqlDatabase) { $cfg.sqlDatabase } else { "$($ini['DB'])$($ini['EXO'])" }
  if (-not $database) { throw "cannot find the oEcole database name (network.ini)" }

  $cs = "Server=$server;Database=$database;Connect Timeout=15;Application Name=BerrahBridge;ApplicationIntent=ReadOnly;"
  if ($cfg.sqlUser) { $cs += "User ID=$($cfg.sqlUser);Password=$($cfg.sqlPassword);" } else { $cs += 'Integrated Security=SSPI;' }

  $conn = New-Object System.Data.SqlClient.SqlConnection $cs
  $conn.Open()
  function Query($sql, $params) {
    $cmd = $conn.CreateCommand(); $cmd.CommandText = $sql; $cmd.CommandTimeout = 60
    if ($params) { foreach ($k in $params.Keys) { [void]$cmd.Parameters.AddWithValue($k, $params[$k]) } }
    $da = New-Object System.Data.SqlClient.SqlDataAdapter $cmd
    $dt = New-Object System.Data.DataTable
    [void]$da.Fill($dt)
    return ,$dt
  }

  # --- discover the payments table and its columns (no assumption on the exact schema) ---
  $tbl = (Query "select top 1 TABLE_NAME from INFORMATION_SCHEMA.TABLES where TABLE_NAME in ('PaiementStudent','PaiementStudents') order by len(TABLE_NAME)" $null).Rows
  if ($tbl.Count -eq 0) { throw "table PaiementStudent not found in $database" }
  $T = $tbl[0].TABLE_NAME
  $cols = @{}
  foreach ($r in (Query "select COLUMN_NAME from INFORMATION_SCHEMA.COLUMNS where TABLE_NAME=@t" @{ '@t' = $T }).Rows) { $cols[$r.COLUMN_NAME.ToLower()] = $r.COLUMN_NAME }
  function Has($c) { return $cols.ContainsKey($c.ToLower()) }
  foreach ($need in 'Id','Date','Montant','Reference') { if (-not (Has $need)) { throw "column $need not found in $T (columns: $($cols.Values -join ', '))" } }

  $joins = ''
  $nameExpr = if (Has 'FullName') { 'p.FullName' } else { $joins += ' left join Student s on s.Id = p.STU_ID'; "ltrim(rtrim(isnull(s.Nom,'') + ' ' + isnull(s.Prenom,'')))" }
  if (Has 'FullGroupe') { $grpExpr = 'p.FullGroupe' }
  else {
    $parts = @()
    if (Has 'ROT_ID') { $joins += ' left join Rotation r on r.Id = p.ROT_ID'; $parts += 'r.Nom' }
    if (Has 'GRP_ID') { $joins += ' left join Groupe g on g.Id = p.GRP_ID'; $parts += 'g.Nom' }
    $grpExpr = if ($parts.Count) { 'coalesce(' + ($parts -join ',') + ')' } else { 'null' }
  }
  $rotExpr = if (Has 'RotationNumber') { 'p.RotationNumber' } else { 'null' }
  $typeExpr = if (Has 'Type') { 'p.[Type]' } else { 'null' }
  $stuExpr = if (Has 'STU_ID') { 'p.STU_ID' } elseif (Has 'Student_Id') { 'p.Student_Id' } else { 'null' }
  $codeExpr = if (Has 'Code') { 'p.Code' } else { 'null' }

  # --- phone numbers of the student and of his parent (Student table), for automatic opening ---
  $phoneSel = ''; $stuPhoneCols = @(); $parPhoneCols = @()
  if ($stuExpr -ne 'null') {
    try {
      $sCols = (Query "select COLUMN_NAME from INFORMATION_SCHEMA.COLUMNS where TABLE_NAME='Student' and (COLUMN_NAME like '%tel%' or COLUMN_NAME like '%phone%' or COLUMN_NAME like '%mobile%' or COLUMN_NAME like '%portable%' or COLUMN_NAME like '%gsm%')" $null).Rows
      foreach ($c in $sCols) {
        $n = [string]$c.COLUMN_NAME
        if ($n -match '(?i)pere|mere|parent|tuteur|tutor|father|mother|resp|urgence') { $parPhoneCols += $n } else { $stuPhoneCols += $n }
      }
      if ($stuPhoneCols.Count -or $parPhoneCols.Count) {
        if ($joins -notmatch 'join Student sp') { $joins += " left join Student sp on sp.Id = $stuExpr" }
        $i = 0
        foreach ($n in $stuPhoneCols) { $phoneSel += ", cast(sp.[$n] as nvarchar(60)) SPH$i"; $i++ }
        $i = 0
        foreach ($n in $parPhoneCols) { $phoneSel += ", cast(sp.[$n] as nvarchar(60)) PPH$i"; $i++ }
      }
    } catch { Log "phone columns not read: $($_.Exception.Message)" }
  }

  $windowDays = if ($Days -gt 0) { $Days } elseif ($cfg.windowDays) { [int]$cfg.windowDays } else { 60 }
  $from = (Get-Date).Date.AddDays(-$windowDays)
  # whole school year (from 1 September): students who paid several months at the start of the year stay known
  $today = (Get-Date).Date
  $yearStart = if ($today.Month -ge 8) { Get-Date -Year $today.Year -Month 9 -Day 1 } else { Get-Date -Year ($today.Year - 1) -Month 9 -Day 1 }
  if ($Days -le 0 -and $yearStart.Date -lt $from) { $from = $yearStart.Date }
  $sql = "select p.Id, p.[Date], ltrim(rtrim(p.Reference)) Reference, $nameExpr FullName, $grpExpr FullGroupe, p.Montant, $rotExpr RotationNumber, $typeExpr [Type], $stuExpr StuId, $codeExpr StuCode$phoneSel
          from [$T] p $joins
          where p.Reference is not null and ltrim(rtrim(p.Reference)) <> '' and p.[Date] >= @from
          order by p.Id"
  $rows = (Query $sql @{ '@from' = $from }).Rows

  # --- late-payment list (same source as oEcole's report "Retard paiement") ---
  $arrRows = $null; $arrErr = $null
  try {
    $arrRows = (Query "select STU_ID, Code, FullName, FullGroupe, [Type], Mois, RotationNumber, Tarif, Retard
                       from NMRetardStudentView where STU_ID is not null and isnull(Tarif,0) <> 0
                       order by FullGroupe, FullName" $null).Rows
  } catch { $arrErr = $_.Exception.Message }

  # --- students of the physics groups (oEcole's group lists), so the door knows students without a receipt ---
  $stuRows = $null; $stuErr = $null; $stuSrc = $null
  try {
    $srcs = (Query "select o.TABLE_NAME from INFORMATION_SCHEMA.TABLES o
                    where o.TABLE_NAME not like '%Retard%' and o.TABLE_NAME not like '%Paiement%' and o.TABLE_NAME not like '%Pointage%'
                      and exists(select 1 from INFORMATION_SCHEMA.COLUMNS c where c.TABLE_NAME=o.TABLE_NAME and c.COLUMN_NAME='Code')
                      and exists(select 1 from INFORMATION_SCHEMA.COLUMNS c where c.TABLE_NAME=o.TABLE_NAME and c.COLUMN_NAME='FullName')
                      and exists(select 1 from INFORMATION_SCHEMA.COLUMNS c where c.TABLE_NAME=o.TABLE_NAME and c.COLUMN_NAME in ('FullGroupe','FullGroupes'))
                    order by case when o.TABLE_NAME like '%Groupe%' then 0 else 1 end, len(o.TABLE_NAME)" $null).Rows
    $best = 0
    foreach ($s in $srcs) {
      $nm = [string]$s.TABLE_NAME
      try {
        $hasId = (Query "select count(*) n from INFORMATION_SCHEMA.COLUMNS where TABLE_NAME=@t and COLUMN_NAME='STU_ID'" @{ '@t' = $nm }).Rows[0].n
        $idSel = if ($hasId -gt 0) { 'STU_ID' } else { 'null' }
        # the group column is FullGroupe in some views and FullGroupes in others (e.g. NMStudentRotationView)
        $hasG1 = (Query "select count(*) n from INFORMATION_SCHEMA.COLUMNS where TABLE_NAME=@t and COLUMN_NAME='FullGroupe'" @{ '@t' = $nm }).Rows[0].n
        $gCol = if ($hasG1 -gt 0) { 'FullGroupe' } else { 'FullGroupes' }
        $r = (Query "select distinct $idSel STU_ID, Code, FullName, ltrim(rtrim($gCol)) FullGroupe from [$nm]
                     where Code is not null and $gCol like N'%physique%'" $null).Rows
        if ($r.Count -gt $best) { $best = $r.Count; $stuRows = $r; $stuSrc = $nm }
      } catch { }
    }
    if (-not $stuRows) { $stuErr = 'no oEcole table/view with Code, FullName, FullGroupe(s) found' }
  } catch { $stuErr = $_.Exception.Message }

  if ($Inspect) {
    $o = New-Object System.Collections.Generic.List[string]
    $o.Add("SQL Server : $server"); $o.Add("Database   : $database"); $o.Add("Table      : $T")
    $o.Add("Columns    : $($cols.Values -join ', ')")
    $o.Add("Student phone columns: $($stuPhoneCols -join ', ')  | parent phone columns: $($parPhoneCols -join ', ')")
    $o.Add("Receipts since $($from.ToString('yyyy-MM-dd')) : $($rows.Count)")
    $o.Add(($rows | Select-Object -Last 15 Id, @{n='Date';e={([datetime]$_.Date).ToString('yyyy-MM-dd')}}, Reference, FullName, FullGroupe, Montant, RotationNumber, Type | Format-Table -AutoSize | Out-String -Width 250))
    $o.Add("Group students source: $stuSrc ($(if ($stuRows) { $stuRows.Count } else { 0 }) rows) $stuErr")
    $o.Add("Distinct groups (fill school_group_map if names differ from the platform):")
    $rows | ForEach-Object { $_.FullGroupe } | Sort-Object -Unique | ForEach-Object { $o.Add("  - $_") }
    $o.Add("")
    if ($arrErr) { $o.Add("LATE-PAYMENT LIST ERROR: $arrErr") }
    else {
      $o.Add("Late-payment list (NMRetardStudentView): $($arrRows.Count) rows, $(@($arrRows | ForEach-Object { $_.STU_ID } | Sort-Object -Unique).Count) students")
      $o.Add(($arrRows | Select-Object STU_ID, Code, FullName, FullGroupe, Type, Mois, RotationNumber, Tarif, Retard | Format-Table -AutoSize | Out-String -Width 250))
    }
    $o | Set-Content -Path (Join-Path $here 'inspect.txt') -Encoding UTF8
    $o | ForEach-Object { Write-Host $_ }
    return
  }
  if ($Export) {
    $out = Join-Path $here 'receipts.csv'
    $rows | Select-Object Id, @{n='Date';e={([datetime]$_.Date).ToString('yyyy-MM-dd')}}, Reference, FullName, FullGroupe, Montant, RotationNumber, Type |
      Export-Csv -Path $out -NoTypeInformation -Encoding UTF8
    Log "exported $($rows.Count) receipts to $out"
    return
  }

  # --- upload: the whole window each time (idempotent upsert; missing ones = deleted in oEcole) ---
  $payload = New-Object System.Collections.ArrayList
  foreach ($r in $rows) {
    [void]$payload.Add([ordered]@{
      receipt_no      = [string]$r.Reference
      student_name    = if ($r.FullName -is [DBNull]) { $null } else { [string]$r.FullName }
      group_name      = if ($r.FullGroupe -is [DBNull]) { $null } else { [string]$r.FullGroupe }
      amount          = [math]::Round([double]$r.Montant)
      paid_on         = ([datetime]$r.Date).ToString('yyyy-MM-dd')
      rotation_number = if ($r.RotationNumber -is [DBNull]) { $null } else { [int]$r.RotationNumber }
      source_id       = [long]$r.Id
      student_id      = if ($r.StuId -is [DBNull]) { $null } else { [long]$r.StuId }
      student_code    = if ($r.StuCode -is [DBNull]) { $null } else { [string]$r.StuCode }
      student_phones  = @(for ($k = 0; $k -lt $stuPhoneCols.Count; $k++) { $v = $r["SPH$k"]; if (-not ($v -is [DBNull]) -and "$v".Trim()) { "$v".Trim() } })
      parent_phones   = @(for ($k = 0; $k -lt $parPhoneCols.Count; $k++) { $v = $r["PPH$k"]; if (-not ($v -is [DBNull]) -and "$v".Trim()) { "$v".Trim() } })
    })
  }
  $headers = @{ apikey = $cfg.supabaseKey }
  $base = $cfg.supabaseUrl.TrimEnd('/') + '/rest/v1/rpc/'
  # late-payment list first, so the approval below uses fresh data (if it fails, nothing is auto-approved)
  if ($arrErr) { Log "ERROR late-payment list: $arrErr" }
  else {
    $arrPayload = New-Object System.Collections.ArrayList
    foreach ($a in $arrRows) {
      [void]$arrPayload.Add([ordered]@{
        stu_id          = [long]$a.STU_ID
        code            = if ($a.Code -is [DBNull]) { $null } else { [string]$a.Code }
        full_name       = if ($a.FullName -is [DBNull]) { $null } else { [string]$a.FullName }
        groupe          = if ($a.FullGroupe -is [DBNull]) { $null } else { [string]$a.FullGroupe }
        type            = if ($a.Type -is [DBNull]) { $null } else { [string]$a.Type }
        mois            = if ($a.Mois -is [DBNull]) { $null } else { [string]$a.Mois }
        rotation_number = if ($a.RotationNumber -is [DBNull]) { $null } else { [int]$a.RotationNumber }
        amount          = if (-not ($a.Retard -is [DBNull])) { [double]$a.Retard } elseif ($a.Tarif -is [DBNull]) { 0 } else { [double]$a.Tarif }   # Retard = still owed
      })
    }
    $aBody = @{ p_token = $cfg.bridgeToken; p_rows = $arrPayload.ToArray() } | ConvertTo-Json -Depth 5 -Compress
    if ($arrPayload.Count -eq 0) { $aBody = $aBody -replace '"p_rows":(null|\{\})', '"p_rows":[]' }
    try {
      $aRes = Invoke-RestMethod -Method Post -Uri ($base + 'bridge_push_arrears') -Headers $headers `
              -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($aBody)) -TimeoutSec 60
      if (-not $aRes.ok) { Log "ERROR late-payment list refused: $($aRes.error)" }
    } catch { Log ("ERROR late-payment list upload: " + $_.Exception.Message) }
  }

  if ($stuErr) { Log "ERROR group students: $stuErr" }
  elseif ($stuRows) {
    $sPayload = New-Object System.Collections.ArrayList
    foreach ($a in $stuRows) {
      [void]$sPayload.Add([ordered]@{
        stu_id    = if ($a.STU_ID -is [DBNull]) { $null } else { [long]$a.STU_ID }
        code      = [string]$a.Code
        full_name = if ($a.FullName -is [DBNull]) { $null } else { [string]$a.FullName }
        groupe    = if ($a.FullGroupe -is [DBNull]) { $null } else { [string]$a.FullGroupe }
      })
    }
    $sBody = @{ p_token = $cfg.bridgeToken; p_rows = $sPayload.ToArray() } | ConvertTo-Json -Depth 5 -Compress
    try {
      $sRes = Invoke-RestMethod -Method Post -Uri ($base + 'bridge_push_students') -Headers $headers `
              -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($sBody)) -TimeoutSec 60
      if (-not $sRes.ok) { Log "ERROR group students refused: $($sRes.error)" }
    } catch { Log ("ERROR group students upload: " + $_.Exception.Message) }
  }

  $body = @{ p_token = $cfg.bridgeToken; p_rows = $payload.ToArray(); p_window_from = $from.ToString('yyyy-MM-dd') } | ConvertTo-Json -Depth 5 -Compress
  if ($payload.Count -eq 0) { $body = $body -replace '"p_rows":(null|\{\})', '"p_rows":[]' }
  $bytes = [Text.Encoding]::UTF8.GetBytes($body)
  $res = Invoke-RestMethod -Method Post -Uri ($base + 'bridge_push_receipts') `
         -Headers $headers -ContentType 'application/json; charset=utf-8' -Body $bytes -TimeoutSec 60
  if (-not $res.ok) { throw "Supabase refused: $($res.error)" }
  if ($res.upserted -gt 0 -or $res.deleted -gt 0 -or $res.approved -gt 0) {
    Log "sync ok: $($payload.Count) receipts in window, new/changed $($res.upserted), deleted $($res.deleted), auto-approved $($res.approved), opened by phone $($res.opened), late students $($aRes.students)"
  }
}
catch {
  Log ("ERROR: " + $_.Exception.Message)
  if ($Inspect) { ("ERROR: " + $_.Exception.Message) | Set-Content -Path (Join-Path $here 'inspect.txt') -Encoding UTF8 }
  exit 1
}
finally {
  if ($conn) { $conn.Close() }
  $mutex.ReleaseMutex()
}
