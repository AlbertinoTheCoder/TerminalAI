<#
.SYNOPSIS
Installs TerminalAI for the current user. No administrator rights needed.
.EXAMPLE
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/install.ps1 | iex
.NOTES
Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.
#>
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'TerminalAI'),
    [string[]]$ProfilePath,          # default: Windows PowerShell, plus PowerShell 7 if present
    [string]$SourceUrl = 'https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main',
    [switch]$SkipOllama              # files and profile only
)

# A child scope keeps these functions and preferences out of the caller's session.
& {
    param($InstallDir, $ProfilePath, $SourceUrl, $SkipOllama, $ScriptRoot)

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # the progress bar slows 5.1 downloads a lot
    $model = 'qwen2.5-coder:3b'
    $api = 'http://127.0.0.1:11434'
    $files = 'src/TerminalAI.psm1', 'src/TerminalAI.psd1', 'uninstall.ps1'

    function Write-Step([string]$Text) { Write-Host '  > ' -ForegroundColor Cyan -NoNewline; Write-Host $Text }
    function Write-Done([string]$Text) { Write-Host '  + ' -ForegroundColor Green -NoNewline; Write-Host $Text }
    function Write-Note([string]$Text) { Write-Host '  ! ' -ForegroundColor Yellow -NoNewline; Write-Host $Text }

    function Test-Ollama {
        try { $null = Invoke-RestMethod "$api/api/version" -TimeoutSec 3 -UseBasicParsing; $true } catch { $false }
    }

    function Find-Ollama {
        $command = Get-Command ollama.exe -CommandType Application -ErrorAction Ignore | Select-Object -First 1
        if ($command) { return $command.Source }
        # A fresh install is not on this window's PATH yet.
        $default = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'
        if (Test-Path -LiteralPath $default) { $default }
    }

    function Install-Ollama {
        if (Get-Command winget.exe -ErrorAction Ignore) {
            Write-Step 'Installing Ollama with winget (about 2 GB, this can take a while)...'
            & winget.exe install --id Ollama.Ollama --exact --source winget --silent --accept-package-agreements --accept-source-agreements | Out-Host
            if (Find-Ollama) { return }
            Write-Note 'winget did not install Ollama. Trying the official installer.'
        }
        Write-Step 'Downloading the official Ollama installer (about 2 GB)...'
        $setup = Join-Path ([IO.Path]::GetTempPath()) "OllamaSetup-$([guid]::NewGuid().ToString('N')).exe"
        try {
            Invoke-WebRequest 'https://ollama.com/download/OllamaSetup.exe' -OutFile $setup -UseBasicParsing
            $signature = Get-AuthenticodeSignature -LiteralPath $setup
            if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O="?Ollama Inc') {
                throw 'The Ollama installer is not signed by Ollama Inc. It was not run.'
            }
            Start-Process -FilePath $setup -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait
        }
        finally { Remove-Item -LiteralPath $setup -Force -ErrorAction Ignore }
        if (-not (Find-Ollama)) { throw 'Ollama was not installed. Install it from https://ollama.com/download and run this again.' }
    }

    function Start-Ollama([string]$Exe) {
        if (Test-Ollama) { return }
        Write-Step 'Starting Ollama...'
        $app = Join-Path (Split-Path $Exe) 'ollama app.exe'
        if (Test-Path -LiteralPath $app) { Start-Process -FilePath $app -WindowStyle Hidden }
        else { Start-Process -FilePath $Exe -ArgumentList 'serve' -WindowStyle Hidden }
        for ($i = 0; $i -lt 30; $i++) {
            if (Test-Ollama) { return }
            Start-Sleep -Seconds 1
        }
        throw 'Ollama did not start. Open the Ollama app and run this again.'
    }

    function Install-Model([string]$Exe) {
        $tags = Invoke-RestMethod "$api/api/tags" -TimeoutSec 15 -UseBasicParsing
        if (@($tags.models | ForEach-Object { $_.name }) -contains $model) {
            Write-Done "$model is already downloaded"
            return
        }
        Write-Step "Downloading $model (about 1.9 GB)..."
        # Pull into the same server TerminalAI talks to, whatever OLLAMA_HOST says.
        $oldHost = $env:OLLAMA_HOST
        try {
            $env:OLLAMA_HOST = '127.0.0.1:11434'
            & $Exe pull $model
            if ($LASTEXITCODE -ne 0) { throw "Could not download $model. Check your connection and run this again." }
        }
        finally { $env:OLLAMA_HOST = $oldHost }
        Write-Done "$model downloaded"
    }

    function Enable-ProfileScript([string]$Shell) {
        # Windows PowerShell blocks every profile by default (Restricted).
        # Asks the real shell, because 5.1 and 7 keep separate policies.
        $check = {
            $set = Get-ExecutionPolicy -List | Where-Object { $_.Scope -ne 'Process' -and $_.ExecutionPolicy -ne 'Undefined' } | Select-Object -First 1
            if ($set) { $policy = [string]$set.ExecutionPolicy } elseif ($PSVersionTable.PSVersion.Major -ge 6) { $policy = 'RemoteSigned' } else { $policy = 'Restricted' }
            if ($policy -eq 'Restricted' -and "$($set.Scope)" -notlike '*Policy') {
                try { Set-ExecutionPolicy RemoteSigned -Scope CurrentUser -Force -ErrorAction Stop } catch { $null = $_ }
                if ((Get-ExecutionPolicy -Scope CurrentUser) -eq 'RemoteSigned') { $policy = 'Changed' }
            }
            $policy
        }
        # Bypass is for this one query: under Restricted, PowerShell 7 cannot even
        # load the policy cmdlets. The check skips the Process scope it sets.
        try { $answer = "$(& $Shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command $check | Select-Object -Last 1)" }
        catch { $answer = '' }
        if ($answer -eq 'Changed') { Write-Note 'Execution policy for your user was Restricted. Set to RemoteSigned so your profile can load.' }
        elseif ($answer -in 'Restricted', 'AllSigned') { Write-Note "Execution policy is $answer, so Windows will block the profile. Ask whoever manages this PC." }
    }

    function Add-ProfileBlock([string]$Path, [string]$ModulePath) {
        $latin1 = [Text.Encoding]::GetEncoding(28591)
        $exists = Test-Path -LiteralPath $Path
        # Assigned directly: an empty array returned from an if block becomes $null.
        [byte[]]$bytes = @()
        if ($exists) { $bytes = [IO.File]::ReadAllBytes($Path) }
        # Latin-1 maps every byte to one character and back, so ANSI and UTF-8
        # profiles survive byte for byte. UTF-16 needs its real encoding.
        $encoding = $latin1
        if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { $encoding = [Text.Encoding]::Unicode }
        elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) { $encoding = [Text.Encoding]::BigEndianUnicode }
        $old = $encoding.GetString($bytes)

        # Replace an earlier block, and the line from the TerminalErrorAI prototype.
        # A match never crosses a second start marker, so a damaged block cannot
        # take the user's own lines with it.
        $new = [regex]::Replace($old, '(?s)(\r?\n)?# >>> TerminalAI >>>(?:(?!# >>> TerminalAI >>>).)*?# <<< TerminalAI <<<(\r?\n)?', "`r`n")
        if ($new -eq "`r`n") { $new = '' }
        $new = [regex]::Replace($new, '(?im)^[ \t]*\.[ \t]+["'']?[^"''\r\n]*\\TerminalErrorAI\\hook\.ps1["'']?[ \t]*\r?$\n?', '')
        $new = $new -replace '(\r?\n)+\z', "`r`n"
        if ($new.Trim() -and $new -notmatch '\n\z') { $new += "`r`n" }
        $new += @(
            '# >>> TerminalAI >>>'
            "if (Test-Path $ModulePath) { Import-Module $ModulePath -DisableNameChecking }"
            '# <<< TerminalAI <<<'
            ''
        ) -join "`r`n"

        if ($new -ceq $old) { Write-Done "Already enabled in $Path"; return }
        if ($exists) {
            $backup = "$Path.terminalai-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')"
            [IO.File]::Copy($Path, $backup, $false)
            Write-Done "Profile backed up to $backup"
        }
        else { $null = New-Item -ItemType Directory -Path (Split-Path $Path) -Force }
        [IO.File]::WriteAllBytes($Path, $encoding.GetBytes($new))
        Write-Done "Enabled in $Path"
    }

    Write-Host "`n  TerminalAI installer`n" -ForegroundColor Cyan
    if ($env:OS -ne 'Windows_NT') { throw 'TerminalAI only supports Windows.' }
    if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw 'TerminalAI needs PowerShell 5.1 or newer.' }
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { throw 'This PC restricts PowerShell (Constrained Language Mode), so TerminalAI cannot run.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    # Ollama comes first: if a download fails, the profile has not been touched.
    if (-not $SkipOllama) {
        $ollama = Find-Ollama
        if ($ollama) { Write-Done 'Ollama is already installed' }
        else { Install-Ollama; $ollama = Find-Ollama; Write-Done 'Ollama installed' }
        Start-Ollama $ollama
        Install-Model $ollama
    }

    # Fetch every file before replacing any, so a failure cannot leave a mix.
    $stage = Join-Path ([IO.Path]::GetTempPath()) "TerminalAI-$([guid]::NewGuid().ToString('N'))"
    $null = New-Item -ItemType Directory -Path $stage
    try {
        $local = $ScriptRoot -and (Test-Path -LiteralPath (Join-Path $ScriptRoot 'src\TerminalAI.psm1'))
        foreach ($file in $files) {
            $target = Join-Path $stage (Split-Path $file -Leaf)
            if ($local) { Copy-Item -LiteralPath (Join-Path $ScriptRoot $file) -Destination $target }
            else { Invoke-WebRequest "$SourceUrl/$file" -OutFile $target -UseBasicParsing }
        }
        $null = Test-ModuleManifest (Join-Path $stage 'TerminalAI.psd1')
        $null = New-Item -ItemType Directory -Path $InstallDir -Force
        foreach ($file in $files) {
            Copy-Item -LiteralPath (Join-Path $stage (Split-Path $file -Leaf)) -Destination $InstallDir -Force
        }
    }
    finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Ignore }
    Write-Done "TerminalAI copied to $InstallDir"

    # Written with $env:LOCALAPPDATA so user names with accents are safe.
    $modulePath = Join-Path $InstallDir 'TerminalAI.psd1'
    if ($modulePath.StartsWith("$env:LOCALAPPDATA\", [StringComparison]::OrdinalIgnoreCase)) {
        $modulePath = '"$env:LOCALAPPDATA' + $modulePath.Substring($env:LOCALAPPDATA.Length) + '"'
    }
    else {
        if ($modulePath -match '[^\x20-\x7e]') { throw 'InstallDir may only contain plain ASCII characters.' }
        $modulePath = "'" + $modulePath.Replace("'", "''") + "'"
    }

    if (-not $ProfilePath) {
        # The real Documents folder, which OneDrive may have moved.
        $documents = [Environment]::GetFolderPath('MyDocuments')
        $ProfilePath = @(Join-Path $documents 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1')
        $shells = @('powershell.exe')
        if (Get-Command pwsh.exe -ErrorAction Ignore) {
            $ProfilePath += Join-Path $documents 'PowerShell\Microsoft.PowerShell_profile.ps1'
            $shells += 'pwsh.exe'
        }
        foreach ($shell in $shells) { Enable-ProfileScript $shell }
    }
    foreach ($path in $ProfilePath) { Add-ProfileBlock $path $modulePath }

    Write-Host "`n  Done. Open a new PowerShell window and make a mistake.`n" -ForegroundColor Green
} $InstallDir $ProfilePath $SourceUrl $SkipOllama $PSScriptRoot
