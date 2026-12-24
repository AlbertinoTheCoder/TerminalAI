# Oh My Posh: finds and installs it, sets it up in profiles, and shows the AI
# status in the user's own prompt. Needs only Common.ps1. Nothing runs on load.
# Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.

# ------------------------------------------------------------ find and install

function Find-OhMyPosh {
    if ($env:TERMINALAI_OMP) {   # used by the tests
        if ([IO.File]::Exists($env:TERMINALAI_OMP)) { return $env:TERMINALAI_OMP }
        return
    }
    $command = Get-Command oh-my-posh.exe -CommandType Application -ErrorAction Ignore | Select-Object -First 1
    if ($command) { return $command.Source }
    # A fresh install is not on this window's PATH yet.
    foreach ($folder in 'Programs\oh-my-posh\bin', 'Microsoft\WindowsApps') {
        $path = Join-Path $env:LOCALAPPDATA "$folder\oh-my-posh.exe"
        if ([IO.File]::Exists($path)) { return $path }
    }
}

function Install-OhMyPosh {
    try {
        if (-not (Get-Command winget.exe -ErrorAction Ignore)) { return }
        & winget.exe install --id JanDeDobbeleer.OhMyPosh --exact --source winget --scope user --silent --accept-package-agreements --accept-source-agreements | Out-Host
    }
    catch { $null = $_ }
    Find-OhMyPosh
}

# ------------------------------------------------------------------- profiles

function Get-ProfilePath {
    # The real Documents folder, which OneDrive may have moved.
    $documents = [Environment]::GetFolderPath('MyDocuments')
    Join-Path $documents 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
    if ($PSVersionTable.PSVersion.Major -ge 6 -or (Get-Command pwsh.exe -ErrorAction Ignore)) {
        Join-Path $documents 'PowerShell\Microsoft.PowerShell_profile.ps1'
    }
}

function Test-OhMyPoshInit {
    # True when this script text starts Oh My Posh. The parser knows what is a
    # comment and what is not, also inside block comments and here-strings.
    param([string]$Text)
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$null)
    $isInit = {
        param($node)
        if ($node -isnot [Management.Automation.Language.CommandAst]) { return $false }
        $name = $node.GetCommandName()
        # No name means "& $exe init pwsh": what runs is unknown, so assume the best guess.
        $name -eq 'Set-PoshPrompt' -or ((-not $name -or $name -like '*oh-my-posh*') -and $node.Extent.Text -match '\binit\b')
    }
    $null -ne $ast.Find($isInit, $true)
}

function Get-StartupFile {
    # Every profile that the same PowerShell runs, for all users and for this one.
    param([string]$Path)
    $folder = [IO.Path]::GetDirectoryName($Path)
    $shell = if ([IO.Path]::GetFileName($folder) -eq 'WindowsPowerShell') { "$env:windir\System32\WindowsPowerShell\v1.0" }
    elseif ($PSVersionTable.PSVersion.Major -ge 6) { $PSHOME }
    else { Get-Command pwsh.exe -CommandType Application -ErrorAction Ignore | Select-Object -First 1 | ForEach-Object { [IO.Path]::GetDirectoryName($_.Source) } }
    foreach ($place in @($shell) + $folder) {
        if ($place) { "$place\profile.ps1"; "$place\Microsoft.PowerShell_profile.ps1" }
    }
    $Path
}

function Test-OhMyPoshSetUp {
    # True when the PowerShell of this profile starts Oh My Posh in any of its
    # profiles. Our own block counts only with -Ours.
    param([string]$Path, [switch]$Ours)
    foreach ($file in Get-StartupFile $Path | Select-Object -Unique) {
        if (-not [IO.File]::Exists($file)) { continue }
        try { $text = [IO.File]::ReadAllText($file) } catch { continue }
        if (-not $Ours) { $text = Remove-MarkedBlock $text 'TerminalAI Oh My Posh' }
        if (Test-OhMyPoshInit $text) { return $true }
    }
    $false
}

