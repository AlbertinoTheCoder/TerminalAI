# Shared by the module, install.ps1 and uninstall.ps1: settings, languages,
# questions and byte-safe profile edits. Only functions, nothing runs on load.
# Keep this file ASCII-only: Windows PowerShell 5.1 misreads UTF-8 without a BOM.

# ------------------------------------------------------------------- settings

function Get-SettingsPath {
    if ($env:TERMINALAI_SETTINGS) { return $env:TERMINALAI_SETTINGS }   # used by the tests
    "$env:LOCALAPPDATA\TerminalAI\settings.json"
}

function Invoke-SettingsLock {
    # Runs $Action, with any further arguments, while no other window of ours is saving.
    param([scriptblock]$Action)
    # ::new, because the first New-Object in a window takes 100 ms.
    $mutex = [Threading.Mutex]::new($false, 'Local\TerminalAI.Settings')
    $owned = $false
    try {
        try { $owned = $mutex.WaitOne(3000) } catch [Threading.AbandonedMutexException] { $owned = $true }
        & $Action @args
    }
    finally {
        if ($owned) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Invoke-Retry {
    # A backup, sync or antivirus program may hold a file for a moment.
    param([scriptblock]$Action)
    for ($try = 1; $true; $try++) {
        try { return (& $Action) }
        catch {
            if ($try -eq 10) { throw }
            Start-Sleep -Milliseconds 25
        }
    }
}

function Read-SettingsText {
    # The text of the settings file, or nothing when there is no file. Throws
    # when there is one that cannot be read.
    $path = Get-SettingsPath
    $read = {
        if ([IO.File]::Exists($path)) {
            # Shares everything, so that reading never stops another window from saving.
            $file = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete')
            try { [IO.StreamReader]::new($file).ReadToEnd() } finally { $file.Dispose() }
        }
    }
    try { $text = & $read } catch { $text = $null }
    if ($text) { return $text }
    # The file is gone or locked for a moment while another window saves. Only
    # what is seen while nobody saves counts.
    Invoke-SettingsLock { Invoke-Retry $read }
}

function Read-Settings {
    # Always returns every setting. A missing or damaged file means defaults.
    # A file that cannot be read may say "off", so that is the answer then, or an
    # error with -Strict.
    # Our own flat file, so a pattern will do: ConvertFrom-Json takes 70 ms the
    # first time in 5.1, and this runs whenever a window opens.
    [Diagnostics.CodeAnalysis.SuppressMessage('PSUseSingularNouns', '')]
    param([switch]$Strict)
    $settings = @{ enabled = $true; language = 'auto'; ohMyPosh = $false; ohMyPoshAsked = $false; ohMyPoshPrompt = $true }
    try { $text = Read-SettingsText }
    catch {
        if ($Strict) { throw }
        $text = ''
        $settings.enabled = $false
    }
    foreach ($name in @($settings.Keys)) {
        if ($settings[$name] -is [bool]) {
            if ($text -match "`"$name`"\s*:\s*(true|false)\b") { $settings[$name] = $Matches[1] -eq 'true' }
        }
        elseif ($text -match "`"$name`"\s*:\s*`"([^`"]*)`"") { $settings[$name] = $Matches[1] }
    }
    $settings
}

function Save-Setting {
    # Changes one setting. Safe when two windows save at the same moment, and a
    # crash can never leave half a file. Throws when it could not be saved.
    param([string]$Name, $Value)
    $ErrorActionPreference = 'Stop'
    Invoke-SettingsLock $Name $Value -Action {
        param($Name, $Value)
        $path = Get-SettingsPath
        $settings = Read-Settings -Strict   # never save defaults over settings we could not read
        $settings[$Name] = $Value
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        $temp = "$path.$PID.tmp"
        try {
            [IO.File]::WriteAllText($temp, ($settings | ConvertTo-Json))
            Invoke-Retry {
                if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp, $path, [NullString]::Value) }
                else { [IO.File]::Move($temp, $path) }
            }
        }
        finally { [IO.File]::Delete($temp) }
    }
    # Two changes can get the same write time, so the module must not go by that.
    $script:SettingsStamp = $null
}

# ------------------------------------------------------------------ languages
# A language is one file: lang\<code>.json. Its keys are the same as en.json;
# anything missing falls back to English.

function Get-Language {
    # Every language that has a file, as Code, Name and Aliases.
    param([string]$Directory)
    foreach ($file in [IO.Directory]::GetFiles($Directory, '*.json')) {
        $data = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        [pscustomobject]@{ Code = [IO.Path]::GetFileNameWithoutExtension($file); Name = $data.languageName; Aliases = @($data.languageAliases) }
    }
}

function Resolve-Language {
    # 'auto', a code ("it", "it-IT") or a name ("italiano") to a code.
    # Unknown names return nothing; an unknown system language means English.
    param([string]$Name, [string]$Directory)
    $languages = @(Get-Language $Directory)
    if (-not $Name -or $Name -eq 'auto') {
        $system = (Get-UICulture).TwoLetterISOLanguageName
        if ($languages.Code -contains $system) { return $system }
        return 'en'
    }
    $short = ($Name -split '[-_]')[0]
    foreach ($language in $languages) {
        if ($Name -eq $language.Name -or $language.Aliases -contains $Name -or $language.Code -eq $short) { return $language.Code }
    }
}

function Import-Message {
    # Returns the texts of one language as a hashtable, on top of English.
    # Keep the result in a variable called $Messages; Get-Message finds it there.
    param([string]$Directory, [string]$Language)
    $table = @{}
    foreach ($code in @('en', $Language) | Select-Object -Unique) {
        $path = Join-Path $Directory "$code.json"
        if (-not $code -or -not [IO.File]::Exists($path)) { continue }
        # ReadAllText is always UTF-8, also in 5.1 and without a BOM.
        foreach ($property in ([IO.File]::ReadAllText($path) | ConvertFrom-Json).PSObject.Properties) { $table[$property.Name] = $property.Value }
    }
    $table
}

function Get-Message {
    # Get-Message 'key' value0 value1 ...   fills {0}, {1} ... in the text.
    param([string]$Key)
    $text = $Messages[$Key]
    if ($null -eq $text) { return "[$Key]" }
    if ($args.Count) { return $text -f $args }
    $text
}

# ------------------------------------------------------------------ questions

function Test-Interactive {
    # False in CI, scheduled tasks and "powershell -NonInteractive".
    if ([Console]::IsInputRedirected -or -not [Environment]::UserInteractive) { return $false }
    -not ([Environment]::GetCommandLineArgs() -match '^-noni')
}

function Confirm-Choice {
    # Asks a yes/no question until the answer is clear. Enter, or nobody there
    # to answer, means the default.
    param([string]$Question, [bool]$Default)
    if (-not (Test-Interactive)) { return $Default }
    while ($true) {
        $answer = "$(Read-Host "$Question $(Get-Message $(if ($Default) { 'askYes' } else { 'askNo' }))")".Trim()
        if (-not $answer) { return $Default }
        if ($answer -match "^($(Get-Message 'yesWords'))$") { return $true }
        if ($answer -match "^($(Get-Message 'noWords'))$") { return $false }
    }
}

# ------------------------------------------------------------- profile edits

function Edit-ProfileFile {
    # Runs $Change on the profile text and saves the result. Everything else in
    # the file survives byte for byte, and the old file is backed up first.
    # Returns the backup path, '' for a new file, or $null when nothing changed.
    # Throws when the file could not be changed.
    param([string]$Path, [scriptblock]$Change)
    $ErrorActionPreference = 'Stop'   # never go on without a backup, or as if it was saved
    $exists = [IO.File]::Exists($Path)
    [byte[]]$bytes = @()
    if ($exists) { $bytes = [IO.File]::ReadAllBytes($Path) }
    # Latin-1 maps every byte to one character and back, so ANSI and UTF-8
    # profiles survive unchanged. UTF-16 needs its real encoding.
    $encoding = [Text.Encoding]::GetEncoding(28591)
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { $encoding = [Text.Encoding]::Unicode }
    elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) { $encoding = [Text.Encoding]::BigEndianUnicode }
    $old = $encoding.GetString($bytes)
    $new = [string](& $Change $old)
    if ($new -ceq $old) { return $null }
    $backup = ''
    if (-not $exists) { $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path)) }
    # Opened before the backup, so a profile that cannot be written gets none.
    $file = [IO.File]::Open($Path, 'OpenOrCreate', 'Write', 'Read')
    try {
        if ($exists) {
            $backup = "$Path.terminalai-backup-$(Get-Date -Format 'yyyyMMdd-HHmmss-fff')"
            [IO.File]::Copy($Path, $backup, $false)
        }
        $bytes = $encoding.GetBytes($new)
        $file.SetLength(0)
        $file.Write($bytes, 0, $bytes.Length)
    }
    finally { $file.Dispose() }
    $backup
}

function Remove-MarkedBlock {
    # Removes "# >>> Name >>>" to "# <<< Name <<<". A match never crosses a second
    # start marker, so a damaged block cannot take the user's own lines with it.
    param([string]$Text, [string]$Name)
    $n = [regex]::Escape($Name)
    [regex]::Replace($Text, "(?s)# >>> $n >>>(?:(?!# >>> $n >>>).)*?# <<< $n <<<(\r?\n)?", '')
}

function Add-MarkedBlock {
    # Puts the block at the end of the text, replacing an earlier copy.
    param([string]$Text, [string]$Name, [string]$Body)
    $Text = Remove-MarkedBlock $Text $Name
    if ($Text -and $Text -notmatch '\n\z') { $Text += "`r`n" }
    $Text + "# >>> $Name >>>`r`n$Body`r`n# <<< $Name <<<`r`n"
}
