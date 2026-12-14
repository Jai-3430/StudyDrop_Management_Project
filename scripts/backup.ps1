param(
    [string]$ProjectRef = "jouthywtnbfnyrabveus",
    [string]$BackupRoot = (Join-Path $env:USERPROFILE "Documents\StudyDrop-Backups")
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$credentialPath = Join-Path $env:APPDATA "StudyDropBackup\db-password.xml"
$projectRefFile = Join-Path $repoRoot "supabase\.temp\project-ref"
$timestamp = (Get-Date).ToUniversalTime().ToString("yyyyMMdd-HHmmss")
$backupDir = Join-Path $BackupRoot "StudyDrop-$timestamp"
$storageDir = Join-Path $backupDir "storage"
$migrationsDir = Join-Path $backupDir "migration-sql"

function Invoke-CheckedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command failed with exit code $LASTEXITCODE."
    }
}

if ([string]::IsNullOrWhiteSpace($ProjectRef)) {
    throw "ProjectRef is required."
}
if (-not (Get-Command npx -ErrorAction SilentlyContinue)) {
    throw "npx was not found. Install Node.js and npm first."
}
if (-not (Test-Path -LiteralPath (Join-Path $repoRoot "supabase\config.toml"))) {
    throw "Supabase project is not initialized. Run 'npx supabase init' from the repository root."
}
if (-not (Test-Path -LiteralPath $projectRefFile)) {
    throw "This repository is not linked to a Supabase project. Run 'npx supabase link --project-ref $ProjectRef' from the repository root."
}

$linkedProjectRef = (Get-Content -LiteralPath $projectRefFile -Raw).Trim()
if ($linkedProjectRef -ne $ProjectRef) {
    throw "Safety stop: this repository is linked to '$linkedProjectRef', but the requested backup project is '$ProjectRef'. Re-link deliberately before retrying."
}
if (-not (Test-Path -LiteralPath $credentialPath)) {
    throw "Database password is not configured. Run scripts\save-db-password.ps1 first."
}

$credential = Import-Clixml -LiteralPath $credentialPath
$dbPassword = $credential.GetNetworkCredential().Password
if ([string]::IsNullOrWhiteSpace($dbPassword)) {
    throw "The saved database password is empty. Re-run scripts\save-db-password.ps1."
}

$previousSupabaseDbPassword = $env:SUPABASE_DB_PASSWORD
New-Item -ItemType Directory -Path $storageDir -Force | Out-Null
New-Item -ItemType Directory -Path $migrationsDir -Force | Out-Null

try {
    Write-Host "Starting read-only StudyDrop backup for verified project $ProjectRef" -ForegroundColor Cyan

    $schemaFile = Join-Path $backupDir "public-schema.sql"
    $dataFile = Join-Path $backupDir "public-data.sql"

    # The Supabase CLI reads this environment variable for hosted database
    # authentication. Avoid putting the password in process arguments/history.
    $env:SUPABASE_DB_PASSWORD = $dbPassword

    # Pin every remote operation to the requested project ref. This avoids an
    # unrelated SUPABASE_PROJECT_ID or changed link selecting another project.
    Invoke-CheckedCommand -Command "npx" -Arguments @(
        "supabase", "db", "dump", "--remote=$ProjectRef", "--schema", "public",
        "--file", $schemaFile
    )
    Invoke-CheckedCommand -Command "npx" -Arguments @(
        "supabase", "db", "dump", "--remote=$ProjectRef", "--schema", "public",
        "--data-only", "--file", $dataFile
    )
    Invoke-CheckedCommand -Command "npx" -Arguments @(
        "supabase", "storage", "cp", "ss:///documents/", $storageDir,
        "--recursive", "--experimental", "--remote=$ProjectRef"
    )

    Get-ChildItem -LiteralPath $repoRoot -Filter "supabase*.sql" -File |
        Copy-Item -Destination $migrationsDir -Force

    $migrationFiles = @(Get-ChildItem -LiteralPath $migrationsDir -Filter "*.sql" -File)
    if ($migrationFiles.Count -eq 0) {
        throw "No Supabase SQL setup/migration files were found; refusing to label this as a complete backup."
    }
    foreach ($requiredFile in @($schemaFile, $dataFile)) {
        if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
            throw "Required database dump was not created: $requiredFile"
        }
    }

    $fileEntries = @(
        Get-ChildItem -LiteralPath $backupDir -File -Recurse |
            Where-Object { $_.Name -ne "manifest.json" -and $_.Name -ne "FAILED.txt" } |
            ForEach-Object {
                [PSCustomObject]@{
                    path = $_.FullName.Substring($backupDir.Length).TrimStart('\')
                    bytes = $_.Length
                    sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
                }
            }
    )

    if ($fileEntries.Count -lt 3) {
        throw "Backup is incomplete: expected database dumps and migration SQL files."
    }

    $manifest = [ordered]@{
        product = "StudyDrop"
        createdAtUtc = (Get-Date).ToUniversalTime().ToString("o")
        projectRef = $ProjectRef
        linkedProjectRef = $linkedProjectRef
        backupType = "read-only-logical-export"
        requiredFiles = @("public-schema.sql", "public-data.sql")
        included = @(
            "public PostgreSQL schema",
            "public PostgreSQL table data",
            "documents Storage bucket object files (empty bucket is valid)",
            "repository Supabase SQL setup/migration scripts"
        )
        notIncluded = @(
            "Supabase Auth users/passwords/sessions (managed auth schema)",
            "Supabase Storage service metadata/configuration",
            "project settings, API keys, secrets and Edge Functions"
        )
        files = $fileEntries
        restoreWarning = "Review and test restoration on a separate Supabase project first. This script never restores or deletes production data."
    }

    $manifest | ConvertTo-Json -Depth 8 |
        Set-Content -LiteralPath (Join-Path $backupDir "manifest.json") -Encoding UTF8

    Write-Host ""
    Write-Host "Backup completed successfully." -ForegroundColor Green
    Write-Host "Location: $backupDir" -ForegroundColor Green
    Write-Host "Files recorded in manifest: $($fileEntries.Count)"
    Write-Host "Keep this backup private. It contains user documents and database data." -ForegroundColor Yellow
}
catch {
    $failureText = @(
        "Backup did not complete successfully."
        "Time UTC: $((Get-Date).ToUniversalTime().ToString('o'))"
        "Error: $($_.Exception.Message)"
        "Partial files may exist in this folder. Do not treat it as a valid backup."
    ) -join [Environment]::NewLine
    $failureText | Set-Content -LiteralPath (Join-Path $backupDir "FAILED.txt") -Encoding UTF8
    throw
}
finally {
    $env:SUPABASE_DB_PASSWORD = $previousSupabaseDbPassword
    $dbPassword = $null
    $credential = $null
}
