# Pester 5+. Uses throwaway folders and profiles; the real ones are never touched.

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot
    $script:Latin1 = [Text.Encoding]::GetEncoding(28591)
    function Install { & (Join-Path $Root 'install.ps1') -InstallDir $Dir -ProfilePath $Profile1 -SkipOllama 6> $null }
    function Uninstall { & (Join-Path $Root 'uninstall.ps1') -InstallDir $Dir -ProfilePath $Profile1 6> $null }
    function Get-Backup { @(Get-ChildItem (Split-Path $Profile1) -Filter '*.terminalai-backup-*' -ErrorAction Ignore) }
}

Describe 'Install and uninstall' {
    BeforeEach {
        $script:Case = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:Dir = Join-Path $Case "it's here\TerminalAI"
        $script:Profile1 = Join-Path $Case 'docs\profile.ps1'
        $null = New-Item -ItemType Directory (Split-Path $Profile1) -Force
    }

    It 'round-trips a <Name> profile byte for byte' -ForEach @(
        @{ Name = 'UTF-8'; Encoding = (New-Object Text.UTF8Encoding $false) }
        @{ Name = 'UTF-8 with BOM'; Encoding = (New-Object Text.UTF8Encoding $true) }
        @{ Name = 'UTF-16'; Encoding = [Text.Encoding]::Unicode }
        @{ Name = 'ANSI'; Encoding = [Text.Encoding]::GetEncoding(28591) }
    ) {
        $text = "# caff" + [char]0xE8 + "`r`nSet-Alias ll Get-ChildItem`r`n"
        [IO.File]::WriteAllText($Profile1, $text, $Encoding)
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($Profile1))
        Install
        [IO.File]::ReadAllText($Profile1, $Encoding) | Should -Match 'Import-Module'
        [IO.File]::ReadAllText($Profile1, $Encoding) | Should -Match ('caff' + [char]0xE8)
        [Convert]::ToBase64String([IO.File]::ReadAllBytes((Get-Backup)[0].FullName)) | Should -Be $before
        Uninstall
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($Profile1)) | Should -Be $before
        Test-Path $Dir | Should -BeFalse
    }

    It 'can run twice without a second block or a needless backup' {
        [IO.File]::WriteAllText($Profile1, "'hi'`r`n")
        Install
        $first = [IO.File]::ReadAllText($Profile1)
        Install
        [IO.File]::ReadAllText($Profile1) | Should -Be $first
        (Get-Backup).Count | Should -Be 1
    }

    It 'replaces the TerminalErrorAI prototype line and nothing else' {
        [IO.File]::WriteAllText($Profile1, "'a'`r`n. `"`$env:LOCALAPPDATA\TerminalErrorAI\hook.ps1`"`r`n'b'`r`n")
        Install
        $text = [IO.File]::ReadAllText($Profile1)
        $text | Should -Not -Match 'TerminalErrorAI'
        $text | Should -Match "^'a'\r\n'b'\r\n# >>> TerminalAI"
    }

    It 'never joins lines around the block' {
        [IO.File]::WriteAllText($Profile1, "'no newline at end'")
        Install
        [IO.File]::AppendAllText($Profile1, "'added later'`r`n")
        Uninstall
        [IO.File]::ReadAllText($Profile1) | Should -Be "'no newline at end'`r`n'added later'`r`n"
    }

    It 'keeps your lines when an old block lost its end marker' {
        $mine = "'a'`r`n# >>> TerminalAI >>>`r`nfunction Keep-Me { 1 }`r`n"
        [IO.File]::WriteAllText($Profile1, $mine)
        Install
        Install
        [IO.File]::ReadAllText($Profile1) | Should -Match 'Keep-Me'
        Uninstall
        [IO.File]::ReadAllText($Profile1) | Should -Be $mine
    }

    It 'handles an empty profile' {
        [IO.File]::WriteAllText($Profile1, '')
        Install
        [IO.File]::ReadAllText($Profile1) | Should -Match '^# >>> TerminalAI'
        Uninstall
        (Get-Item $Profile1).Length | Should -Be 0
    }

    It 'creates a missing profile that loads the module in a new shell' {
        Remove-Item (Split-Path $Profile1) -Recurse
        Install
        $shell = (Get-Process -Id $PID).Path
        & $shell -NoProfile -ExecutionPolicy Bypass -Command ". '$($Profile1.Replace("'", "''"))'; (Get-Module TerminalAI).Name" | Should -Be 'TerminalAI'
        (Get-Backup).Count | Should -Be 0
    }

    It 'leaves files it does not own in the install folder' {
        Install
        Set-Content (Join-Path $Dir 'notes.txt') 'mine'
        Uninstall
        (Get-ChildItem $Dir).Name | Should -Be 'notes.txt'
    }

    It 'does not touch the profile when a download fails' {
        [IO.File]::WriteAllText($Profile1, "'hi'")
        $copy = Join-Path $Case 'install.ps1'   # alone in a folder, so it must download
        Copy-Item (Join-Path $Root 'install.ps1') $copy
        { & $copy -InstallDir $Dir -ProfilePath $Profile1 -SkipOllama -SourceUrl 'http://127.0.0.1:9' 6> $null } | Should -Throw
        [IO.File]::ReadAllText($Profile1) | Should -Be "'hi'"
        Test-Path $Dir | Should -BeFalse
    }
}
