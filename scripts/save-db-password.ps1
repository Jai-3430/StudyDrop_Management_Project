$ErrorActionPreference = "Stop"

# Export-Clixml encrypts SecureString credentials with Windows DPAPI for the
# current Windows user. The file cannot normally be decrypted by another user
# or on another PC.
$credentialPath = Join-Path $env:APPDATA "StudyDropBackup\db-password.xml"
$credentialDir = Split-Path -Parent $credentialPath
New-Item -ItemType Directory -Path $credentialDir -Force | Out-Null

Write-Host "Enter the Supabase database password (not your Supabase account password)." -ForegroundColor Cyan
$credential = Get-Credential -UserName "postgres" -Message "StudyDrop Supabase database password"
if (-not $credential) {
    throw "No credential supplied. Nothing was saved."
}

$credential | Export-Clixml -LiteralPath $credentialPath
Write-Host "Database password saved for this Windows user at:" -ForegroundColor Green
Write-Host $credentialPath
Write-Host "Do not upload this file to GitHub or share it." -ForegroundColor Yellow
