param(
    [Parameter(Mandatory = $true)]
    [string]$BackupPath
)

$ErrorActionPreference = "Stop"
$resolvedBackupPath = (Resolve-Path -LiteralPath $BackupPath).Path
$manifestPath = Join-Path $resolvedBackupPath "manifest.json"
$failedMarker = Join-Path $resolvedBackupPath "FAILED.txt"

if (Test-Path -LiteralPath $failedMarker) {
    throw "This backup contains FAILED.txt and is not a valid completed backup."
}
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "manifest.json was not found. This folder is not a verified StudyDrop backup."
}

$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace([string]$manifest.projectRef) -or
    [string]$manifest.projectRef -ne [string]$manifest.linkedProjectRef) {
    throw "Project identity check failed: manifest projectRef and linkedProjectRef are missing or different."
}
if (-not $manifest.files -or @($manifest.files).Count -eq 0) {
    throw "Manifest contains no file inventory. This backup cannot be verified."
}

$problems = [System.Collections.Generic.List[string]]::new()
$rootPrefix = $resolvedBackupPath.TrimEnd('\') + [IO.Path]::DirectorySeparatorChar

foreach ($required in @($manifest.requiredFiles)) {
    if ([string]::IsNullOrWhiteSpace([string]$required)) {
        $problems.Add("Manifest contains an empty required-file entry.")
        continue
    }
    $requiredPath = Join-Path $resolvedBackupPath ([string]$required)
    if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) {
        $problems.Add("Required file missing: $required")
    }
}

foreach ($entry in $manifest.files) {
    $relativePath = [string]$entry.path
    if ([string]::IsNullOrWhiteSpace($relativePath) -or
        [IO.Path]::IsPathRooted($relativePath) -or
        $relativePath -match '(^|[\\/])\.\.([\\/]|$)') {
        $problems.Add("Unsafe manifest path rejected: $relativePath")
        continue
    }

    $filePath = [IO.Path]::GetFullPath((Join-Path $resolvedBackupPath $relativePath))
    if (-not $filePath.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        $problems.Add("Manifest path escapes backup folder: $relativePath")
        continue
    }
    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        $problems.Add("Missing: $relativePath")
        continue
    }

    $file = Get-Item -LiteralPath $filePath
    if ($file.Length -ne [int64]$entry.bytes) {
        $problems.Add("Size mismatch: $relativePath")
        continue
    }

    $actualHash = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256).Hash
    if ($actualHash -ne [string]$entry.sha256) {
        $problems.Add("SHA-256 mismatch: $relativePath")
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
