<#
.SYNOPSIS
Removes TerminalAI. Ollama, its models, Oh My Posh and your profile backups stay.
.EXAMPLE
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/uninstall.ps1 | iex
.NOTES
Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.
#>
param(
    # The installed copy removes the folder it is in.
    [string]$InstallDir = $(if ($PSScriptRoot -and (Test-Path -LiteralPath "$PSScriptRoot\TerminalAI.psd1")) { $PSScriptRoot } else { Join-Path $env:LOCALAPPDATA 'TerminalAI' }),
    [string[]]$ProfilePath,          # default: Windows PowerShell and PowerShell 7
    [string]$SourceUrl = 'https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main',
    [switch]$Force,                  # no questions; keeps what the two switches below do not name
    [switch]$RemoveSettings,
    [switch]$RemoveOhMyPosh          # only what TerminalAI added to the profile, never the program
)

& {
    param($InstallDir, $ProfilePath, $SourceUrl, $Force, $RemoveSettings, $RemoveOhMyPosh, $ScriptRoot)

    Set-StrictMode -Off   # the caller's window may have it on
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    function Write-Done([string]$Text) { Write-Host '  + ' -ForegroundColor Green -NoNewline; Write-Host $Text }
    function Write-Note([string]$Text) { Write-Host '  ! ' -ForegroundColor Yellow -NoNewline; Write-Host $Text }

    function Read-FileList([string]$Folder) {
        # Only parsed, never run, like in install.ps1.
        $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Folder 'TerminalAI.psd1'), [ref]$null, [ref]$null)
        $ast.Find({ $args[0] -is [Management.Automation.Language.HashtableAst] }, $false).SafeGetValue().FileList
    }

    # The helpers and texts come with TerminalAI. Version 1 did not have them, and
    # someone may have deleted a few files, so there are two other places to look.
    $stage = Join-Path ([IO.Path]::GetTempPath()) "TerminalAI-$([guid]::NewGuid().ToString('N'))"
    $source = @($InstallDir; if ($ScriptRoot) { Join-Path $ScriptRoot 'src' }) | Where-Object {
        $folder = $_
        -not ('TerminalAI.psd1', 'Common.ps1', 'OhMyPosh.ps1', 'lang\en.json' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $folder $_)) })
    } | Select-Object -First 1
    try {
        if (-not $source) {
            $source = $stage
            $null = [IO.Directory]::CreateDirectory((Join-Path $stage 'lang'))
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest "$SourceUrl/src/TerminalAI.psd1" -OutFile (Join-Path $stage 'TerminalAI.psd1') -UseBasicParsing
            foreach ($file in @(Read-FileList $stage) -match '^(Common\.ps1|OhMyPosh\.ps1|lang/.+)$') {
                Invoke-WebRequest "$SourceUrl/src/$file" -OutFile (Join-Path $stage $file) -UseBasicParsing
            }
        }
        $files = @(Read-FileList $source) + 'TerminalAI.psd1', 'uninstall.ps1', 'modelfile'
        # As text, because a Restricted policy blocks every script file.
        foreach ($file in 'Common.ps1', 'OhMyPosh.ps1') { . ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $source $file)))) }
        $lang = Join-Path $source 'lang'
        Set-Variable Messages (Import-Message $lang (Resolve-Language (Read-Settings).language $lang))   # for Get-Message
    }
    finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Ignore }

    Write-Host "`n  $(Get-Message 'uninstallTitle')`n" -ForegroundColor Cyan
    if (-not $ProfilePath) {
        # Both, even if PowerShell 7 is gone by now.
        $documents = [Environment]::GetFolderPath('MyDocuments')
        $ProfilePath = 'WindowsPowerShell', 'PowerShell' | ForEach-Object { Join-Path $documents "$_\Microsoft.PowerShell_profile.ps1" }
    }
    $settings = Get-SettingsPath
    $hasPrompt = $unreadable = $false
    foreach ($path in $ProfilePath) {
        try { if ([IO.File]::Exists($path) -and [IO.File]::ReadAllText($path).Contains('# >>> TerminalAI Oh My Posh >>>')) { $hasPrompt = $true } }
        catch { $unreadable = $true }
    }

    if (-not $Force) {
        if (-not (Test-Interactive)) { Write-Note (Get-Message 'uninstallNeedsForce'); return }
        if (-not (Confirm-Choice "  ? $(Get-Message 'uninstallAsk')" $false)) { Write-Host "  $(Get-Message 'uninstallCancelled')"; return }
        if (-not $RemoveSettings -and (Test-Path -LiteralPath $settings)) { $RemoveSettings = -not (Confirm-Choice "  ? $(Get-Message 'uninstallAskSettings')" $true) }
        if (-not $RemoveOhMyPosh -and $hasPrompt) { $RemoveOhMyPosh = Confirm-Choice "  ? $(Get-Message 'uninstallAskOhMyPosh')" $false }
    }
    # A locked profile may have the block too, and then it still needs its theme.
    $keepPrompt = ($hasPrompt -or $unreadable) -and -not $RemoveOhMyPosh

    foreach ($path in $ProfilePath) {
        try {
            $backup = Edit-ProfileFile $path { param($text) Remove-MarkedBlock $text 'TerminalAI' }
            $changed = $null -ne $backup
            if ($backup) { Write-Done (Get-Message 'installBackup' $backup) }
            if (-not $keepPrompt -and (Remove-OhMyPoshProfile -Path $path)) { $changed = $true }
            if ($changed) { Write-Done (Get-Message 'uninstallRemoved' $path) }
        }
        catch { Write-Note (Get-Message 'profileFailed' $path $_.Exception.Message) }
    }

    # The model is not ours to remove. Its base is only named in the modelfile.
    $models = @('Ps-Helper')
    $modelFile = Join-Path $InstallDir 'modelfile'
    if (Test-Path -LiteralPath $modelFile) {
        $base = [regex]::Match([IO.File]::ReadAllText($modelFile), '(?im)^\s*FROM\s+(\S+)').Groups[1].Value
        if ($base) { $models += $base }
    }

    # Only our own files; a folder goes too if nothing else is in it.
    if ($keepPrompt) { $files = $files -ne 'theme.omp.json' }   # that profile block needs it
    foreach ($file in $files) { Remove-Item -LiteralPath (Join-Path $InstallDir $file) -Force -ErrorAction Ignore }
    Remove-PromptFolder
    if ($RemoveSettings) { Remove-Item -LiteralPath $settings -Force -ErrorAction Ignore }
    foreach ($folder in (Join-Path $InstallDir 'lang'), $InstallDir) {
        if ((Test-Path -LiteralPath $folder) -and -not (Get-ChildItem -LiteralPath $folder -Force)) { Remove-Item -LiteralPath $folder -Force -ErrorAction Ignore }
    }
    Write-Done (Get-Message 'uninstallFiles')
    if (Test-Path -LiteralPath $settings) { Write-Done (Get-Message 'uninstallSettingsKept' $settings) }

    Write-Host "`n  $(Get-Message 'uninstallDone')" -ForegroundColor Green
    foreach ($name in $models) { Write-Host "    ollama rm $name" }
    Write-Host "    winget uninstall Ollama.Ollama`n"

    # Gives this window its own prompt back.
    if ("$($ExecutionContext.SessionState.Module)" -ne 'TerminalAI') { Get-Module TerminalAI | Remove-Module -Force; return }
    # "terminalai uninstall" runs inside the module, which cannot clean up while
    # its own code is running. The next prompt does it, before it is drawn.
    $hook = $function:global:prompt
    $function:global:prompt = {
        $function:global:prompt = $hook
        Get-Module TerminalAI | Remove-Module -Force
        prompt
    }.GetNewClosure()
} $InstallDir $ProfilePath $SourceUrl $Force $RemoveSettings $RemoveOhMyPosh $PSScriptRoot
