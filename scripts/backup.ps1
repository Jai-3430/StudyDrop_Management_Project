param(
    [string]$ProjectRef = "jouthywtnbfnyrabveus",
    [string]$BackupRoot = (Join-Path $env:USERPROFILE "Documents\StudyDrop-Backups")
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$credentialPath = Join-Path $env:APPDATA "StudyDropBackup\db-password.xml"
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
    throw "Supabase project is not initialized. Run 'npx supabase init' and then 'npx supabase link --project-ref $ProjectRef' from the repository root."
}
if (-not (Test-Path -LiteralPath $credentialPath)) {
    throw "Database password is not configured. Run scripts\save-db-password.ps1 first."
}

$credential = Import-Clixml -LiteralPath $credentialPath
$dbPassword = $credential.GetNetworkCredential().Password
if ([string]::IsNullOrWhiteSpace($dbPassword)) {
    throw "The saved database password is empty. Re-run scripts\save-db-password.ps1."
}

New-Item -ItemType Directory -Path $storageDir -Force | Out-Null
New-Item -ItemType Directory -Path $migrationsDir -Force | Out-Null

try {
    Write-Host "Starting read-only StudyDrop backup for project $ProjectRef" -ForegroundColor Cyan

    $schemaFile = Join-Path $backupDir "public-schema.sql"
    $dataFile = Join-Path $backupDir "public-data.sql"

    # The schema dump and data dump are separate so restore can be reviewed
    # before any SQL is applied. Supabase-managed auth/storage schemas are
    # intentionally excluded by the Supabase CLI.
    # Use --remote=<ref> so the exact project is selected, not a default project.
    Invoke-CheckedCommand -Command "npx" -Arguments @(
        "supabase", "db", "dump", "--remote=$ProjectRef", "--schema", "public",
        "--file", $schemaFile, "--password", $dbPassword
    )
    Invoke-CheckedCommand -Command "npx" -Arguments @(
        "supabase", "db", "dump", "--remote=$ProjectRef", "--schema", "public",
        "--data-only", "--file", $dataFile, "--password", $dbPassword
    )

    # Storage copy currently targets the linked project. The preflight check
    # and setup instructions ensure this repository is linked to ProjectRef.
    Invoke-CheckedCommand -Command "npx" -Arguments @(
        "supabase", "storage", "cp", "ss:///documents/", $storageDir,
        "--recursive", "--experimental", "--linked"
    )

    # Preserve the SQL setup/migration scripts needed to rebuild the app schema.
    Get-ChildItem -LiteralPath $repoRoot -Filter "supabase*.sql" -File |
        Copy-Item -Destination $migrationsDir -Force

    $fileEntries = @(
        Get-ChildItem -LiteralPath $backupDir -File -Recurse |
            Where-Object { $_.Name -ne "manifest.json" } |
            ForEach-Object {
                [PSCustomObject]@{
                    path = $_.FullName.Substring($backupDir.Length).TrimStart('\')
                    bytes = $_.Length
                    sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
                }
            }
    )

    $manifest = [ordered]@{
        product = "StudyDrop"
        createdAtUtc = (Get-Date).ToUniversalTime().ToString("o")
        projectRef = $ProjectRef
        backupType = "read-only-logical-export"
        included = @(
            "public PostgreSQL schema",
            "public PostgreSQL table data",
            "documents Storage bucket object files",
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
    $dbPassword = $null
    $credential = $null
}
