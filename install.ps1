<#
.SYNOPSIS
Installs or updates TerminalAI for the current user. No administrator rights needed.
.EXAMPLE
irm https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main/install.ps1 | iex
.NOTES
Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.
#>
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'TerminalAI'),
    [string[]]$ProfilePath,          # default: Windows PowerShell, plus PowerShell 7 if present
    [string]$SourceUrl = 'https://raw.githubusercontent.com/AlbertinoTheCoder/TerminalAI/main',
    [switch]$SkipOllama,             # no Ollama, no model
    [ValidateSet('Ask', 'Yes', 'No')][string]$OhMyPosh = 'Ask'   # Yes and No answer the question up front
)

# A child scope keeps these functions and preferences out of the caller's session.
& {
    param($InstallDir, $ProfilePath, $SourceUrl, $SkipOllama, $OhMyPosh, $ScriptRoot)

    Set-StrictMode -Off   # the caller's window may have it on
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # the progress bar slows 5.1 downloads a lot
    $model = 'Ps-Helper'
    $api = 'http://127.0.0.1:11434'

    function Write-Step([string]$Text) { Write-Host '  > ' -ForegroundColor Cyan -NoNewline; Write-Host $Text }
    function Write-Done([string]$Text) { Write-Host '  + ' -ForegroundColor Green -NoNewline; Write-Host $Text }
    function Write-Note([string]$Text) { Write-Host '  ! ' -ForegroundColor Yellow -NoNewline; Write-Host $Text }

    function Get-SourceFile([string]$From, [string]$To) {
        $target = Join-Path $stage $To
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        if ($local) { Copy-Item -LiteralPath (Join-Path $root $From) -Destination $target }
        else { Invoke-WebRequest "$root/$($From.Replace(' ', '%20'))" -OutFile $target -UseBasicParsing }
    }

    function Read-Manifest([string]$Path) {
        # Only parsed, never run. Import-PowerShellDataFile is itself a script in
        # 5.1, and Test-ModuleManifest wants every listed file to be there already.
        $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.Find({ $args[0] -is [Management.Automation.Language.HashtableAst] }, $false).SafeGetValue()
    }

    function Get-Hardware {
        # What this PC has. A part that Windows does not tell about stays $null,
        # and does not count as too little.
        $pc = @{}
        try {
            $cpu = @(Get-CimInstance Win32_Processor -ErrorAction Stop)
            $pc.Cpu = ("$($cpu[0].Name)" -replace '\s+', ' ').Trim()
            $pc.Threads = ($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum
        }
        catch { $null = $_ }
        try {
            # The memory sticks. What Windows can use is less when the graphics
            # card takes a part, but in a virtual machine it is all there is.
            $sticks = (Get-CimInstance Win32_PhysicalMemory -ErrorAction Ignore | Measure-Object Capacity -Sum).Sum
            $usable = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory
            $pc.Memory = [int][Math]::Round([Math]::Max([double]$sticks, [double]$usable) / 1GB)
        }
        catch { $null = $_ }
        try {
            # Windows stops counting at 4 GB, only the driver's own entry goes on.
            $drivers = @(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*' -ErrorAction Ignore)
            foreach ($card in Get-CimInstance Win32_VideoController -ErrorAction Stop) {
                if ("$($card.PNPDeviceID)" -notlike 'PCI\*') { continue }   # a virtual screen
                $size = @([double]$card.AdapterRAM) + @($drivers | Where-Object { $_.DriverDesc -eq $card.Name } | ForEach-Object { $_.'HardwareInformation.qwMemorySize' -as [double] })
                $size = [int][Math]::Round(($size | Measure-Object -Maximum).Maximum / 1GB)
                if (-not $pc.Card -or $size -gt $pc.CardMemory) { $pc.Card = $card.Name; $pc.CardMemory = $size }
            }
        }
        catch { $null = $_ }
        try { $pc.Free = [int][Math]::Floor(([IO.DriveInfo][IO.Path]::GetPathRoot($env:LOCALAPPDATA)).AvailableFreeSpace / 1GB) } catch { $null = $_ }
        $pc
    }

    function Test-Hardware {
        # Shows what this PC has. $false when it is too weak and the person
        # would rather stop. The README has the same numbers.
        $disk = if (Find-Ollama) { 2 } else { 8 }
        $pc = Get-Hardware
        $weak = $false
        Write-Step (Get-Message 'installCheck')
        $rows = @(
            , @('installCpu', $pc.Threads, 4, $pc.Cpu)
            , @('installMemory', $pc.Memory, 8)
            , @('installDisk', $pc.Free, $disk)
        )
        foreach ($row in $rows) {
            if ($null -eq $row[1]) { continue }
            $text = Get-Message $row[0] $row[1] $row[3]
            if ($row[1] -ge $row[2]) { Write-Done $text }
            else { $weak = $true; Write-Note "$text $(Get-Message 'installNeeds' $row[2])" }
        }
        if ($pc.CardMemory -ge 4) { Write-Done (Get-Message 'installCard' $pc.Card $pc.CardMemory) }
        else { Write-Step (Get-Message 'installNoCard') }
        Write-Host ''
        # Whoever has it already made this choice. A script cannot answer, so it goes on.
        if (-not $weak -or (Test-Path -LiteralPath (Join-Path $InstallDir 'TerminalAI.psd1')) -or -not (Test-Interactive)) { return $true }
        Confirm-Choice "  ? $(Get-Message 'installWeak')" $false
    }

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
            Write-Step (Get-Message 'installOllamaWinget')
            & winget.exe install --id Ollama.Ollama --exact --source winget --silent --accept-package-agreements --accept-source-agreements | Out-Host
            if (Find-Ollama) { return }
            Write-Note (Get-Message 'installOllamaFallback')
        }
        Write-Step (Get-Message 'installOllamaDownload')
        $setup = Join-Path ([IO.Path]::GetTempPath()) "OllamaSetup-$([guid]::NewGuid().ToString('N')).exe"
        try {
            Invoke-WebRequest 'https://ollama.com/download/OllamaSetup.exe' -OutFile $setup -UseBasicParsing
            $signature = Get-AuthenticodeSignature -LiteralPath $setup
            if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O="?Ollama Inc') {
                throw (Get-Message 'installOllamaSignature')
            }
            Start-Process -FilePath $setup -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait
        }
        finally { Remove-Item -LiteralPath $setup -Force -ErrorAction Ignore }
        if (-not (Find-Ollama)) { throw (Get-Message 'installOllamaFailed') }
    }

    function Start-Ollama([string]$Exe) {
        if (Test-Ollama) { return }
        Write-Step (Get-Message 'installOllamaStart')
        $app = Join-Path (Split-Path $Exe) 'ollama app.exe'
        if (Test-Path -LiteralPath $app) { Start-Process -FilePath $app -WindowStyle Hidden }
        else { Start-Process -FilePath $Exe -ArgumentList 'serve' -WindowStyle Hidden }
        for ($i = 0; $i -lt 30; $i++) {
            if (Test-Ollama) { return }
            Start-Sleep -Seconds 1
        }
        throw (Get-Message 'installOllamaNoStart')
    }

    function Test-Model([string]$Name) {
        # Creating a model replaces one with the same name, so "not installed" must
        # be certain: a list that cannot be read or understood stops the installer.
        try { $tags = Invoke-RestMethod "$api/api/tags" -TimeoutSec 15 -UseBasicParsing } catch { $tags = $null }
        $names = @($tags.models | ForEach-Object { $_.name } | Where-Object { $_ -is [string] -and $_ })
        if ($tags.models -isnot [array] -or $names.Count -ne $tags.models.Count) { throw (Get-Message 'installModelUnknown' $model) }
        ($names -replace ':latest$') -contains ($Name -replace ':latest$')
    }

    function Invoke-Ollama([string]$Exe, [string[]]$Arguments) {
        # Use the same server TerminalAI talks to, whatever OLLAMA_HOST says.
        $oldHost = $env:OLLAMA_HOST
        # Its progress goes to stderr. ISE and "*> log.txt" in 5.1 make errors of
        # that, and 'Stop' would end the installer. Only the exit code counts.
        $ErrorActionPreference = 'Continue'
        try {
            $env:OLLAMA_HOST = '127.0.0.1:11434'
            & $Exe $Arguments
            if ($LASTEXITCODE -ne 0) { throw (Get-Message 'installModelFailed' $model) }
        }
        finally { $env:OLLAMA_HOST = $oldHost }
    }

    function Install-Model([string]$Exe) {
        # The person may have changed this model. It is never overwritten.
        if (-not (Test-Model $model)) {
            $modelFile = Join-Path $stage 'modelfile'
            $base = [regex]::Match([IO.File]::ReadAllText($modelFile), '(?im)^\s*FROM\s+(\S+)').Groups[1].Value
            if (-not (Test-Model $base)) {
                Write-Step (Get-Message 'installModelDownload' $base)
                Invoke-Ollama $Exe 'pull', $base
            }
            # Look again: the download takes minutes, and it may exist by now.
            if (-not (Test-Model $model)) {
                Invoke-Ollama $Exe 'create', $model, '-f', $modelFile
                Write-Done (Get-Message 'installModelDone' $model)
                return
            }
        }
        Write-Done (Get-Message 'installModelFound' $model)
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
        if ($answer -eq 'Changed') { Write-Note (Get-Message 'installPolicyChanged') }
        elseif ($answer -in 'Restricted', 'AllSigned') { Write-Note (Get-Message 'installPolicyBlocked' $answer) }
    }

    function Add-ProfileBlock([string]$Path, [string]$ModulePath) {
        $backup = Edit-ProfileFile $Path {
            param($text)
            # The line from the TerminalErrorAI prototype goes, everything else stays.
            $text = [regex]::Replace($text, '(?im)^[ \t]*\.[ \t]+["'']?[^"''\r\n]*\\TerminalErrorAI\\hook\.ps1["'']?[ \t]*\r?$\n?', '')
            Add-MarkedBlock $text 'TerminalAI' "if (Test-Path $ModulePath) { Import-Module $ModulePath -DisableNameChecking }"
        }
        if ($null -eq $backup) { Write-Done (Get-Message 'installAlreadyEnabled' $Path); return }
        if ($backup) { Write-Done (Get-Message 'installBackup' $backup) }
        Write-Done (Get-Message 'installEnabled' $Path)
    }

    function Install-Prompt([string]$Answer) {
        # Optional, so nothing in here may stop the installer.
        if ($Answer -eq 'No') { return }
        $settings = Read-Settings
        $exe = Find-OhMyPosh
        if ($Answer -eq 'Ask') {
            if ($exe) {
                if (-not $settings.ohMyPosh) { Write-Step (Get-Message 'ompFound') }
                return
            }
            if ($settings.ohMyPoshAsked -or -not (Test-Interactive)) { return }
            $yes = Confirm-Choice "  ? $(Get-Message 'ompAsk')" $false
            Save-Setting ohMyPoshAsked $true
            if (-not $yes) { return }
        }
        if (-not $exe) {
            Write-Step (Get-Message 'ompInstalling')
            $exe = Install-OhMyPosh
            if (-not $exe) { Write-Note (Get-Message 'ompInstallFailed'); return }
            Write-Done (Get-Message 'ompInstalled')
        }
        foreach ($path in $ProfilePath) {
            try {
                if (Add-OhMyPoshProfile -Path $path -ThemePath (Join-Path $InstallDir 'theme.omp.json')) { Write-Done (Get-Message 'ompConfigured' $path) }
            }
            catch { Write-Note (Get-Message 'profileFailed' $path $_.Exception.Message) }
        }
        Save-Setting ohMyPosh $true
    }

    # The messages cannot be loaded yet, and this mode would block loading them.
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { throw 'This PC restricts PowerShell (Constrained Language Mode), so TerminalAI cannot run. Questo PC limita PowerShell, quindi TerminalAI non funziona qui.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    # Fetch every file before changing anything, so a failure cannot leave a mix.
    $stage = Join-Path ([IO.Path]::GetTempPath()) "TerminalAI-$([guid]::NewGuid().ToString('N'))"
    $local = $ScriptRoot -and (Test-Path -LiteralPath (Join-Path $ScriptRoot 'src\TerminalAI.psm1'))
    $root = if ($local) { $ScriptRoot } else { $SourceUrl }
    try {
        Get-SourceFile 'src/TerminalAI.psd1' 'TerminalAI.psd1'
        $manifest = Read-Manifest (Join-Path $stage 'TerminalAI.psd1')
        $files = @($manifest.FileList) -ne 'TerminalAI.psd1'
        foreach ($file in $files) { Get-SourceFile "src/$file" $file }
        Get-SourceFile 'uninstall.ps1' 'uninstall.ps1'
        Get-SourceFile 'ollama model/modelfile' 'modelfile'
        $null = Test-ModuleManifest (Join-Path $stage 'TerminalAI.psd1')
        # A repository downloaded as a ZIP is marked as unsafe, and so are its copies.
        Get-ChildItem -LiteralPath $stage -Recurse -File | Unblock-File

        # As text, because a Restricted policy blocks every script file.
        foreach ($file in 'Common.ps1', 'OhMyPosh.ps1') { . ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $stage $file)))) }
        $lang = Join-Path $stage 'lang'
        Set-Variable Messages (Import-Message $lang (Resolve-Language (Read-Settings).language $lang))   # for Get-Message

        Write-Host "`n  $(Get-Message 'installTitle')`n" -ForegroundColor Cyan
        if ($env:OS -ne 'Windows_NT') { throw (Get-Message 'installWindowsOnly') }
        if ($PSVersionTable.PSVersion -lt [version]'5.1') { throw (Get-Message 'installNeedsVersion') }

        # Written with $env:LOCALAPPDATA so user names with accents are safe.
        $modulePath = Join-Path $InstallDir 'TerminalAI.psd1'
        if ($modulePath.StartsWith("$env:LOCALAPPDATA\", [StringComparison]::OrdinalIgnoreCase)) {
            $profileModule = '"$env:LOCALAPPDATA' + $modulePath.Substring($env:LOCALAPPDATA.Length) + '"'
        }
        else {
            if ($modulePath -match '[^\x20-\x7e]') { throw (Get-Message 'installPlainPath') }
            $profileModule = "'" + $modulePath.Replace("'", "''") + "'"
        }

        if (-not $SkipOllama -and -not (Test-Hardware)) {
            Write-Host "`n  $(Get-Message 'installCancelled')`n" -ForegroundColor Yellow
            return
        }

        # Ollama comes first: if a download fails, the profile has not been touched.
        if (-not $SkipOllama) {
            $ollama = Find-Ollama
            if ($ollama) { Write-Done (Get-Message 'installOllamaFound') }
            else { Install-Ollama; $ollama = Find-Ollama; Write-Done (Get-Message 'installOllamaDone') }
            Start-Ollama $ollama
            Install-Model $ollama
        }

        $old = $null
        if (Test-Path -LiteralPath $modulePath) { try { $old = Read-Manifest $modulePath } catch { $null = $_ } }
        $null = New-Item -ItemType Directory -Path $InstallDir -Force
        Get-ChildItem -LiteralPath $stage | Copy-Item -Destination $InstallDir -Recurse -Force
        # Files that the old version had and this one does not.
        foreach ($file in @($old.FileList)) {
            if ($file -and $file -notin $manifest.FileList) { Remove-Item -LiteralPath (Join-Path $InstallDir $file) -Force -ErrorAction Ignore }
        }

        $version = $manifest.ModuleVersion
        if (-not $old) { Write-Done (Get-Message 'installFiles' $version $InstallDir) }
        else {
            if ($old.ModuleVersion -eq $version) { Write-Done (Get-Message 'installSame' $version) }
            else { Write-Done (Get-Message 'installUpdated' $old.ModuleVersion $version) }
            if (Test-Path -LiteralPath (Get-SettingsPath)) { Write-Done (Get-Message 'installSettingsKept') }
        }

        if (-not $ProfilePath) {
            $ProfilePath = @(Get-ProfilePath)
            Enable-ProfileScript 'powershell.exe'
            if (Get-Command pwsh.exe -ErrorAction Ignore) { Enable-ProfileScript 'pwsh.exe' }
        }
        # One locked profile must not cost the other shell its TerminalAI.
        $failed = @()
        foreach ($path in $ProfilePath) {
            try { Add-ProfileBlock $path $profileModule }
            catch { $failed += Get-Message 'profileFailed' $path $_.Exception.Message }
        }
        if ($failed.Count -eq @($ProfilePath).Count) { throw ($failed -join "`n") }
        foreach ($text in $failed) { Write-Note $text }

        try { Install-Prompt $OhMyPosh } catch { Write-Note (Get-Message 'settingsNotSaved' $_.Exception.Message) }

        if ("$($old.ModuleVersion)" -like '1.*') { Write-Host ''; Write-Step (Get-Message 'installRenamed') }
        Write-Host "`n  $(Get-Message 'installDone')`n" -ForegroundColor Green
    }
    finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Ignore }
} $InstallDir $ProfilePath $SourceUrl $SkipOllama $OhMyPosh $PSScriptRoot
