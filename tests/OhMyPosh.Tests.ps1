# Pester 5+. A tiny stand-in plays Oh My Posh, so these tests need neither the
# program nor a network. Point TERMINALAI_TEST_OMP to a real oh-my-posh.exe to
# run the last group too. Real profiles and settings are never touched.

BeforeDiscovery { $script:RealOmp = $env:TERMINALAI_TEST_OMP }

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot
    . (Join-Path $Root 'src\Common.ps1')
    . (Join-Path $Root 'src\OhMyPosh.ps1')
    $script:Messages = Import-Message (Join-Path $Root 'src\lang') 'en'
    $script:Shell = (Get-Process -Id $PID).Path
    $script:Dot = [char]0x25CF + ' AI'
    $script:EnvNames = 'TERMINALAI_SETTINGS', 'TERMINALAI_OMP', 'TERMINALAI_THEME', 'TERMINALAI_STATUS', 'POSH_CONFIG', 'POSH_SESSION_ID', 'LOCALAPPDATA', 'OMP_CACHE_DIR'
    $script:OldEnv = @{}
    foreach ($name in $EnvNames) { $OldEnv[$name] = [Environment]::GetEnvironmentVariable($name) }

    # Prints the file next to it that fits the first argument, and logs the call.
    $script:Fake = Join-Path $TestDrive 'fake\oh-my-posh.exe'
    $null = New-Item -ItemType Directory (Split-Path $Fake)
    [IO.File]::WriteAllText("$Fake.cs", @'
using System; using System.IO;
class Fake {
    static void Main(string[] a) {
        string dir = AppDomain.CurrentDomain.BaseDirectory, theme = Environment.GetEnvironmentVariable("POSH_CONFIG");
        try { File.AppendAllText(dir + "log.txt", string.Join(" ", a) + " <" + theme + ">\n"); }
        catch (IOException) { }   // another window is logging
        string file = dir + a[0] + ".txt";
        if (a[0] == "print" && string.IsNullOrEmpty(theme)) file = dir + "own.txt";
        // A session that started with an error keeps showing it, whatever its theme is now.
        if (Environment.GetEnvironmentVariable("POSH_SESSION_ID") == "broken-session") file = dir + "broken.txt";
        if (!File.Exists(file)) return;
        byte[] data = File.ReadAllBytes(file);
        using (Stream output = Console.OpenStandardOutput()) output.Write(data, 0, data.Length);
    }
}
'@)
    $null = & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$Fake" "$Fake.cs"
    function Set-Fake([string]$Name, [string]$Text) { [IO.File]::WriteAllText((Join-Path (Split-Path $Fake) "$Name.txt"), $Text) }
    function Get-FakeLog { $log = Join-Path (Split-Path $Fake) 'log.txt'; if (Test-Path $log) { @(Get-Content $log) } else { @() } }
    function Reset-Fake {
        Remove-Item (Join-Path (Split-Path $Fake) '*.txt') -ErrorAction Ignore
        Set-Fake 'config' '{"version":4,"blocks":[{"type":"prompt","alignment":"right","segments":[{"type":"path"}]},{"type":"prompt","alignment":"left","segments":[{"type":"text"}]},{"type":"prompt","alignment":"left","segments":[{"type":"path"}]}]}'
        Set-Fake 'print' "C:\ $Dot"
    }
    function New-Case {
        $script:Case = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory $Case
        $env:TERMINALAI_SETTINGS = Join-Path $Case 'data\settings.json'
        $env:TERMINALAI_OMP = $Fake
        $script:ProfileFile = Join-Path $Case 'profile.ps1'
    }
}

AfterAll {
    foreach ($name in $EnvNames) { [Environment]::SetEnvironmentVariable($name, $OldEnv[$name]) }
}

Describe 'Files' {
    It 'keeps OhMyPosh.ps1 ASCII-only and valid in this PowerShell' {
        $path = Join-Path $Root 'src\OhMyPosh.ps1'
        @([IO.File]::ReadAllBytes($path) | Where-Object { $_ -gt 127 -or $_ -eq 13 }).Count | Should -Be 0
        $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
        $errors.Count | Should -Be 0
    }

    It 'has a theme that needs no special font and no network' {
        $text = [IO.File]::ReadAllText((Join-Path $Root 'src\theme.omp.json'))
        $theme = $text | ConvertFrom-Json
        # Both arrows are in Consolas and in Cascadia Mono.
        $special = [regex]::Matches([regex]::Unescape(($theme | ConvertTo-Json -Depth 9 -Compress)), '[^\x20-\x7e]').Value | Sort-Object -Unique
        $special | ForEach-Object { [int][char]$_ } | Should -BeIn 0x2191, 0x2193
        [regex]::Matches($text, 'https?:').Count | Should -Be 1   # only $schema, for editors
        # Icons that the theme does not name would come from a Nerd Font.
        $git = $theme.blocks[0].segments | Where-Object { $_.type -eq 'git' }
        foreach ($icon in 'branch', 'branch_identical', 'branch_gone', 'branch_ahead', 'branch_behind', 'commit', 'tag', 'rebase', 'cherry_pick', 'revert', 'merge', 'no_commits') {
            $git.options.PSObject.Properties.Name | Should -Contain "${icon}_icon"
        }
    }
}

