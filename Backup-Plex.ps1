# ----------------------------------------------------------
# Plex Media Server Backup Script (FINAL + LOGGING + UX)
# ----------------------------------------------------------

# ----------------------------------------------------------
# GUI SETUP (NEW)
# ----------------------------------------------------------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$result = [System.Windows.Forms.MessageBox]::Show(
    "Shut down PC after backup is complete?",
    "Plex Backup",
    [System.Windows.Forms.MessageBoxButtons]::YesNo,
    [System.Windows.Forms.MessageBoxIcon]::Question
)

$ShutdownAfter = ($result -eq [System.Windows.Forms.DialogResult]::Yes)

# ----------------------------------------------------------
# LOGGING SETUP
# ----------------------------------------------------------
$LogFile = "H:\My Drive\Backups\Plex media server\backup_log.txt"

function Log($msg, $color="White") {
    $time = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$time] $msg"

    Write-Host $line -ForegroundColor $color
    Add-Content -Path $LogFile -Value $line
}

function Section($title) {
    Log ""
    Log "======================================" "Cyan"
    Log "$title" "Cyan"
    Log "======================================" "Cyan"
}

Log "Starting Plex Media Server backup..." "Green"

# ----------------------------------------------------------
# CONFIG
# ----------------------------------------------------------
$Source        = "F:\Plex Media Server data\Plex Media Server"
$ArchiveRam    = "R:\Plex Media Server.zip"
$ArchiveDest   = "H:\My Drive\Backups\Plex media server"
$DbBackupDest  = "H:\My Drive\Backups\Plex media server\Script DB backup"

$SevenZip      = "C:\Program Files\7-Zip\7z.exe"
$PlexSqlite    = "C:\Program Files\Plex Media Server\Plex SQLite.exe"
$PlexExe       = "C:\Program Files\Plex Media Server\Plex Media Server.exe"

$DbSource = Join-Path $Source "Plug-in Support\Databases"

# ----------------------------------------------------------
# PRE-FLIGHT
# ----------------------------------------------------------
Section "PRE-FLIGHT CHECKS"

foreach ($Path in @($SevenZip, $PlexSqlite, $Source)) {
    if (!(Test-Path $Path)) {
        Log "ERROR: Missing required path: $Path" "Red"
        exit 1
    }
}

foreach ($Folder in @($ArchiveDest, $DbBackupDest)) {
    if (!(Test-Path $Folder)) {
        Log "Creating folder: $Folder"
        New-Item -ItemType Directory -Path $Folder | Out-Null
    }
}

Log "All checks passed" "Green"

# ----------------------------------------------------------
# STOP PLEX
# ----------------------------------------------------------
Section "STOPPING PLEX"

Log "Stopping Plex processes..."
Get-Process "Plex*" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep 3
Log "Plex stopped" "Green"

# ----------------------------------------------------------
# MAIN BACKUP
# ----------------------------------------------------------
try {

    # ======================================================
    # DATABASE BACKUP
    # ======================================================
    Section "DATABASE BACKUP"

    $Date        = Get-Date -Format "yyyy-MM-dd"
    $TempDb      = Join-Path $env:TEMP "plex_db_temp"
    $DbZipRam    = "R:\plex_db_$Date.zip"
    $DbZipFinal  = Join-Path $DbBackupDest "plex_db_$Date.zip"

    if (Test-Path $TempDb) { Remove-Item $TempDb -Recurse -Force }
    if (Test-Path $DbZipRam) { Remove-Item $DbZipRam -Force }

    New-Item -ItemType Directory -Path $TempDb | Out-Null

    Log "Copying database files..."
    Copy-Item "$DbSource\*.db*" -Destination $TempDb -Force

    $DbFiles = Get-ChildItem $TempDb
    Log "Copied $($DbFiles.Count) DB files"

    Log "Running integrity check..."
    $MainDb = Join-Path $TempDb "com.plexapp.plugins.library.db"

    if (!(Test-Path $MainDb)) {
        throw "Main Plex DB not found"
    }

    $Result = (& "$PlexSqlite" "$MainDb" "PRAGMA integrity_check;").Trim()

    if ($Result -ne "ok") {
        throw "Integrity check failed: $Result"
    }

    Log "Integrity OK" "Green"

    Log "Compressing database (live output below)..."
    & "$SevenZip" a -tzip "`"$DbZipRam`"" "`"$TempDb\*`"" -mx=9

    if (!(Test-Path $DbZipRam)) {
        throw "DB zip failed"
    }

    Move-Item $DbZipRam $DbZipFinal -Force
    Remove-Item $TempDb -Recurse -Force

    Log "DB backup complete: $DbZipFinal" "Green"

    Log "Cleaning old DB backups (keep 3)..."
    Get-ChildItem $DbBackupDest -Filter "plex_db_*.zip" |
    Sort-Object LastWriteTime -Descending |
    Select-Object -Skip 3 |
    ForEach-Object {
        Log "Deleting $($_.Name)" "DarkGray"
        Remove-Item $_.FullName -Force
    }

    # ======================================================
    # FULL BACKUP
    # ======================================================
    Section "FULL BACKUP"

    if (Test-Path $ArchiveRam) { Remove-Item $ArchiveRam -Force }

    Log "Compressing full Plex data (this may take a while)..."
    & "$SevenZip" a -tzip "`"$ArchiveRam`"" "`"$Source`"" -mx=9 -xr!Cache -xr!Media

    if (!(Test-Path $ArchiveRam)) {
        throw "Full backup failed"
    }

    $FinalArchive = Join-Path $ArchiveDest "Plex Media Server.zip"
    Move-Item $ArchiveRam $FinalArchive -Force

    Log "Full backup complete" "Green"

    # ======================================================
    # REGISTRY
    # ======================================================
    Section "REGISTRY BACKUP"

    $RegFile = Join-Path $ArchiveDest "Plex_Registry_Backup.reg"

    reg.exe export "HKEY_CURRENT_USER\Software\Plex, Inc.\Plex Media Server" "`"$RegFile`"" /y | Out-Null

    Log "Registry backup complete" "Green"

}
catch {
    Section "ERROR"
    Log "BACKUP FAILED: $($_.Exception.Message)" "Red"
}
finally {
    # ------------------------------------------------------
    # ALWAYS RESTART PLEX
    # ------------------------------------------------------
    Section "RESTARTING PLEX"

    Start-Process $PlexExe
    Log "Plex restarted" "Green"

    Log ""
    Log "Backup script finished" "Cyan"

    # ------------------------------------------------------
    # OPTIONAL SHUTDOWN (NEW)
    # ------------------------------------------------------
    if ($ShutdownAfter) {
        Log "Shutdown requested. Shutting down in 15 seconds..." "Yellow"
        Start-Sleep 15
        Stop-Computer -Force
    }
    else {
        Log "Shutdown skipped" "DarkGray"
        Pause
    }
}
