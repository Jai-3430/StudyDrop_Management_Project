param(
    [Parameter(Mandatory = $true)]
    [string]$BackupPath
)

$ErrorActionPreference = "Stop"
$manifestPath = Join-Path $BackupPath "manifest.json"
$failedMarker = Join-Path $BackupPath "FAILED.txt"

if (Test-Path -LiteralPath $failedMarker) {
    throw "This backup contains FAILED.txt and is not a valid completed backup."
}
if (-not (Test-Path -LiteralPath $manifestPath)) {
    throw "manifest.json was not found. This folder is not a verified StudyDrop backup."
}

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$problems = [System.Collections.Generic.List[string]]::new()

foreach ($entry in $manifest.files) {
    $filePath = Join-Path $BackupPath $entry.path
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        $problems.Add("Missing: $($entry.path)")
        continue
    }

    $file = Get-Item -LiteralPath $filePath
    if ($file.Length -ne [int64]$entry.bytes) {
        $problems.Add("Size mismatch: $($entry.path)")
        continue
    }

    $actualHash = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256).Hash
    if ($actualHash -ne $entry.sha256) {
        $problems.Add("SHA-256 mismatch: $($entry.path)")
    }
}

if ($problems.Count -gt 0) {
    Write-Host "Backup verification FAILED:" -ForegroundColor Red
    $problems | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
    exit 1
}

Write-Host "Backup integrity verified." -ForegroundColor Green
Write-Host "Project: $($manifest.projectRef)"
Write-Host "Created: $($manifest.createdAtUtc)"
Write-Host "Verified files: $($manifest.files.Count)"