function Add-OhMyPoshProfile {
    # Starts Oh My Posh from this profile, unless its PowerShell does so already.
    # $true if it changed the file.
    param([string]$Path, [string]$ThemePath = (Join-Path $env:LOCALAPPDATA 'TerminalAI\theme.omp.json'))
    if (Test-OhMyPoshSetUp $Path) { return $false }
    # Written with $env:LOCALAPPDATA so user names with accents are safe.
    if ($ThemePath.StartsWith("$env:LOCALAPPDATA\", [StringComparison]::OrdinalIgnoreCase)) {
        $theme = '"$env:LOCALAPPDATA' + $ThemePath.Substring($env:LOCALAPPDATA.Length) + '"'
    }
    else {
        if ($ThemePath -match '[^\x20-\x7e]') { return $false }   # a profile has no safe way to spell it
        $theme = "'" + $ThemePath.Replace("'", "''") + "'"
    }
    # Quiet when the program or the theme is gone, and right after an install,
    # when PATH does not have the program yet. Leaves no variables behind.
    $body = @(
        "if (Test-Path -LiteralPath $theme) {"
        '    @(Get-Command oh-my-posh.exe -CommandType Application -ErrorAction Ignore | ForEach-Object { $_.Source }) +'
        '        "$env:LOCALAPPDATA\Programs\oh-my-posh\bin\oh-my-posh.exe", "$env:LOCALAPPDATA\Microsoft\WindowsApps\oh-my-posh.exe" |'
        '        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1 |'
        "        ForEach-Object { & `$_ init pwsh --config $theme | Invoke-Expression }"
        '}'
    ) -join "`r`n"
    $null -ne (Edit-ProfileFile $Path {
            param($text)
            $clean = Remove-MarkedBlock $text 'TerminalAI Oh My Posh'
            # TerminalAI wraps the prompt it finds, so its own block must stay last.
            $at = $clean.LastIndexOf('# >>> TerminalAI >>>')
            if ($at -lt 0) { $at = $clean.Length }
            (Add-MarkedBlock $clean.Substring(0, $at) 'TerminalAI Oh My Posh' $body) + $clean.Substring($at)
        })
}

function Remove-OhMyPoshProfile {
    # Removes only the block above. $true if it changed the file.
    param([string]$Path)
    if (-not [IO.File]::Exists($Path)) { return $false }
    $null -ne (Edit-ProfileFile $Path { param($text) Remove-MarkedBlock $text 'TerminalAI Oh My Posh' })
}

# ------------------------------------------------------ AI status in the prompt
# Oh My Posh reads its theme once per session and then remembers it under
# POSH_SESSION_ID. So we copy the user's theme, write a small config that adds
# one segment to the copy, and start a new Oh My Posh session with that config.
# The user's theme file is only ever read, and their session stays intact to go
# back to. This needs Oh My Posh 30 or newer; older ones are left alone.

$script:ActiveTheme = $null     # stamp of the theme whose copy is in use
$script:ActiveConfig = $null    # our config for it
$script:FailedTheme = $null     # stamp of a theme that cannot be extended
$script:OldSession = $null      # the user's own Oh My Posh session
# What Oh My Posh shows instead of a theme that it cannot use.
$script:BrokenTheme = '\b(INVALID )?CONFIG [A-Z ]*(ERROR|FAILED|NOT FOUND|EXTENSION|THEME)\b'

function Get-PromptFolder { [IO.Path]::Combine([IO.Path]::GetDirectoryName((Get-SettingsPath)), 'omp') }

function Test-PromptConfig {
    # True when this window uses a config of ours. A shell started from another
    # one inherits its environment, so this can be true from the start.
    "$env:POSH_CONFIG".StartsWith((Get-PromptFolder) + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Test-PromptActive {
    # This variable came with version 30, like everything else this needs. With
    # an "async" theme it appears at the first prompt, so the status at the second.
    $null -ne $global:_ompStreamingState
}

function Get-ThemeStamp {
    # Changes when the theme file is edited. '' is the built-in theme.
    param([string]$Theme, [switch]$LocalOnly)
    if (-not $Theme -or $Theme -like 'https://*') { return "theme:$Theme" }
    if ($LocalOnly -and ($Theme -match '^[\\/]{2}' -or ($Theme -match '^[a-z]:' -and ([IO.DriveInfo]$Theme.Substring(0, 1)).DriveType -eq 'Network'))) { return "theme:$Theme" }
    $date = try { [IO.File]::GetLastWriteTimeUtc($Theme).Ticks } catch { 0 }
    "theme:$Theme|$date"
}

function Invoke-OhMyPosh {
    # Runs it once with the given theme, by default in a session of its own, and
    # returns what it printed. That is UTF-8, whatever this console uses.
    param([string]$Arguments, [string]$Theme, [string]$Session = [guid]::NewGuid().ToString())
    $info = New-Object Diagnostics.ProcessStartInfo $global:_ompExecutable, $Arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.WorkingDirectory = [Environment]::SystemDirectory   # always there, and never a Git repository
    $info.EnvironmentVariables['POSH_CONFIG'] = $Theme
    $info.EnvironmentVariables['POSH_SESSION_ID'] = $Session
    $info.EnvironmentVariables['TERMINALAI_STATUS'] = 'on'
    $process = [Diagnostics.Process]::Start($info)
    try {
        $output = $process.StandardOutput.ReadToEndAsync()
        if ($process.WaitForExit(6000)) { return $output.Result }
        $process.Kill()
    }
    finally { $process.Dispose() }
}

function Test-PromptBroken {
    # True when Oh My Posh shows an error in this window instead of its theme.
    (Invoke-OhMyPosh 'print primary --shell pwsh --terminal-width 200' -Session $env:POSH_SESSION_ID) -cmatch $script:BrokenTheme
}

function Read-PromptFile {
    param([string]$Path)
    if ([IO.File]::Exists($Path)) { Invoke-Retry { [IO.File]::ReadAllText($Path) } }
}

function Save-PromptFile {
    # Oh My Posh in another window may be reading the same file right now.
    param([string]$Path, [string]$Text)
    $temp = "$Path.$PID.tmp"
    try {
        [IO.File]::WriteAllText($temp, $Text)
        Invoke-Retry {
            if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
            else { [IO.File]::Move($temp, $Path) }
        }
    }
    finally { [IO.File]::Delete($temp) }
}

function New-PromptConfig {
    # Writes the config for a theme and returns its path, or nothing when the
    # theme cannot be extended. All windows with the same theme share the files.
    param([string]$Theme)
    try {
        $folder = Get-PromptFolder
        $null = [IO.Directory]::CreateDirectory($folder)
        $sha = [Security.Cryptography.SHA256]::Create()
        $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Theme.ToLowerInvariant())), 0, 6).Replace('-', '')
        $sha.Dispose()
        $copy = Join-Path $folder "$hash.theme.json"
        $config = Join-Path $folder "$hash.json"

        # A broken theme leaves the same empty name as the built-in one. Then the
        # user's prompt shows an error, and that must stay visible.
        if (-not $Theme -and (Test-PromptBroken)) { return }

        # The program is part of the stamp: a new version brings a new default theme.
        $stamp = "1|$(Get-ThemeStamp $Theme)|$(Get-ThemeStamp $global:_ompExecutable)"
        # A theme on the web can change without a sign here, so look once a day.
        if ($Theme -like 'https://*') { $stamp += "|$(Get-Date -Format 'yyyyMMdd')" }
        # The lock: another window may be writing or checking these files right now.
        $saved = Invoke-SettingsLock { if ([IO.File]::Exists($copy)) { Read-PromptFile $config } }
        if ($saved -and ($saved | ConvertFrom-Json).terminalai -ceq $stamp) { return $config }

        # Export understands every kind of theme (JSON, YAML, TOML, web, built-in,
        # and themes that extend others) and gives us one complete JSON file.
        $text = Invoke-OhMyPosh 'config export --format json' $Theme
        if (-not $text -or $text -cmatch ('"template":\s*" ' + $script:BrokenTheme)) { return }
        $blocks = @(($text | ConvertFrom-Json).blocks)
        # The line with the folder is the main line. Without one, the first left block.
        $left = @(1..$blocks.Count | Where-Object { $blocks[$_ - 1].type -eq 'prompt' -and $blocks[$_ - 1].alignment -eq 'left' -and $blocks[$_ - 1].segments })
        $index = @($left | Where-Object { @($blocks[$_ - 1].segments | ForEach-Object { $_.type }) -contains 'path' }) + $left | Select-Object -First 1
        if (-not $index) { return }

        # Edits to a parent theme leave no trace in the theme's own date, so a
        # stamp that never matches makes every new window look again.
        if ($Theme -and $Theme -notlike 'https://*' -and [IO.File]::ReadAllText($Theme) -match '\bextends\b') { $stamp = "extends|$stamp" }
        $segment = [ordered]@{
            type                 = 'text'
            alias                = 'TerminalAI'
            style                = 'plain'
            background           = 'transparent'
            foreground           = '#7d8894'
            foreground_templates = @('{{ if eq .Env.TERMINALAI_STATUS "on" }}#8fd19e{{ end }}')
            # Other shells started from this window inherit the config, not the AI.
            template             = '{{ if and .Env.TERMINALAI_STATUS (eq .Shell "pwsh") }} ' + [char]0x25CF + ' AI{{ end }}'
        }
        $block = [ordered]@{ type = 'prompt'; alignment = 'left'; index = $index; segments = @($segment) }
        $new = [ordered]@{ version = 4; terminalai = $stamp; extends = $copy; blocks = @($block) } | ConvertTo-Json -Depth 8
        Invoke-SettingsLock {
            # Several windows that open together all get here. The first one writes.
            if ((Read-PromptFile $config) -ceq $new -and (Read-PromptFile $copy) -ceq $text) { return $config }
            Save-PromptFile $copy $text
            Save-PromptFile $config $new

            # Better no status than a damaged prompt: use it only if it really shows up.
            $shown = Invoke-OhMyPosh 'print primary --shell pwsh --terminal-width 200' $config
            if ("$shown".Contains([char]0x25CF + ' AI')) { return $config }
            [IO.File]::Delete($config)
        }
    }
    catch { $null = $_ }
}