Describe 'Find and install' {
    BeforeEach { New-Case }

    It 'uses TERMINALAI_OMP, and nothing else when that file is missing' {
        Find-OhMyPosh | Should -Be $Fake
        $env:TERMINALAI_OMP = Join-Path $Case 'none.exe'
        Find-OhMyPosh | Should -BeNullOrEmpty
    }

    It 'finds a fresh install in <_> that is not on PATH yet' -ForEach 'Programs\oh-my-posh\bin', 'Microsoft\WindowsApps' {
        Mock Get-Command { }
        $env:TERMINALAI_OMP = $null
        $env:LOCALAPPDATA = $Case
        try {
            Find-OhMyPosh | Should -BeNullOrEmpty
            $null = New-Item -ItemType Directory "$Case\$_"
            Copy-Item $Fake "$Case\$_\oh-my-posh.exe"
            Find-OhMyPosh | Should -Be "$Case\$_\oh-my-posh.exe"
        }
        finally { $env:LOCALAPPDATA = $OldEnv.LOCALAPPDATA }
    }

    It 'asks winget for the exact package, for this user, without questions' {
        function winget.exe { $script:WingetArgs = "$args" }
        Install-OhMyPosh | Should -Be $Fake
        $WingetArgs | Should -BeLike 'install --id JanDeDobbeleer.OhMyPosh --exact --source winget --scope user --silent *'
        $WingetArgs | Should -Match '--accept-package-agreements --accept-source-agreements'
    }

    It 'never throws' {
        $env:TERMINALAI_OMP = Join-Path $Case 'none.exe'
        function winget.exe { throw 'broken' }
        Install-OhMyPosh | Should -BeNullOrEmpty
        Mock Get-Command { }
        Install-OhMyPosh | Should -BeNullOrEmpty
    }

    It 'lists the profile of Windows PowerShell first' {
        @(Get-ProfilePath)[0] | Should -BeLike '*\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'
        Mock Get-Command { [pscustomobject]@{ Source = 'pwsh.exe' } }
        @(Get-ProfilePath)[1] | Should -BeLike '*\PowerShell\Microsoft.PowerShell_profile.ps1'
    }
}

Describe 'Profiles' {
    BeforeEach {
        New-Case
        $script:Core = "# >>> TerminalAI >>>`r`nImport-Module x`r`n# <<< TerminalAI <<<`r`n"
    }

    It 'goes before the TerminalAI block, once, and comes out without a trace' {
        $old = "'caff$([char]0xE8)'`r`n$Core"
        [IO.File]::WriteAllText($ProfileFile, $old, [Text.Encoding]::GetEncoding(28591))
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($ProfileFile))
        Add-OhMyPoshProfile -Path $ProfileFile | Should -BeTrue
        $text = [IO.File]::ReadAllText($ProfileFile)
        $text | Should -Match "(?s)^'caff.'\r\n# >>> TerminalAI Oh My Posh >>>.+# <<< TerminalAI Oh My Posh <<<\r\n# >>> TerminalAI >>>.+# <<< TerminalAI <<<\r\n$"
        $text | Should -Match ([regex]::Escape('"$env:LOCALAPPDATA\TerminalAI\theme.omp.json"'))
        Add-OhMyPoshProfile -Path $ProfileFile | Should -BeFalse
        Remove-OhMyPoshProfile -Path $ProfileFile | Should -BeTrue
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($ProfileFile)) | Should -Be $before
        Remove-OhMyPoshProfile -Path $ProfileFile | Should -BeFalse
    }

    It 'creates a missing profile, and does not create one to remove from it' {
        Remove-OhMyPoshProfile -Path $ProfileFile | Should -BeFalse
        Test-Path $ProfileFile | Should -BeFalse
        Add-OhMyPoshProfile -Path $ProfileFile | Should -BeTrue
        [IO.File]::ReadAllText($ProfileFile) | Should -Match '^# >>> TerminalAI Oh My Posh >>>'
    }

    It 'leaves a profile alone that starts Oh My Posh itself: <_>' -ForEach @(
        'oh-my-posh init pwsh | Invoke-Expression'
        'oh-my-posh.exe init pwsh --config "$HOME\x.omp.json" | iex'
        '& "C:\tools\oh-my-posh.exe" init powershell | iex'
        'Invoke-Expression (& $omp init pwsh)'
        'oh-my-posh --init --shell pwsh --config x.json | iex'
        'if ($true) { . ([scriptblock]::Create((oh-my-posh init pwsh) -join "`n")) }'
        'Set-PoshPrompt -Theme paradox'
    ) {
        [IO.File]::WriteAllText($ProfileFile, "$_`r`n$Core")
        Add-OhMyPoshProfile -Path $ProfileFile | Should -BeFalse
        [IO.File]::ReadAllText($ProfileFile) | Should -Be "$_`r`n$Core"
    }

    It 'is not fooled by: <_>' -ForEach @(
        '# oh-my-posh init pwsh | Invoke-Expression'
        "<#`noh-my-posh init pwsh | iex`n#>"
        "'see oh-my-posh init pwsh'"
        'git init'
        'zoxide init powershell | Out-Null'
    ) {
        [IO.File]::WriteAllText($ProfileFile, $_)
        Add-OhMyPoshProfile -Path $ProfileFile | Should -BeTrue
    }

    It 'knows every profile that <Folder> runs' -ForEach @(
        @{ Folder = 'WindowsPowerShell'; Shell = "$env:windir\System32\WindowsPowerShell\v1.0" }
        @{ Folder = 'PowerShell'; Shell = 'C:\seven' }
    ) {
        Mock Get-Command { [pscustomobject]@{ Source = 'C:\seven\pwsh.exe' } }
        if ($Folder -eq 'PowerShell' -and $PSVersionTable.PSVersion.Major -ge 6) { $Shell = $PSHOME }
        $mine = "$Case\$Folder"
        @(Get-StartupFile "$mine\Microsoft.PowerShell_profile.ps1" | Select-Object -Unique) -join '|' |
            Should -Be "$Shell\profile.ps1|$Shell\Microsoft.PowerShell_profile.ps1|$mine\profile.ps1|$mine\Microsoft.PowerShell_profile.ps1"
    }

    It 'leaves a profile alone when <_> starts Oh My Posh' -ForEach 'profile.ps1 next to it', 'a profile for all users' {
        $path = "$Case\mine\Microsoft.PowerShell_profile.ps1"
        $other = "$Case\mine\profile.ps1"
        if ($_ -like '*all users') { $other = "$Case\all\profile.ps1"; Mock Get-StartupFile { $other; $path } }
        $null = New-Item -ItemType Directory (Split-Path $other)
        [IO.File]::WriteAllText($other, 'oh-my-posh init pwsh --config mine | iex')
        Add-OhMyPoshProfile -Path $path | Should -BeFalse
        Test-Path $path | Should -BeFalse
        [IO.File]::WriteAllText($other, 'Set-Alias ll dir')
        Add-OhMyPoshProfile -Path $path | Should -BeTrue
    }

    It 'works in a new shell with a stale PATH, and is silent when a part is gone' {
        $folder = "$Case\Programs\oh-my-posh\bin"
        $null = New-Item -ItemType Directory $folder
        Copy-Item $Fake $folder
        [IO.File]::WriteAllText("$folder\init.txt", '$global:Started = $true; "started"')
        $theme = Join-Path $TestDrive "it's a theme.json"   # not below LOCALAPPDATA
        [IO.File]::WriteAllText($theme, '{}')
        $oldPath = $env:PATH
        try {
            $env:LOCALAPPDATA = $Case
            $null = Add-OhMyPoshProfile -Path $ProfileFile -ThemePath $theme
            $env:PATH = "$env:windir\System32"
            [IO.File]::WriteAllText("$Case\check.ps1", ". '$ProfileFile'; `"`$Started `$(`$Error.Count)`"")
            $run = { & $Shell -NoProfile -ExecutionPolicy Bypass -File "$Case\check.ps1" 2>&1 }
            (& $run) -join '|' | Should -Be 'started|True 0'
            [IO.File]::ReadAllText("$folder\log.txt") | Should -BeLike "init pwsh --config $theme*"
            Rename-Item $theme 'gone'
            (& $run) -join '|' | Should -Be ' 0'
            Rename-Item (Join-Path $TestDrive 'gone') (Split-Path $theme -Leaf)
            Remove-Item $folder -Recurse
            (& $run) -join '|' | Should -Be ' 0'
        }
        finally { $env:PATH = $oldPath; $env:LOCALAPPDATA = $OldEnv.LOCALAPPDATA }
    }
}

