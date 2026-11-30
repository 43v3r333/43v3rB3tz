<#
  43v3rB3tz nightly database backup (runs on Ethan's PC).

  What it does
  - Dumps the local Docker Postgres (users, fixtures, predictions, models metadata) to
    backups\b3tz-YYYY-MM-DD.dump and keeps the newest 7.
  - Off-site copy: if NEON_BACKUP_URL is set in .env, restores the dump into that Neon
    database (replacing the previous copy), so the data survives if this laptop dies.
  - Log: logs\backup.log

  Setup (once):   powershell -ExecutionPolicy Bypass -File .\backup-db.ps1 -Install
                  -> Task Scheduler "43v3rB3tz backup", every night at 02:30 (runs late if the PC was off).
  Run now:        powershell -ExecutionPolicy Bypass -File .\backup-db.ps1
  Off-site:       add NEON_BACKUP_URL=postgresql://...  (Neon console -> 43v3rBetz -> Connect) to .env
  Restore local:  docker compose cp backups\b3tz-YYYY-MM-DD.dump postgres:/tmp/r.dump
                  docker compose exec postgres pg_restore -U prophitbet -d prophitbet --clean --if-exists /tmp/r.dump
#>
param([switch]$Install)

$ErrorActionPreference = "Continue"   # native tools write progress to stderr; failures are caught via $LASTEXITCODE
$Here      = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir    = Join-Path $Here "logs"
$BackupDir = Join-Path $Here "backups"
$Log       = Join-Path $LogDir "backup.log"
$Keep      = 7
New-Item -ItemType Directory -Force -Path $LogDir, $BackupDir | Out-Null

function Write-Log($msg) { $line = "$(Get-Date -Format s)  $msg"; Add-Content -Path $Log -Value $line; Write-Host $line }

if ($Install) {
  $action   = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-WindowStyle Hidden -ExecutionPolicy Bypass -File `"$($MyInvocation.MyCommand.Path)`"" -WorkingDirectory $Here
  $trigger  = New-ScheduledTaskTrigger -Daily -At 2:30am
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
  Register-ScheduledTask -TaskName "43v3rB3tz backup" -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
  Write-Host "Installed: nightly backup at 02:30 (Task Scheduler > '43v3rB3tz backup'). Running one now..."
  Start-ScheduledTask -TaskName "43v3rB3tz backup"
  exit 0
}

$envFile = Join-Path $Here ".env"
function Read-EnvValue($name) {
  if (-not (Test-Path $envFile)) { return $null }
  $m = Select-String -Path $envFile -Pattern ('^\s*' + $name + '\s*=\s*"?([^"\s]+)"?') | Select-Object -First 1
  if ($m) { return $m.Matches[0].Groups[1].Value } else { return $null }
}

Set-Location $Here
try {
  docker info *> $null
  if ($LASTEXITCODE -ne 0) { throw "Docker is not running" }

  $name = "b3tz-$(Get-Date -Format yyyy-MM-dd).dump"
  $file = Join-Path $BackupDir $name

  # Dump inside the container, then copy out (avoids PowerShell re-encoding binary output).
  docker compose exec -T postgres pg_dump -U prophitbet -d prophitbet -Fc -f /tmp/b3tz.dump
  if ($LASTEXITCODE -ne 0) { throw "pg_dump failed (exit $LASTEXITCODE)" }
  docker compose cp postgres:/tmp/b3tz.dump $file | Out-Null
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $file)) { throw "copying the dump out of the container failed" }
  docker compose exec -T postgres rm -f /tmp/b3tz.dump | Out-Null
  $mb = [math]::Round((Get-Item $file).Length / 1MB, 1)
  Write-Log "Local backup OK: $name ($mb MB)"

  # Keep the newest $Keep dumps.
  Get-ChildItem $BackupDir -Filter "b3tz-*.dump" | Sort-Object Name -Descending | Select-Object -Skip $Keep | ForEach-Object {
    Remove-Item $_.FullName -Force; Write-Log "Removed old backup $($_.Name)"
  }

  # Off-site copy into Neon (same Postgres 16 tools as the local database).
  $neon = Read-EnvValue "NEON_BACKUP_URL"
  if ($neon) {
    $env:NEON_BACKUP_URL = $neon   # passed by name, so the URL never appears on a command line
    docker run --rm -e NEON_BACKUP_URL -v "${BackupDir}:/b:ro" postgres:16-alpine `
      sh -c "pg_restore --clean --if-exists --no-owner --no-privileges -d `"`$NEON_BACKUP_URL`" /b/$name"
    $code = $LASTEXITCODE
    Remove-Item Env:\NEON_BACKUP_URL
    if ($code -eq 0) { Write-Log "Off-site copy OK: restored into Neon" }
    else { Write-Log "WARNING: Neon restore finished with exit $code (often harmless 'does not exist' notices; check if it repeats)" }
  } else {
    Write-Log "Off-site copy skipped: add NEON_BACKUP_URL to .env"
  }
} catch {
  Write-Log "ERROR: $($_.Exception.Message)"
  exit 1
}