function Set-PromptSession {
    # Makes Oh My Posh use this theme from the next prompt on.
    param([string]$Theme, [string]$Session)
    if (-not $Session) { $Session = [guid]::NewGuid().ToString() }
    $env:POSH_CONFIG = $Theme
    $env:POSH_SESSION_ID = $Session
    Stop-PromptServer
}

function Stop-PromptServer {
    # Streaming themes in PowerShell 7 are drawn by a background process that
    # belongs to one session. Let it go the way Oh My Posh itself recycles it;
    # the next prompt starts a new one.
    $state = $global:_ompStreamingState
    if ($state -and $state.ServeProcess) {
        try {
            $state.StdIn.WriteLine('{"command":"quit"}')
            $state.StdIn.Write([char]0)
            $state.StdIn.Flush()
        }
        catch { $null = $_ }
        $state.ServeProcess = $null
    }
}

function Repair-PromptSession {
    # A program started from one of our windows passes our config on to its own
    # terminals. If the config was deleted since, "oh-my-posh init" starts there
    # with an error and an empty theme name. So give them the user's theme.
    if ($env:POSH_CONFIG -or -not $env:TERMINALAI_STATUS -or -not (Test-PromptActive)) { return }
    try { if (Test-PromptBroken) { Set-PromptSession "$env:TERMINALAI_THEME" } } catch { $null = $_ }
    $env:TERMINALAI_THEME = $env:TERMINALAI_STATUS = $null   # either way, our config is not in use here
}

