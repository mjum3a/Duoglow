$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

function Check-Exit($description) {
    if ($LASTEXITCODE -ne 0) { throw "$description failed (exit $LASTEXITCODE)." }
}
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    throw "Install Git for Windows from https://git-scm.com/download/win first, then reopen PowerShell."
}
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    throw "Install GitHub CLI from https://cli.github.com first, then reopen PowerShell."
}
gh auth status
if ($LASTEXITCODE -ne 0) {
    gh auth login --hostname github.com --git-protocol https --web
    Check-Exit "GitHub login"
}
gh auth setup-git
Check-Exit "GitHub setup"
gh auth refresh -h github.com -s workflow
Check-Exit "Workflow permission"
if (Test-Path ".git") {
    throw "This folder already contains a Git repository. Use a freshly extracted copy or run the workflow from the existing repository."
}
$repoName = "DuoGlow-" + (Get-Date -Format "yyyyMMdd-HHmmss")
Write-Host "This creates a new PRIVATE GitHub repository named $repoName and starts a macOS build."
if ((Read-Host "Proceed? Type YES") -ne "YES") { return }
git init -b main
Check-Exit "Initialize repository"
git add .
Check-Exit "Stage files"
git -c user.name="DuoGlow Builder" -c user.email="duoglow@users.noreply.github.com" commit -m "Initial DuoGlow keyboard"
Check-Exit "Commit files"
gh repo create $repoName --private --source . --remote origin --push
Check-Exit "Create and upload repository"
Write-Host "Waiting for GitHub's automatic build..."
$run = $null
for ($i=0; $i -lt 48; $i++) {
    Start-Sleep -Seconds 5
    $run = gh run list --workflow build.yml --branch main --limit 1 --json databaseId | ConvertFrom-Json | Select-Object -First 1
    if ($run) { break }
}
if (-not $run) { throw "Build did not appear yet. Open your repository's Actions tab to start or inspect it." }
gh run watch $run.databaseId --exit-status
Check-Exit "iOS build"
gh run download $run.databaseId --name DuoGlow-unsigned-IPA --dir "$PSScriptRoot\IPA"
Check-Exit "Download IPA"
Write-Host "Finished: $PSScriptRoot\IPA\DuoGlow-unsigned.ipa"
