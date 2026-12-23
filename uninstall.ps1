<#
.SYNOPSIS
Removes TerminalAI. Ollama, its models and your profile backups stay.
.EXAMPLE
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/uninstall.ps1 | iex
.NOTES
Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.
#>
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'TerminalAI'),
    [string[]]$ProfilePath           # default: Windows PowerShell and PowerShell 7
)

& {
    param($InstallDir, $ProfilePath)

    $ErrorActionPreference = 'Stop'
    function Write-Done([string]$Text) { Write-Host '  + ' -ForegroundColor Green -NoNewline; Write-Host $Text }

    function Remove-ProfileBlock([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path)) { return }
        $bytes = [IO.File]::ReadAllBytes($Path)
        # Same byte-safe reading as install.ps1.
        $encoding = [Text.Encoding]::GetEncoding(28591)
        if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { $encoding = [Text.Encoding]::Unicode }
        elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) { $encoding = [Text.Encoding]::BigEndianUnicode }
        $old = $encoding.GetString($bytes)
        $new = [regex]::Replace($old, '(?s)# >>> TerminalAI >>>(?:(?!# >>> TerminalAI >>>).)*?# <<< TerminalAI <<<(\r?\n)?', '')
        if ($new -ceq $old) { return }

        $backup = "$Path.terminalai-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')"
        [IO.File]::Copy($Path, $backup, $false)
        [IO.File]::WriteAllBytes($Path, $encoding.GetBytes($new))
        Write-Done "Removed from $Path"
        Write-Done "Profile backed up to $backup"
    }

    Write-Host "`n  TerminalAI uninstaller`n" -ForegroundColor Cyan
    if (-not $ProfilePath) {
        $documents = [Environment]::GetFolderPath('MyDocuments')
        $ProfilePath = 'WindowsPowerShell', 'PowerShell' | ForEach-Object { Join-Path $documents "$_\Microsoft.PowerShell_profile.ps1" }
    }
    foreach ($path in $ProfilePath) { Remove-ProfileBlock $path }

    # Only our own files; the folder goes too if nothing else is in it.
    foreach ($file in 'TerminalAI.psm1', 'TerminalAI.psd1', 'uninstall.ps1') {
        Remove-Item -LiteralPath (Join-Path $InstallDir $file) -Force -ErrorAction Ignore
    }
    if ((Test-Path -LiteralPath $InstallDir) -and -not (Get-ChildItem -LiteralPath $InstallDir -Force)) {
        Remove-Item -LiteralPath $InstallDir -Force
    }
    Write-Done 'TerminalAI files removed'
    Get-Module TerminalAI | Remove-Module -Force

    Write-Host "`n  Done. Ollama and the model are still installed. To free the space:" -ForegroundColor Green
    Write-Host '    ollama rm qwen2.5-coder:3b'
    Write-Host "    winget uninstall Ollama.Ollama`n"
} $InstallDir $ProfilePath