function Sync-PromptStatus {
    # Runs before every prompt, so it only compares a few strings and one file
    # date unless something really changed.
    param([bool]$Enabled, [bool]$On)
    if (-not $Enabled) {
        if ($env:TERMINALAI_STATUS) { Reset-PromptStatus }
        return
    }
    if (-not (Test-PromptActive)) { return }
    Repair-PromptSession
    $ours = ($env:POSH_CONFIG -and $env:POSH_CONFIG -ceq $script:ActiveConfig) -or (Test-PromptConfig)
    $theme = if ($ours) { "$env:TERMINALAI_THEME" } else { "$env:POSH_CONFIG" }
    # A network folder that is out of reach would block every prompt for 20
    # seconds. Edits to a theme there show up in the next window.
    $stamp = Get-ThemeStamp $theme -LocalOnly
    if ($stamp -cne $script:FailedTheme -and -not ($ours -and $stamp -ceq $script:ActiveTheme)) {
        $config = New-PromptConfig $theme
        if ($config) {
            # The user's session remembers the theme as it was, so after an edit
            # there is no way back to it.
            $script:OldSession = if (-not $ours) { $env:POSH_SESSION_ID }
            Set-PromptSession $config
            $env:TERMINALAI_THEME = $theme
            $script:ActiveTheme = $stamp
            $script:ActiveConfig = $config
            $script:FailedTheme = $null
            $ours = $true
        }
        else { $script:FailedTheme = $stamp }   # do not try again until the theme changes
    }
    if (-not $ours) { return }
    $status = if ($On) { 'on' } else { 'off' }
    if ($env:TERMINALAI_STATUS -cne $status) { $env:TERMINALAI_STATUS = $status }
}

