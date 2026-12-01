# StudyDrop Phase 6 — Backup & Recovery (Milestone 1)

## Goal

Create an independent, read-only backup on the owner's Windows computer without
changing the live StudyDrop website, Supabase database, or Vercel deployment.

## Why this design uses a local backup runner

The current StudyDrop project uses the Supabase Free plan. Supabase's current
plan documentation says automatic database backups are not included on Free;
manual exports are required. Supabase database backups also do not contain the
actual file bytes stored through the Storage API.

For that reason, this milestone uses the Supabase CLI on the owner's own PC:
- Export the public PostgreSQL schema.
- Export the public PostgreSQL data.
- Download all objects from the private documents Storage bucket.
- Copy the repository's Supabase SQL setup/migration files into the backup.
- Generate a manifest containing file sizes and SHA-256 hashes.

Official references:
- https://supabase.com/docs/guides/platform/backups
- https://supabase.com/kb/faqs/platform/free-plan-backups
- https://supabase.com/docs/reference/cli/introduction
- https://supabase.com/docs/reference/cli/supabase-storage-cp

## Important limitations

This is a backup export, not a full Supabase project clone:
- Supabase-managed Auth users, password hashes and sessions are not exported.
- Storage service metadata/configuration and project settings are not exported.
- API keys, secrets, Edge Functions and Vercel settings are not exported.
- The SQL dump targets the app's public schema; Supabase-managed schemas are excluded by the CLI.
- Restore must be reviewed and tested on a separate Supabase project before considering any production recovery.

The existing SQL migration files are copied as recovery references. They should
not be blindly re-run against a live database because some contain owner setup
and policy changes.

## One-time setup (Windows)

1. Install the project-local Supabase CLI from the repository root with npm install supabase --save-dev, then verify it with npx supabase --version.
2. Sign in with npx supabase login using the account that has access to the StudyDrop project.
3. Initialize the local Supabase CLI configuration once with npx supabase init (this creates supabase/config.toml; it does not apply SQL to the hosted database).
4. Link this local repository to the exact StudyDrop project with npx supabase link --project-ref jouthywtnbfnyrabveus. If prompted, enter the database password locally. Confirm the project reference shown by the CLI.
5. Run .\scripts\save-db-password.ps1 and enter the Supabase database password (not the Supabase dashboard password).
6. The password is stored as a Windows DPAPI-protected credential for the current Windows user under %APPDATA%\StudyDropBackup. Do not copy it to GitHub or another computer.

## Run a backup

From the repository root in PowerShell, after completing the one-time initialization and link steps:

    .\scripts\backup.ps1

The runner invokes the project-local CLI through npx. Database dumps target the explicit project reference; Storage download uses the locally linked project. Do not run the backup until the linked reference is confirmed as jouthywtnbfnyrabveus.

To choose another project reference or backup location:

    .\scripts\backup.ps1 -ProjectRef "YOUR_PROJECT_REF" -BackupRoot "D:\Private-StudyDrop-Backups"

The default output location is:

    %USERPROFILE%\Documents\StudyDrop-Backups

The script is read-only with respect to Supabase: it runs database dumps and
Storage downloads only. It does not restore, update, delete, or modify production
records or Storage objects. A failed run leaves a FAILED.txt marker; that
folder must not be treated as a valid backup.

## Scheduling

First complete and inspect at least one successful manual backup. Then use
Windows Task Scheduler to run the same PowerShell command daily under the same
Windows user account that saved the DPAPI credential. Do not configure the task
to run as a different account or on another PC, because that account cannot
decrypt the saved credential.

Suggested action:

    Program: powershell.exe
    Arguments: -NoProfile -ExecutionPolicy Bypass -File "C:\PATH\TO\StudyDrop\scripts\backup.ps1"

Choose a time when the PC is on and connected to the internet. Task Scheduler
does not run while the PC is powered off unless the task is configured to run
when available; missed runs should be checked in Task Scheduler history.

## Data protection

Backups contain private user documents and database data:
- Never commit backup folders, SQL data dumps, or credentials to GitHub.
- Keep the backup folder on a Windows account-protected disk.
- Enable BitLocker/device encryption where available, especially for laptops.
- For an off-site copy, use an encrypted destination and test that it can be read.
- Keep more than one independent copy if the data is important.
- Check the manifest hashes and periodically test recovery.

The script intentionally does not automatically delete old backups. Retention
and cleanup will be designed separately so a cleanup mistake cannot silently
erase the only recovery copy.

## Restore policy (not automated in this milestone)

No production restore button is provided yet. Before a restore workflow is
built, a separate test project must be used to verify:
1. Schema and data SQL compatibility.
2. Storage object paths and file integrity.
3. RLS policies, triggers and admin permissions.
4. Document metadata-to-file consistency.
5. Authentication handling (users may need to register again in a new project).

Never restore an old dump directly over the live project without a verified
recovery plan and an explicit owner approval.


## Verify backup integrity

After a successful run, execute the verification script with the exact backup
folder path:

    .\scripts\verify-backup.ps1 -BackupPath "C:\Users\YOUR_USER\Documents\StudyDrop-Backups\StudyDrop-YYYYMMDD-HHMMSS"

The verifier checks that every file recorded in manifest.json exists and that
its size and SHA-256 hash still match.

## Credential handling note

The database password is encrypted at rest for the current Windows user using
DPAPI. The CLI receives the password as a command-line argument while a dump is
running. Use this only on a trusted, account-protected PC; avoid shared machines
and do not enable verbose process-command logging.