Describe 'Status in the prompt' {
    BeforeEach {
        New-Case
        Reset-Fake
        $script:ActiveTheme = $script:ActiveConfig = $script:FailedTheme = $script:OldSession = $null
        $env:TERMINALAI_THEME = $env:TERMINALAI_STATUS = $null
        $script:Theme = Join-Path $Case 'mine.omp.json'
        [IO.File]::WriteAllText($Theme, '{"version":4}')
        # What a window looks like after Oh My Posh started in it.
        $global:_ompExecutable = $Fake
        $global:_ompStreamingState = @{ ServeProcess = $null; StdIn = $null }
        $env:POSH_CONFIG = $Theme
        $env:POSH_SESSION_ID = 'own-session'
    }
    AfterAll { Remove-Variable _ompExecutable, _ompStreamingState -Scope Global -ErrorAction Ignore }

    It 'extends a copy of the theme on its main line, and never writes the theme' {
        $before = (Get-Item $Theme).LastWriteTimeUtc
        Sync-PromptStatus -Enabled $true -On $true
        $env:TERMINALAI_STATUS | Should -Be 'on'
        $env:POSH_CONFIG | Should -BeLike "$Case\data\omp\*.json"
        $env:POSH_SESSION_ID | Should -Not -Be 'own-session'   # the old session remembers the old theme
        $config = [IO.File]::ReadAllText($env:POSH_CONFIG) | ConvertFrom-Json
        [IO.File]::ReadAllText($config.extends) | Should -Be ([IO.File]::ReadAllText((Join-Path (Split-Path $Fake) 'config.txt')))
        $config.blocks[0].index | Should -Be 3
        $config.blocks[0].segments[0].template | Should -Match $Dot
        (Get-Item $Theme).LastWriteTimeUtc | Should -Be $before
        [IO.File]::ReadAllText($Theme) | Should -Be '{"version":4}'
    }

    It 'only changes the status after that, without starting anything' {
        Sync-PromptStatus -Enabled $true -On $true
        $config = $env:POSH_CONFIG; $session = $env:POSH_SESSION_ID; $calls = (Get-FakeLog).Count
        Sync-PromptStatus -Enabled $true -On $false
        $env:TERMINALAI_STATUS | Should -Be 'off'
        Sync-PromptStatus -Enabled $true -On $true
        $env:TERMINALAI_STATUS | Should -Be 'on'
        "$env:POSH_CONFIG $env:POSH_SESSION_ID" | Should -Be "$config $session"
        (Get-FakeLog).Count | Should -Be $calls
    }

    It 'puts everything back when <How>' -ForEach @(
        @{ How = 'the integration is turned off'; Undo = { Sync-PromptStatus -Enabled $false -On $true } }
        @{ How = 'the module is removed'; Undo = { Reset-PromptStatus } }
    ) {
        Sync-PromptStatus -Enabled $true -On $true
        & $Undo
        $env:POSH_CONFIG | Should -Be $Theme
        $env:POSH_SESSION_ID | Should -Be 'own-session'
        "$env:TERMINALAI_STATUS$env:TERMINALAI_THEME" | Should -Be ''
    }

    It 'does nothing while it is off, or without Oh My Posh 30+' {
        Sync-PromptStatus -Enabled $false -On $true
        $global:_ompStreamingState = $null
        Sync-PromptStatus -Enabled $true -On $true
        "$env:POSH_CONFIG $env:POSH_SESSION_ID$env:TERMINALAI_STATUS" | Should -Be "$Theme own-session"
        (Get-FakeLog).Count | Should -Be 0
    }

    It 'leaves the prompt alone when the theme <Why>, and does not keep trying' -ForEach @(
        @{ Why = 'has no left line'; Export = '{"blocks":[{"type":"prompt","alignment":"right","segments":[{"type":"path"}]},{"type":"rprompt","segments":[{"type":"text"}]}]}'; Print = 'x' }
        @{ Why = 'is broken'; Export = '{"blocks":[{"type":"prompt","alignment":"left","segments":[{"type":"status","template": " CONFIG PARSE ERROR "}]}]}'; Print = 'x' }
        @{ Why = 'cannot be exported'; Export = ''; Print = 'x' }
        @{ Why = 'does not show the status'; Export = '{"blocks":[{"type":"prompt","alignment":"left","segments":[{"type":"path"}]}]}'; Print = 'C:\' }
    ) {
        Set-Fake 'config' $Export
        Set-Fake 'print' $Print
        Sync-PromptStatus -Enabled $true -On $true
        $calls = (Get-FakeLog).Count
        Sync-PromptStatus -Enabled $true -On $true
        "$env:POSH_CONFIG $env:POSH_SESSION_ID$env:TERMINALAI_STATUS" | Should -Be "$Theme own-session"
        (Get-FakeLog).Count | Should -Be $calls
    }

    It 'follows edits to the theme, and keeps the last good one while it is broken' {
        Sync-PromptStatus -Enabled $true -On $true
        $session = $env:POSH_SESSION_ID
        [IO.File]::SetLastWriteTimeUtc($Theme, [datetime]'2020-01-01')   # an older file copied over it counts too
        Set-Fake 'config' '{"blocks":[{"type":"prompt","alignment":"left","segments":[{"type":"path"}]}]}'
        Sync-PromptStatus -Enabled $true -On $true
        $env:POSH_SESSION_ID | Should -Not -Be $session
        ([IO.File]::ReadAllText($env:POSH_CONFIG) | ConvertFrom-Json).blocks[0].index | Should -Be 1

        $session = $env:POSH_SESSION_ID
        [IO.File]::SetLastWriteTimeUtc($Theme, [datetime]'2020-01-02')
        Set-Fake 'config' ''
        Sync-PromptStatus -Enabled $true -On $false
        $env:POSH_SESSION_ID | Should -Be $session
        $env:TERMINALAI_STATUS | Should -Be 'off'
    }

    It 'follows another theme in the same window, each with its own files' {
        Sync-PromptStatus -Enabled $true -On $true
        $first = $env:POSH_CONFIG
        $other = Join-Path $Case 'other.omp.yaml'
        [IO.File]::WriteAllText($other, 'version: 4')
        $env:POSH_CONFIG = $other; $env:POSH_SESSION_ID = 'other-session'   # what init does
        Sync-PromptStatus -Enabled $true -On $true
        $env:POSH_CONFIG | Should -Not -Be $first
        $env:TERMINALAI_THEME | Should -Be $other
        Test-Path $first | Should -BeTrue
        Reset-PromptStatus
        "$env:POSH_CONFIG $env:POSH_SESSION_ID" | Should -Be "$other other-session"
    }

    It 'reuses the files in the next window, except for themes that extend others' {
        Sync-PromptStatus -Enabled $true -On $true
        Reset-PromptStatus
        $calls = (Get-FakeLog).Count
        Sync-PromptStatus -Enabled $true -On $true
        (Get-FakeLog).Count | Should -Be $calls
        Reset-PromptStatus
        [IO.File]::WriteAllText($Theme, '{"extends":"base.omp.json"}')
        Sync-PromptStatus -Enabled $true -On $true
        Reset-PromptStatus
        $calls = (Get-FakeLog).Count
        Sync-PromptStatus -Enabled $true -On $true
        (Get-FakeLog).Count | Should -BeGreaterThan $calls
    }

    It 'handles the built-in theme, which has no name' {
        $env:POSH_CONFIG = $null
        Set-Fake 'own' 'C:\'
        Sync-PromptStatus -Enabled $true -On $true
        $env:TERMINALAI_STATUS | Should -Be 'on'
        Reset-PromptStatus
        "$env:POSH_CONFIG" | Should -Be ''
        $env:POSH_SESSION_ID | Should -Be 'own-session'
    }

    It 'keeps the error visible when the theme name is empty because it was broken' {
        $env:POSH_CONFIG = $null
        Set-Fake 'own' 'C:\ CONFIG PARSE ERROR '
        Sync-PromptStatus -Enabled $true -On $true
        "$env:POSH_CONFIG$env:TERMINALAI_STATUS" | Should -Be ''
    }

    It 'knows its own config in a shell started from another one' {
        Sync-PromptStatus -Enabled $true -On $true
        $script:ActiveTheme = $script:ActiveConfig = $script:OldSession = $null   # a new process has the environment, not these
        Sync-PromptStatus -Enabled $true -On $false
        $env:TERMINALAI_THEME | Should -Be $Theme
        $env:TERMINALAI_STATUS | Should -Be 'off'
        Reset-PromptStatus
        $env:POSH_CONFIG | Should -Be $Theme
        $env:POSH_SESSION_ID | Should -Not -BeNullOrEmpty
    }

    It 'does not go back to a session that remembers the theme from before an edit' {
        Sync-PromptStatus -Enabled $true -On $true
        [IO.File]::SetLastWriteTimeUtc($Theme, [datetime]'2020-01-01')
        Sync-PromptStatus -Enabled $true -On $true
        $ours = $env:POSH_SESSION_ID
        Reset-PromptStatus
        $env:POSH_CONFIG | Should -Be $Theme
        $env:POSH_SESSION_ID | Should -Not -BeIn 'own-session', $ours, ''
    }

    It 'repairs a window that inherited a deleted config, with <Name>, integration on: <On>' -ForEach @(
        @{ Name = 'a theme'; On = $true }
        @{ Name = 'a theme'; On = $false }
        @{ Name = 'the built-in theme'; On = $true }
        @{ Name = 'the built-in theme'; On = $false }
    ) {
        $own = if ($Name -eq 'a theme') { $Theme } else { '' }
        $env:POSH_CONFIG = $null   # what init leaves behind when it cannot find the file
        $env:POSH_SESSION_ID = 'broken-session'
        $env:TERMINALAI_THEME = $own
        $env:TERMINALAI_STATUS = 'on'
        Set-Fake 'broken' ' CONFIG NOT FOUND '
        Set-Fake 'own' 'C:\'
        Sync-PromptStatus -Enabled $On -On $true
        $env:POSH_SESSION_ID | Should -Not -BeIn 'broken-session', ''
        if ($On) {
            $env:TERMINALAI_STATUS | Should -Be 'on'
            Test-PromptConfig | Should -BeTrue
            Reset-PromptStatus
        }
        "$env:POSH_CONFIG" | Should -Be $own
        "$env:TERMINALAI_STATUS$env:TERMINALAI_THEME" | Should -Be ''
    }

    It 'leaves a session alone that switched to the built-in theme and works' {
        $env:POSH_CONFIG = $null
        $env:TERMINALAI_THEME = $Theme
        $env:TERMINALAI_STATUS = 'on'
        Set-Fake 'own' 'C:\'
        Sync-PromptStatus -Enabled $false -On $true
        "$env:POSH_CONFIG $env:POSH_SESSION_ID$env:TERMINALAI_STATUS$env:TERMINALAI_THEME" | Should -Be ' own-session'
    }

    It 'never looks at a theme on the network before a normal prompt' {
        # Nobody answers at this address, and Windows waits 20 seconds for it.
        $far = '\\192.0.2.1\dotfiles\my.omp.json'
        Get-ThemeStamp $far -LocalOnly | Should -Be "theme:$far"
        Get-ThemeStamp $Theme -LocalOnly | Should -Be (Get-ThemeStamp $Theme)
        Mock New-PromptConfig { Join-Path (Get-PromptFolder) 'far.json' }
        $env:POSH_CONFIG = $far
        $watch = [Diagnostics.Stopwatch]::StartNew()
        Sync-PromptStatus -Enabled $true -On $true
        Sync-PromptStatus -Enabled $true -On $false
        $watch.ElapsedMilliseconds | Should -BeLessThan 3000
        $env:TERMINALAI_STATUS | Should -Be 'off'
        Should -Invoke New-PromptConfig -Times 1 -Exactly
    }

    It 'gets through when another program holds the files for a moment' {
        Sync-PromptStatus -Enabled $true -On $true
        $file = [IO.File]::Open($env:POSH_CONFIG, 'Open', 'Read', 'None')
        $later = [powershell]::Create().AddScript({ param($file) Start-Sleep -Milliseconds 100; $file.Dispose() }).AddArgument($file)
        $null = $later.BeginInvoke()
        try {
            [IO.File]::SetLastWriteTimeUtc($Theme, [datetime]'2020-01-01')
            Sync-PromptStatus -Enabled $true -On $true
        }
        finally { $file.Dispose(); $later.Dispose() }
        $script:FailedTheme | Should -BeNullOrEmpty
        ([IO.File]::ReadAllText($env:POSH_CONFIG) | ConvertFrom-Json).terminalai | Should -BeLike "*$(([datetime]'2020-01-01').Ticks)*"
    }

    It 'shows the status in every window when several open at once' {
        # A theme that extends another one is exported again in each window.
        [IO.File]::WriteAllText($Theme, '{"extends":"base.omp.json"}')
        [IO.File]::WriteAllText("$Case\window.ps1", @'
param($Root, $Fake, $Theme, $Go)
. "$Root\src\Common.ps1"
. "$Root\src\OhMyPosh.ps1"
$global:_ompExecutable = $Fake
$global:_ompStreamingState = @{ ServeProcess = $null }
$env:POSH_CONFIG = $Theme
while (-not [IO.File]::Exists($Go)) { Start-Sleep -Milliseconds 5 }
foreach ($i in 1..5) {
    Sync-PromptStatus -Enabled $true -On $true
    if ($env:TERMINALAI_STATUS -ne 'on') { exit 1 }
    Reset-PromptStatus
}
exit 0
'@)
        $windows = foreach ($i in 1..5) {
            Start-Process $Shell -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Case\window.ps1`" `"$Root`" `"$Fake`" `"$Theme`" `"$Case\go`""
        }
        $null = $windows.Handle   # without this, 5.1 forgets the exit code
        Start-Sleep -Seconds 2
        [IO.File]::WriteAllText("$Case\go", '')
        $windows | ForEach-Object { $_.WaitForExit(60000) | Should -BeTrue; $_.ExitCode | Should -Be 0 }
    }

    It 'asks the background process of a streaming theme to quit' {
        $writer = New-Object IO.StringWriter
        $global:_ompStreamingState = @{ ServeProcess = 'running'; StdIn = $writer }
        Sync-PromptStatus -Enabled $true -On $true
        $global:_ompStreamingState.ServeProcess | Should -BeNullOrEmpty
        $writer.ToString() | Should -Be ('{"command":"quit"}' + $writer.NewLine + [char]0)
    }

    It 'costs next to nothing before a normal prompt' {
        Sync-PromptStatus -Enabled $true -On $true
        $watch = [Diagnostics.Stopwatch]::StartNew()
        foreach ($i in 1..200) { Sync-PromptStatus -Enabled $true -On $true }
        $watch.ElapsedMilliseconds / 200 | Should -BeLessThan 10
    }
}

Describe 'Plain prompt' {
    BeforeAll {
        $script:EnvVenv = $env:VIRTUAL_ENV, $env:VIRTUAL_ENV_PROMPT
        # What the module of Oh My Posh has, as far as we use it.
        $script:Module = New-Module -Name oh-my-posh-core {
            $script:OriginalContinuationPrompt = '>> '
            $script:OriginalPromptText = $null
            $script:TransientPrompt = $true
            Set-Item function:Enable-PoshTooltips { $script:TooltipsBack = $true }
        } | Import-Module -PassThru -Global
        $global:_ompExecutable = $Fake
    }
    BeforeEach { $script:PlainPrompt = $null; $env:VIRTUAL_ENV = $env:VIRTUAL_ENV_PROMPT = $null }
    AfterAll {
        $env:VIRTUAL_ENV, $env:VIRTUAL_ENV_PROMPT = $EnvVenv
        Remove-Module oh-my-posh-core
        Remove-Variable _ompExecutable -Scope Global -ErrorAction Ignore
    }

    It 'looks like the prompt of PowerShell, with the active Python venv' {
        Get-PlainPrompt | Should -Be "PS $($PWD.Path)> "
        $env:VIRTUAL_ENV = 'C:\work\.venv'
        Get-PlainPrompt | Should -Be "(.venv) PS $($PWD.Path)> "
        $env:VIRTUAL_ENV_PROMPT = '(tools) '
        Get-PlainPrompt | Should -Be "(tools) PS $($PWD.Path)> "
        # Here the venv shows its own name in front of ours.
        $function:global:_OLD_VIRTUAL_PROMPT = { 'x' }
        try { Get-PlainPrompt | Should -Be "PS $($PWD.Path)> " } finally { Remove-Item Function:\_OLD_VIRTUAL_PROMPT }
    }

    It 'counts only where Oh My Posh runs, also with an async theme that did not load yet' {
        Switch-PlainPrompt $true | Should -BeFalse
        Switch-PlainPrompt $false | Should -BeTrue
        $global:_ompExecutable = $null
        try {
            Switch-PlainPrompt $false | Should -BeFalse
            $global:_ompOriginalPromptFunction = { 'x' }
            Switch-PlainPrompt $false | Should -BeTrue
        }
        finally {
            Remove-Variable _ompOriginalPromptFunction -Scope Global -ErrorAction Ignore
            $global:_ompExecutable = $Fake
        }
    }

    It 'takes back what Oh My Posh set in PSReadLine, once, and restores it' {
        $script:Options = [pscustomobject]@{ ContinuationPrompt = 'themed'; PromptText = @('a', 'b'); ExtraPromptLineCount = 2 }
        Mock Get-Module { if ($Name -eq 'PSReadLine') { $true } else { $script:Module } }
        Mock Get-PSReadLineOption { $script:Options }
        Mock Get-PSReadLineKeyHandler { [pscustomobject]@{ Function = 'OhMyPoshSpaceKeyHandler' } }
        Mock Set-PSReadLineKeyHandler {}
        1..3 | ForEach-Object { Switch-PlainPrompt $false } | Should -Be $true, $true, $true
        $Options.ContinuationPrompt | Should -Be '>> '
        $Options.PromptText | Should -BeNullOrEmpty
        $Options.ExtraPromptLineCount | Should -Be 0
        Should -Invoke Set-PSReadLineKeyHandler -Times 2 -Exactly
        Switch-PlainPrompt $true | Should -BeFalse
        $Options.ContinuationPrompt | Should -Be 'themed'
        $Options.PromptText | Should -Be 'a', 'b'
        $Options.ExtraPromptLineCount | Should -Be 2
        & $Module { $script:TooltipsBack; $script:TransientPrompt } | Should -Be $true, $false
    }

    It 'starts no program' {
        Reset-Fake
        $null = Switch-PlainPrompt $false
        $null = Get-PlainPrompt
        $null = Switch-PlainPrompt $true
        @(Get-FakeLog).Count | Should -Be 0
    }
}

Describe 'terminalai integration' {
    BeforeEach {
        New-Case
        Reset-Fake
        $script:ActiveTheme = $script:ActiveConfig = $script:FailedTheme = $script:OldSession = $null
        $env:TERMINALAI_THEME = $env:TERMINALAI_STATUS = $null
        $global:_ompStreamingState = $global:_ompExecutable = $null   # no Oh My Posh in this window
        Mock Get-ProfilePath { $ProfileFile }
        Mock Install-OhMyPosh { throw 'not in this test' }
    }
    AfterAll { Remove-Variable _ompExecutable, _ompStreamingState -Scope Global -ErrorAction Ignore }

    It 'installs only after a yes' {
        $env:TERMINALAI_OMP = Join-Path $Case 'none.exe'
        Mock Confirm-Choice { $Default }
        Get-IntegrationState | Should -Be 'missing'
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompNotInstalled
        Should -Invoke Confirm-Choice -Times 1 -Exactly -ParameterFilter { $Default -eq $false }
        Should -Invoke Install-OhMyPosh -Times 0
        (Read-Settings).ohMyPosh | Should -BeFalse
        Test-Path $ProfileFile | Should -BeFalse

        Mock Confirm-Choice { $true }
        Mock Install-OhMyPosh { $Fake }
        $text = Install-Integration 6>&1 | Out-String
        $text | Should -Match ([regex]::Escape((Get-Message 'ompConfigured' $ProfileFile)))
        $text | Should -Match ([regex]::Escape($Messages.ompOnNextWindow))
        (Read-Settings).ohMyPosh | Should -BeTrue
        Test-OhMyPoshInit ([IO.File]::ReadAllText($ProfileFile)) | Should -BeTrue
    }

    It 'says so when the install fails' {
        $env:TERMINALAI_OMP = Join-Path $Case 'none.exe'
        Mock Confirm-Choice { $true }
        Mock Install-OhMyPosh { }
        Install-Integration 6>&1 | Out-String | Should -Match ([regex]::Escape($Messages.ompInstallFailed))
        (Read-Settings).ohMyPosh | Should -BeFalse
        Test-Path $ProfileFile | Should -BeFalse
    }

    It 'does not touch a profile that already starts Oh My Posh' {
        [IO.File]::WriteAllText($ProfileFile, 'oh-my-posh init pwsh | iex')
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompOnNextWindow
        [IO.File]::ReadAllText($ProfileFile) | Should -Be 'oh-my-posh init pwsh | iex'
    }

    It 'does not touch a PowerShell whose profile.ps1 starts Oh My Posh' {
        $mine = "$Case\mine\Microsoft.PowerShell_profile.ps1"
        Mock Get-ProfilePath { $mine }
        $null = New-Item -ItemType Directory (Split-Path $mine)
        [IO.File]::WriteAllText("$Case\mine\profile.ps1", 'oh-my-posh init pwsh --config mine | iex')
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompOnNextWindow
        Test-Path $mine | Should -BeFalse
    }

    It 'sets up this PowerShell when only the other one starts Oh My Posh, and not the reverse' {
        $both = "$Case\a\profile.ps1", "$Case\b\profile.ps1"   # Windows PowerShell comes first
        Mock Get-ProfilePath { $both }
        $here, $other = if ($PSVersionTable.PSVersion.Major -ge 6) { $both[1], $both[0] } else { $both }
        $null = New-Item -ItemType Directory "$Case\a", "$Case\b"
        [IO.File]::WriteAllText($other, 'oh-my-posh init pwsh | iex')
        Install-Integration 6>&1 | Out-String | Should -Match ([regex]::Escape((Get-Message 'ompConfigured' $here)))
        Test-OhMyPoshSetUp $here -Ours | Should -BeTrue
        [IO.File]::ReadAllText($other) | Should -Be 'oh-my-posh init pwsh | iex'

        Remove-Item $other
        [IO.File]::WriteAllText($here, 'oh-my-posh init pwsh | iex')
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompOnNextWindow
        Test-Path $other | Should -BeFalse
    }

    It 'uses the theme next to the module, wherever that is installed' {
        $folder = Join-Path $Case 'my tools'
        $null = New-Item -ItemType Directory $folder
        Copy-Item (Join-Path $Root 'src\OhMyPosh.ps1') $folder
        . (Join-Path $folder 'OhMyPosh.ps1')
        Mock Get-ProfilePath { $ProfileFile }
        $env:LOCALAPPDATA = Join-Path $Case 'local'
        try { $null = Install-Integration 6>&1 } finally { $env:LOCALAPPDATA = $OldEnv.LOCALAPPDATA }
        [IO.File]::ReadAllText($ProfileFile) | Should -Match ([regex]::Escape("init pwsh --config '$folder\theme.omp.json'"))
    }

    It 'promises nothing when no profile could be set up' {
        Mock Add-OhMyPoshProfile { $false }
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompThemeFailed
        (Read-Settings).ohMyPosh | Should -BeFalse
    }

    It 'says so when a profile cannot be changed' {
        [IO.File]::WriteAllText($ProfileFile, '# mine')
        (Get-Item $ProfileFile).IsReadOnly = $true
        $text = Install-Integration 6>&1 | Out-String
        (Get-Item $ProfileFile).IsReadOnly = $false
        $text | Should -Match ([regex]::Escape((Get-Message 'profileFailed' $ProfileFile '')))
        $text | Should -Not -Match ([regex]::Escape($Messages.ompOnNextWindow))
        (Read-Settings).ohMyPosh | Should -BeFalse
    }

    It 'promises nothing when the running Oh My Posh is too old' {
        $global:_ompExecutable = $Fake
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompThemeFailed
        Get-IntegrationState | Should -Be 'off'
        Test-Path $ProfileFile | Should -BeFalse
    }

    It 'starts at once in a window with Oh My Posh, and leaves nothing behind' {
        $theme = Join-Path $Case 'mine.omp.json'
        [IO.File]::WriteAllText($theme, '{}')
        $global:_ompStreamingState = @{ ServeProcess = $null }
        $global:_ompExecutable = $Fake
        $env:POSH_CONFIG = $theme
        Get-IntegrationState | Should -Be 'off'
        "$(Install-Integration -On $false 6>&1)" | Should -Be $Messages.ompOn
        $env:TERMINALAI_STATUS | Should -Be 'off'
        Get-IntegrationState | Should -Be 'on'
        [IO.File]::WriteAllText("$Case\data\omp\notes.txt", 'mine')

        "$(Uninstall-Integration 6>&1)" | Should -Be $Messages.ompOff
        $env:POSH_CONFIG | Should -Be $theme
        (Read-Settings).ohMyPosh | Should -BeFalse
        (Get-ChildItem "$Case\data\omp").Name | Should -Be 'notes.txt'
        Remove-Item "$Case\data\omp\notes.txt"
        "$(Uninstall-Integration 6>&1)" | Should -Be $Messages.ompAlreadyOff
        Test-Path "$Case\data\omp" | Should -BeFalse
        [IO.File]::ReadAllText($theme) | Should -Be '{}'
    }

    It 'does not claim to be on when the theme cannot be extended' {
        Set-Fake 'config' '{"blocks":[]}'
        $global:_ompStreamingState = @{ ServeProcess = $null }
        $global:_ompExecutable = $Fake
        $env:POSH_CONFIG = Join-Path $Case 'mine.omp.json'
        [IO.File]::WriteAllText($env:POSH_CONFIG, '{}')
        "$(Install-Integration 6>&1)" | Should -Be $Messages.ompThemeFailed
        Get-IntegrationState | Should -Be 'off'
    }
}

Describe 'With the real Oh My Posh' -Skip:(-not $RealOmp) {
    BeforeAll {
        New-Case
        $env:OMP_CACHE_DIR = $Case
        $global:_ompExecutable = $env:TERMINALAI_TEST_OMP
        $global:_ompStreamingState = @{ ServeProcess = $null }
        function Get-Prompt([string]$Status = 0) { (& $global:_ompExecutable print primary --shell pwsh --save-cache --terminal-width 120 --status $Status --pwd $Case) -join "`n" }
        $script:Encoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.Encoding]::UTF8
    }
    BeforeEach {
        $script:ActiveTheme = $script:ActiveConfig = $script:FailedTheme = $script:OldSession = $null
        $env:TERMINALAI_THEME = $env:TERMINALAI_STATUS = $null
    }
    AfterAll {
        [Console]::OutputEncoding = $Encoding
        Remove-Variable _ompExecutable, _ompStreamingState -Scope Global -ErrorAction Ignore
    }

    It 'shows and hides the status in a <Name> theme, in a real session' -ForEach @(
        @{ Name = 'JSON'; File = 'a.omp.json'; Text = '{"version":4,"blocks":[{"type":"prompt","alignment":"left","segments":[{"type":"text","style":"plain","template":"MINE"}]}]}' }
        @{ Name = 'YAML'; File = 'a.omp.yaml'; Text = "version: 4`nblocks:`n  - type: prompt`n    alignment: left`n    segments:`n      - type: text`n        style: plain`n        template: MINE`n" }
        @{ Name = 'TOML'; File = 'a.omp.toml'; Text = "version = 4`n[[blocks]]`ntype = `"prompt`"`nalignment = `"left`"`n[[blocks.segments]]`ntype = `"text`"`nstyle = `"plain`"`ntemplate = `"MINE`"`n" }
        @{ Name = 'built-in'; File = ''; Text = '' }
    ) {
        $theme = ''
        if ($File) { $theme = Join-Path $Case $File; [IO.File]::WriteAllText($theme, $Text) }
        # init stores the theme in its session, which is what makes this hard.
        $init = if ($theme) { & $global:_ompExecutable init pwsh --config $theme } else { & $global:_ompExecutable init pwsh }
        $env:POSH_SESSION_ID = [regex]::Match("$init", 'POSH_SESSION_ID = "([^"]+)"').Groups[1].Value
        $env:POSH_CONFIG = $theme
        $own = Get-Prompt
        $own | Should -Not -Match $Dot
        Sync-PromptStatus -Enabled $true -On $true
        Get-Prompt | Should -Match "38;2;143;209;158m[^\e]*$Dot"
        Sync-PromptStatus -Enabled $true -On $false
        Get-Prompt | Should -Match "38;2;125;136;148m[^\e]*$Dot"
        Sync-PromptStatus -Enabled $false -On $true
        (Get-Prompt) -replace '\d', '' | Should -Be ($own -replace '\d', '')
    }

    It 'repairs the prompt of a window that inherited a deleted config' {
        $theme = Join-Path $Case 'gone.omp.json'
        [IO.File]::WriteAllText($theme, '{"version":4,"blocks":[{"type":"prompt","alignment":"left","segments":[{"type":"text","style":"plain","template":"MINE"}]}]}')
        $env:POSH_CONFIG = Join-Path (Get-PromptFolder) '0123456789AB.json'
        $env:TERMINALAI_THEME = $theme
        $env:TERMINALAI_STATUS = 'on'
        $init = & $global:_ompExecutable init pwsh
        $env:POSH_SESSION_ID = [regex]::Match("$init", 'POSH_SESSION_ID = "([^"]+)"').Groups[1].Value
        $env:POSH_CONFIG = $null
        Get-Prompt | Should -Match 'CONFIG NOT FOUND'
        Sync-PromptStatus -Enabled $false -On $true
        Get-Prompt | Should -Match 'MINE'
        $env:POSH_CONFIG | Should -Be $theme
    }

    It 'draws our theme, with a red sign after an error' {
        $env:POSH_CONFIG = Join-Path $Root 'src\theme.omp.json'
        $env:POSH_SESSION_ID = [guid]::NewGuid().ToString()
        Get-Prompt 0 | Should -Match '38;2;230;237;243m>'
        Get-Prompt 1 | Should -Match '38;2;238;141;134m>'
    }
}