function Reset-PromptStatus {
    # Puts the user's own theme and session back in this window.
    Repair-PromptSession
    if (Test-PromptConfig) { Set-PromptSession "$env:TERMINALAI_THEME" $script:OldSession }
    if ($env:TERMINALAI_THEME) { $env:TERMINALAI_THEME = $null }
    if ($env:TERMINALAI_STATUS) { $env:TERMINALAI_STATUS = $null }
    $script:ActiveTheme = $script:ActiveConfig = $script:FailedTheme = $script:OldSession = $null
}

function Remove-PromptFolder {
    # Deletes only files we generated, and the folder if nothing else is in it.
    $folder = Get-PromptFolder
    if (-not [IO.Directory]::Exists($folder)) { return }
    foreach ($file in [IO.Directory]::GetFiles($folder)) {
        if ([IO.Path]::GetFileName($file) -match '^[0-9A-F]{12}(\.theme)?\.json(\.\d+\.tmp)?$') { Remove-Item -LiteralPath $file -Force -ErrorAction Ignore }
    }
    try { [IO.Directory]::Delete($folder) } catch { $null = $_ }
}

# ------------------------------------------------ terminalai ohmyposh <on or off>
# Oh My Posh stays loaded while it is off. It is only not asked for a prompt, so
# nothing starts, no profile changes, and it is back at the very next prompt.

$script:PlainPrompt = $null     # what to put back when Oh My Posh returns

function Test-OhMyPoshRunning {
    # True when this window started Oh My Posh. The second variable is for
    # "async" themes, which load at the first prompt.
    $null -ne $global:_ompExecutable -or $null -ne $global:_ompOriginalPromptFunction
}

function Get-PlainPrompt {
    # The prompt of PowerShell itself. Oh My Posh tells Python not to show the
    # active venv, so that is up to us, unless the venv keeps the old prompt in
    # this function: then it shows its name itself.
    $venv = if ($function:global:_OLD_VIRTUAL_PROMPT) { '' } elseif ($env:VIRTUAL_ENV_PROMPT) { $env:VIRTUAL_ENV_PROMPT.Trim(' ()') } elseif ($env:VIRTUAL_ENV) { [IO.Path]::GetFileName($env:VIRTUAL_ENV) }
    "$(if ($venv) { "($venv) " })PS $($ExecutionContext.SessionState.Path.CurrentLocation)$('>' * ($global:NestedPromptLevel + 1)) "
}

function Switch-PlainPrompt {
    # Runs before every prompt. $true means: draw the plain prompt.
    param([bool]$On)
    $plain = -not $On -and (Test-OhMyPoshRunning)
    if ($plain -and -not $script:PlainPrompt) { Enter-PlainPrompt }
    elseif (-not $plain -and $script:PlainPrompt) { Exit-PlainPrompt }
    $plain
}

function Enter-PlainPrompt {
    # Takes back what Oh My Posh changed in PSReadLine, the way its own module
    # does when it is removed.
    $script:PlainPrompt = @{}
    Stop-PromptServer
    if (-not (Get-Module PSReadLine)) { return }
    $options = Get-PSReadLineOption
    foreach ($name in 'ContinuationPrompt', 'PromptText', 'ExtraPromptLineCount') { $script:PlainPrompt[$name] = $options.$name }
    $options.ExtraPromptLineCount = 0
    $module = Get-Module oh-my-posh-core
    if (-not $module) { return }
    $own = & $module { @{ ContinuationPrompt = $script:OriginalContinuationPrompt; PromptText = $script:OriginalPromptText } }
    if ($own.ContinuationPrompt) { $options.ContinuationPrompt = $own.ContinuationPrompt }
    $options.PromptText = $own.PromptText
    # Tooltips start Oh My Posh while the user types.
    if (@(Get-PSReadLineKeyHandler).Function -contains 'OhMyPoshSpaceKeyHandler') {
        $script:PlainPrompt.Tooltips = $true
        Set-PSReadLineKeyHandler -Key Spacebar -Function SelfInsert
        Set-PSReadLineKeyHandler -Key Backspace -Function BackwardDeleteChar
    }
}

