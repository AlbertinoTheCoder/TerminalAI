# Pester 5+. The settings file, the languages and the profile edits that the
# module, the installer and the uninstaller share. Works in temp folders only.

BeforeAll {
    $script:Source = Join-Path (Split-Path $PSScriptRoot) 'src'
    . (Join-Path $Source 'Common.ps1')
    $script:OldSettings = $env:TERMINALAI_SETTINGS
    $script:Full = '{"enabled":false,"language":"it","ohMyPosh":true,"ohMyPoshAsked":true}'

    function New-SettingsFile([string]$Text) {
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:TERMINALAI_SETTINGS = Join-Path $folder 'settings.json'
        if ($Text) {
            $null = New-Item -ItemType Directory $folder
            [IO.File]::WriteAllText($env:TERMINALAI_SETTINGS, $Text)
        }
    }

    function New-ProfileFile([byte[]]$Bytes) {
        $path = Join-Path $TestDrive "$([guid]::NewGuid().ToString('N'))\profile.ps1"
        $null = New-Item -ItemType Directory (Split-Path $path)
        [IO.File]::WriteAllBytes($path, $Bytes)
        $path
    }
}

AfterAll { $env:TERMINALAI_SETTINGS = $OldSettings }

Describe 'Settings' {
    It 'starts with TerminalAI on and the language of Windows' {
        New-SettingsFile
        $settings = Read-Settings
        $settings.enabled | Should -BeTrue
        $settings.language | Should -Be 'auto'
        $settings.ohMyPosh | Should -BeFalse
    }

    It 'changes one setting and keeps the others' {
        New-SettingsFile $Full
        Save-Setting language 'en'
        $settings = Read-Settings
        $settings.language | Should -Be 'en'
        $settings.enabled | Should -BeFalse
        $settings.ohMyPosh | Should -BeTrue
        $settings.ohMyPoshAsked | Should -BeTrue
    }

    It 'survives a damaged file' {
        New-SettingsFile '{{{'
        (Read-Settings).enabled | Should -BeTrue
        Save-Setting enabled $false
        (Read-Settings).enabled | Should -BeFalse
    }

    It 'never turns itself on, or saves over the file, when it cannot be read' {
        New-SettingsFile $Full
        $lock = [IO.File]::Open($env:TERMINALAI_SETTINGS, 'Open', 'ReadWrite', 'None')
        try {
            (Read-Settings).enabled | Should -BeFalse
            { Read-Settings -Strict } | Should -Throw
            { Save-Setting language 'en' } | Should -Throw
        }
        finally { $lock.Dispose() }
        [IO.File]::ReadAllText($env:TERMINALAI_SETTINGS) | Should -Be $Full
        @(Get-ChildItem (Split-Path $env:TERMINALAI_SETTINGS)).Count | Should -Be 1
    }

    It 'loses nothing when several windows save at once' {
        New-SettingsFile $Full
        $shell = (Get-Process -Id $PID).Path
        $code = ". '$Source\Common.ps1'; foreach (`$i in 1..15) { Save-Setting {0} {1} }"
        $windows = foreach ($save in @('language', "'en'"), @('ohMyPosh', '$false'), @('ohMyPoshAsked', '$false')) {
            $command = $code.Replace('{0}', $save[0]).Replace('{1}', $save[1])
            $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
            Start-Process $shell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded -PassThru -WindowStyle Hidden
        }
        while (@($windows | Where-Object { -not $_.HasExited }).Count) { (Read-Settings).enabled | Should -BeFalse }
        $settings = Read-Settings
        "$($settings.enabled) $($settings.language) $($settings.ohMyPosh) $($settings.ohMyPoshAsked)" | Should -Be 'False en False False'
    }
}