function Exit-PlainPrompt {
    $saved = $script:PlainPrompt
    $script:PlainPrompt = $null
    if ($saved.Count) {
        $options = Get-PSReadLineOption
        foreach ($name in 'ContinuationPrompt', 'PromptText', 'ExtraPromptLineCount') { $options.$name = $saved[$name] }
    }
    $module = Get-Module oh-my-posh-core
    if (-not $module) { return }
    if ($saved.Tooltips) { & $module { Enable-PoshTooltips } }
    # Enter asked for a small "transient" prompt that was never drawn. Without
    # this, the first prompt would be that one.
    & $module { $script:TransientPrompt = $false }
}

# --------------------------------------------- terminalai integration <command>

function Get-IntegrationState {
    if (-not (Test-PromptActive) -and -not (Find-OhMyPosh)) { return 'missing' }
    if ((Read-Settings).ohMyPosh) { 'on' } else { 'off' }
}

function Install-Integration {
    param([bool]$On = $true)
    $wasOn = (Read-Settings).ohMyPosh
    $active = Test-PromptActive
    if (-not $active -and $global:_ompExecutable) {
        # Running here, but older than version 30.
        Write-Host (Get-Message 'ompThemeFailed') -ForegroundColor Yellow
        return
    }
    if (-not $active) {
        $paths = @(Get-ProfilePath)
        $current = if ($PSVersionTable.PSVersion.Major -ge 6) { $paths[-1] } else { $paths[0] }
        if (-not (Find-OhMyPosh)) {
            Write-Host (Get-Message 'ompNotInstalled')
            if (-not (Confirm-Choice (Get-Message 'ompAsk') $false)) { return }
            Write-Host (Get-Message 'ompInstalling')
            if (-not (Install-OhMyPosh)) { Write-Host (Get-Message 'ompInstallFailed') -ForegroundColor Yellow; return }
            Write-Host (Get-Message 'ompInstalled') -ForegroundColor Green
        }
        elseif ($paths | Where-Object { Test-OhMyPoshSetUp $_ }) {
            # The user chose where Oh My Posh starts, so do not add it to another PowerShell.
            $paths = @($current)
        }
        foreach ($path in $paths) {
            try { if (Add-OhMyPoshProfile -Path $path -ThemePath (Join-Path $PSScriptRoot 'theme.omp.json')) { Write-Host (Get-Message 'ompConfigured' $path) -ForegroundColor Green } }
            catch { Write-Host (Get-Message 'profileFailed' $path $_.Exception.Message) -ForegroundColor Yellow }
        }
        if (-not (Test-OhMyPoshSetUp $current -Ours)) {
            # Nothing starts it here, so there will be no prompt to show the status in.
            Write-Host (Get-Message 'ompThemeFailed') -ForegroundColor Yellow
            return
        }
    }
    try { Save-Setting ohMyPosh $true }
    catch { Write-Host (Get-Message 'settingsNotSaved' $_.Exception.Message) -ForegroundColor Yellow; return }
    if (-not $active) { Write-Host (Get-Message 'ompOnNextWindow') -ForegroundColor Green; return }
    $script:FailedTheme = $null
    Sync-PromptStatus -Enabled $true -On $On
    if (Test-PromptConfig) { Write-Host (Get-Message 'ompOn') -ForegroundColor Green; return }
    Write-Host (Get-Message 'ompThemeFailed') -ForegroundColor Yellow
    # Nothing is shown, so do not say it is on.
    try { if (-not $wasOn) { Save-Setting ohMyPosh $false } }
    catch { Write-Host (Get-Message 'settingsNotSaved' $_.Exception.Message) -ForegroundColor Yellow }
}

function Uninstall-Integration {
    $wasOn = (Read-Settings).ohMyPosh
    try { if ($wasOn) { Save-Setting ohMyPosh $false } }
    catch { Write-Host (Get-Message 'settingsNotSaved' $_.Exception.Message) -ForegroundColor Yellow; return }
    Reset-PromptStatus
    Remove-PromptFolder
    if ($wasOn) { Write-Host (Get-Message 'ompOff') -ForegroundColor Green }
    else { Write-Host (Get-Message 'ompAlreadyOff') }
}