Describe 'Languages' {
    BeforeAll { $script:Texts = Join-Path $Source 'lang' }

    It 'understands <Name>' -ForEach @(
        @{ Name = 'it'; Code = 'it' }, @{ Name = 'it-IT'; Code = 'it' }, @{ Name = 'Italiano'; Code = 'it' }
        @{ Name = 'italian'; Code = 'it' }, @{ Name = 'ENGLISH'; Code = 'en' }, @{ Name = 'inglese'; Code = 'en' }, @{ Name = 'klingon'; Code = $null }
    ) { Resolve-Language $Name $Texts | Should -Be $Code }

    It 'follows Windows, or uses English for a language it does not know' {
        Mock Get-UICulture { [Globalization.CultureInfo]'it-CH' }
        Resolve-Language 'auto' $Texts | Should -Be 'it'
        Mock Get-UICulture { [Globalization.CultureInfo]'fr-FR' }
        Resolve-Language 'auto' $Texts | Should -Be 'en'
    }

    It 'has every text, with the same placeholders, in every language' {
        $english = [IO.File]::ReadAllText("$Texts\en.json") | ConvertFrom-Json
        foreach ($file in Get-ChildItem $Texts -Filter *.json) {
            $other = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json
            Compare-Object @($english.PSObject.Properties.Name) @($other.PSObject.Properties.Name) | Should -BeNullOrEmpty
            foreach ($text in $english.PSObject.Properties) {
                $marks = { param($value) (@([regex]::Matches("$value", '\{\d\}') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ' ') }
                if ($text.Name -notin 'installWords', 'missingWords') { & $marks $other.($text.Name) | Should -Be (& $marks $text.Value) -Because "$($file.Name) $($text.Name)" }
            }
        }
    }

    It 'shows a missing text in English' {
        $folder = Join-Path $TestDrive 'lang'
        $null = New-Item -ItemType Directory $folder
        [IO.File]::WriteAllText("$folder\en.json", '{"a":"one","b":"two {0}"}')
        [IO.File]::WriteAllText("$folder\xx.json", '{"a":"uno"}')
        $script:Messages = Import-Message $folder 'xx'
        Get-Message 'a' | Should -Be 'uno'
        Get-Message 'b' 'x' | Should -Be 'two x'
    }

    It 'knows Italian words for installing and for a missing module' {
        $italian = Import-Message $Texts 'it'
        foreach ($text in 'Prova a installarlo.', 'Devi reinstallarlo.', 'Scaricalo dal sito.', 'I pacchetti vanno installati.') { $text | Should -Match $italian.installWords }
        foreach ($text in 'Carica il modulo.', 'Lo stallo del processo.', 'Lo scarico della memoria.') { $text | Should -Not -Match $italian.installWords }
        'nessun file di modulo valido trovato' | Should -Match $italian.missingWords
        'Impossibile trovare il percorso C:\moduli\x' | Should -Not -Match $italian.missingWords
    }
}

Describe 'Profile edits' {
    It 'keeps every other byte and makes a backup' {
        $before = [byte[]](0xEF, 0xBB, 0xBF, 0x23, 0xE8, 0x0A, 0x31, 0x0D, 0x0A)
        $path = New-ProfileFile $before
        $backup = Edit-ProfileFile $path { param($text) Add-MarkedBlock $text 'Test' 'hello' }
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($backup)) | Should -Be ([Convert]::ToBase64String($before))
        [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path)) | Should -Match '# >>> Test >>>\r\nhello\r\n# <<< Test <<<'
        $null = Edit-ProfileFile $path { param($text) Remove-MarkedBlock $text 'Test' }
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -Be ([Convert]::ToBase64String($before))
    }

    It 'says when nothing changed, and when the file is new' {
        $path = New-ProfileFile ([byte[]](0x31))
        Edit-ProfileFile $path { param($text) $text } | Should -Be $null
        $new = Join-Path (Split-Path $path) 'sub\new.ps1'
        Edit-ProfileFile $new { 'x' } | Should -BeExactly ''
        [IO.File]::ReadAllText($new) | Should -Be 'x'
    }

    It 'stops at a read-only profile without leaving a backup' {
        $path = New-ProfileFile ([byte[]](0x31))
        (Get-Item $path).IsReadOnly = $true
        $ErrorActionPreference = 'Continue'   # the function must not depend on its caller
        { Edit-ProfileFile $path { param($text) "$text#" } } | Should -Throw
        @(Get-ChildItem (Split-Path $path)).Count | Should -Be 1
        (Get-Item $path).IsReadOnly = $false
    }

    It 'never takes the lines after a damaged block' {
        $text = "# >>> Test >>>`r`nmine`r`n# >>> Test >>>`r`nours`r`n# <<< Test <<<`r`nmine too`r`n"
        Remove-MarkedBlock $text 'Test' | Should -Be "# >>> Test >>>`r`nmine`r`nmine too`r`n"
    }
}
