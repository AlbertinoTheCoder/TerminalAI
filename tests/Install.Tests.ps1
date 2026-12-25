# Pester 5+. Works on a copy of the repository, with throwaway folders and
# profiles, a fake Ollama and a fake Oh My Posh. The real ones are never touched.

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot
    $script:OldEnvironment = @{}
    foreach ($name in 'LOCALAPPDATA', 'PATH', 'TERMINALAI_SETTINGS', 'TERMINALAI_OMP', 'TEST_PERSON', 'TEST_OMP', 'FAKE_OLLAMA') { $OldEnvironment[$name] = [Environment]::GetEnvironmentVariable($name) }

    # A copy, so a few functions can be replaced with ones that need no person,
    # no winget and no internet. Everything else in it is the real code.
    $script:Repo = Join-Path $TestDrive 'repo'
    $null = New-Item -ItemType Directory $Repo
    foreach ($item in 'install.ps1', 'uninstall.ps1', 'src', 'ollama model') { Copy-Item -LiteralPath (Join-Path $Root $item) $Repo -Recurse }
    Add-Content (Join-Path $Repo 'src\Common.ps1') "`nfunction Test-Interactive { `$env:TEST_PERSON -eq 'yes' }"
    Add-Content (Join-Path $Repo 'src\OhMyPosh.ps1') "`nfunction Install-OhMyPosh { [IO.File]::AppendAllText(`"`$env:TEST_OMP.log`", 'x'); if ([IO.File]::Exists(`$env:TEST_OMP)) { `$env:TEST_OMP } }"
    . (Join-Path $Repo 'src\Common.ps1')
    $script:Modelfile = [IO.File]::ReadAllText((Join-Path $Root 'ollama model\modelfile'))

    # Stands in for ollama.exe, its server, and the web server with our files.
    $script:FakeBin = Join-Path $TestDrive 'bin'
    $null = New-Item -ItemType Directory $FakeBin
    [IO.File]::WriteAllText("$FakeBin\fake.cs", @'
using System; using System.IO; using System.Net; using System.Net.Sockets; using System.Text; using System.Threading;
class Fake {
    static int Main(string[] a) {
        string dir = Environment.GetEnvironmentVariable("FAKE_OLLAMA") + "\\";
        File.AppendAllText(dir + "log.txt", string.Join("|", a) + "|" + Environment.GetEnvironmentVariable("OLLAMA_HOST") + "\n");
        if (a[0] == "create") File.Copy(a[3], dir + "created.txt", true);
        if (a[0] != "serve") {
            Console.Error.WriteLine(a[0] + " progress");   // where the real one writes it too
            if (File.Exists(dir + "after-" + a[0] + ".json")) File.Copy(dir + "after-" + a[0] + ".json", dir + "tags.json", true);
            return File.Exists(dir + "fail-" + a[0]) ? 1 : 0;
        }
        var server = new TcpListener(IPAddress.Loopback, 0);
        server.Start();
        File.WriteAllText(dir + "port.tmp", ((IPEndPoint)server.LocalEndpoint).Port.ToString());
        File.Move(dir + "port.tmp", dir + "port.txt");
        var end = DateTime.Now.AddMinutes(3);
        while (DateTime.Now < end && !File.Exists(dir + "stop")) {
            if (!server.Pending()) { Thread.Sleep(10); continue; }
            using (var client = server.AcceptTcpClient()) using (var stream = client.GetStream()) {
                string request = new StreamReader(stream).ReadLine();
                if (request == null) continue;
                string path = request.Split(' ')[1];
                string file = path == "/api/tags" ? dir + "tags.json" : dir + "..\\repo" + Uri.UnescapeDataString(path);
                bool ok = path == "/api/version" || File.Exists(file);
                byte[] body = path == "/api/version" ? Encoding.UTF8.GetBytes("{\"version\":\"0.0.0\"}") : ok ? File.ReadAllBytes(file) : new byte[0];
                byte[] head = Encoding.ASCII.GetBytes("HTTP/1.1 " + (ok ? "200 OK" : "500 Error") + "\r\nContent-Type: application/json\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n");
                stream.Write(head, 0, head.Length); stream.Write(body, 0, body.Length); stream.Flush();
                client.Client.Shutdown(SocketShutdown.Send);
            }
        }
        return 0;
    }
}
'@)
    $null = & "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$FakeBin\ollama.exe" "$FakeBin\fake.cs"

    # Only the port is changed: the request and its answer are real HTTP.
    Set-Item function:Invoke-RestMethod {
        param([uri]$Uri, $TimeoutSec, [switch]$UseBasicParsing)
        if (-not (Test-Path "$FakeDir\port.txt")) { throw 'offline' }
        Microsoft.PowerShell.Utility\Invoke-RestMethod "http://127.0.0.1:$(Get-Content "$FakeDir\port.txt")$($Uri.PathAndQuery)" -TimeoutSec $TimeoutSec -UseBasicParsing:$UseBasicParsing
    }
    Set-Item function:Read-Host {
        param([string]$Prompt)
        $Person.Asked += $Prompt
        if (-not $Person.Answers.Count) { throw "Nobody expected this question: $Prompt" }
        $answer, $Person.Answers = $Person.Answers
        $answer
    }
    # A PC that is strong enough, unless a test changes it. Sizes in GB.
    Set-Item function:Get-CimInstance {
        param([string]$ClassName)
        if ($Computer.Silent) { throw 'WMI is broken' }
        switch ($ClassName) {
            'Win32_Processor' { [pscustomobject]@{ Name = 'Test  CPU '; NumberOfLogicalProcessors = $Computer.Threads } }
            'Win32_PhysicalMemory' { foreach ($stick in $Computer.Sticks) { [pscustomobject]@{ Capacity = [uint64]($stick * 1GB) } } }
            'Win32_ComputerSystem' { [pscustomobject]@{ TotalPhysicalMemory = [uint64]($Computer.Usable * 1GB) } }
            'Win32_VideoController' {
                [pscustomobject]@{ Name = 'Virtual screen'; PNPDeviceID = 'ROOT\DISPLAY\0000'; AdapterRAM = [uint32]::MaxValue }
                foreach ($card in $Computer.Cards.Keys) { [pscustomobject]@{ Name = $card; PNPDeviceID = 'PCI\VEN_1'; AdapterRAM = [uint32][Math]::Min($Computer.Cards[$card] * 1GB, [uint32]::MaxValue) } }
            }
        }
    }
    Set-Item function:Get-ItemProperty {
        [pscustomobject]@{ DriverDesc = 'Removed card'; 'HardwareInformation.qwMemorySize' = [long]24GB }
        foreach ($card in $Computer.Cards.Keys) { [pscustomobject]@{ DriverDesc = $card; 'HardwareInformation.qwMemorySize' = [long]($Computer.Cards[$card] * 1GB) } }
    }
    function Set-Answer([string[]]$Text = @()) { $Person.Answers = $Text; $env:TEST_PERSON = 'yes' }

    function Install([hashtable]$With = @{}) {
        $options = @{ InstallDir = $Dir; ProfilePath = $Profile1; SkipOllama = $true; OhMyPosh = 'No' }
        foreach ($name in $With.Keys) { $options[$name] = $With[$name] }
        & (Join-Path $Repo 'install.ps1') @options 6>&1 | Out-String
    }
    function Uninstall([hashtable]$With = @{ Force = $true }) {
        & (Join-Path $Repo 'uninstall.ps1') -InstallDir $Dir -ProfilePath $Profile1 @With 6>&1 | Out-String
    }
    function Get-Backup { @(Get-ChildItem (Split-Path $Profile1) -Filter '*.terminalai-backup-*' -ErrorAction Ignore) }
    function Get-Byte([string]$Path) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) }
    function Get-Installed { @(Get-ChildItem $Dir -Recurse -File | ForEach-Object { $_.FullName.Substring($Dir.Length + 1).Replace('\', '/') } | Sort-Object) }
    $script:Shell = (Get-Process -Id $PID).Path
}

AfterAll {
    foreach ($name in $OldEnvironment.Keys) { [Environment]::SetEnvironmentVariable($name, $OldEnvironment[$name]) }
}

Describe 'Setup' {
    BeforeEach {
        $script:Case = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:Dir = Join-Path $Case "it's here\TerminalAI"
        $script:Profile1 = Join-Path $Case 'docs\profile.ps1'
        $script:FakeDir = $Case
        $script:Settings = Join-Path $Case 'settings\settings.json'
        $null = New-Item -ItemType Directory (Split-Path $Profile1), (Split-Path $Settings), "$Case\local" -Force
        [IO.File]::WriteAllText($Settings, '{"language":"en"}')
        $script:Person = @{ Asked = @(); Answers = @() }
        $script:Computer = @{ Threads = 12; Sticks = 8, 8; Usable = 15.8; Cards = @{ 'Test GPU' = 8 }; Silent = $false }
        $env:LOCALAPPDATA = "$Case\local"
        $env:PATH = "$FakeBin;$env:windir\System32;$env:windir\System32\WindowsPowerShell\v1.0"
        $env:TERMINALAI_SETTINGS = $Settings
        $env:TERMINALAI_OMP = ''
        $env:TEST_PERSON = ''
        $env:TEST_OMP = "$Case\omp-installed.exe"
        $env:FAKE_OLLAMA = $Case
    }
    AfterEach { [IO.File]::WriteAllText("$Case\stop", '') }

    Context 'Profiles' {
        It 'round-trips a <Name> profile byte for byte' -ForEach @(
            @{ Name = 'UTF-8'; Encoding = (New-Object Text.UTF8Encoding $false) }
            @{ Name = 'UTF-8 with BOM'; Encoding = (New-Object Text.UTF8Encoding $true) }
            @{ Name = 'UTF-16'; Encoding = [Text.Encoding]::Unicode }
            @{ Name = 'ANSI'; Encoding = [Text.Encoding]::GetEncoding(28591) }
        ) {
            $text = "# caff" + [char]0xE8 + "`r`nSet-Alias ll Get-ChildItem`r`n`r`n"
            [IO.File]::WriteAllText($Profile1, $text, $Encoding)
            $before = Get-Byte $Profile1
            $null = Install
            [IO.File]::ReadAllText($Profile1, $Encoding) | Should -Match 'Import-Module'
            [IO.File]::ReadAllText($Profile1, $Encoding) | Should -Match ('caff' + [char]0xE8)
            Get-Byte (Get-Backup)[0].FullName | Should -Be $before
            $null = Uninstall
            Get-Byte $Profile1 | Should -Be $before
            Test-Path $Dir | Should -BeFalse
        }

        It 'can run twice without a second block or a needless backup' {
            [IO.File]::WriteAllText($Profile1, "'hi'`r`n")
            $null = Install
            $first = [IO.File]::ReadAllText($Profile1)
            Install | Should -Match 'Already enabled in'
            [IO.File]::ReadAllText($Profile1) | Should -Be $first
            (Get-Backup).Count | Should -Be 1
        }

        It 'replaces the TerminalErrorAI prototype line and nothing else' {
            [IO.File]::WriteAllText($Profile1, "'a'`r`n. `"`$env:LOCALAPPDATA\TerminalErrorAI\hook.ps1`"`r`n'b'`r`n")
            $null = Install
            $text = [IO.File]::ReadAllText($Profile1)
            $text | Should -Not -Match 'TerminalErrorAI'
            $text | Should -Match "^'a'\r\n'b'\r\n# >>> TerminalAI"
        }

        It 'never joins lines around the block' {
            [IO.File]::WriteAllText($Profile1, "'no newline at end'")
            $null = Install
            [IO.File]::AppendAllText($Profile1, "'added later'`r`n")
            $null = Uninstall
            [IO.File]::ReadAllText($Profile1) | Should -Be "'no newline at end'`r`n'added later'`r`n"
        }

        It 'keeps your lines when an old block lost its end marker' {
            $mine = "'a'`r`n# >>> TerminalAI >>>`r`nfunction Keep-Me { 1 }`r`n"
            [IO.File]::WriteAllText($Profile1, $mine)
            $null = Install
            $null = Install
            [IO.File]::ReadAllText($Profile1) | Should -Match 'Keep-Me'
            $null = Uninstall
            [IO.File]::ReadAllText($Profile1) | Should -Be $mine
        }

        It 'handles an empty profile' {
            [IO.File]::WriteAllText($Profile1, '')
            $null = Install
            [IO.File]::ReadAllText($Profile1) | Should -Match '^# >>> TerminalAI'
            $null = Uninstall
            (Get-Item $Profile1).Length | Should -Be 0
        }

        It 'creates a missing profile that loads the module in a new shell' {
            Remove-Item (Split-Path $Profile1) -Recurse
            $null = Install
            & $Shell -NoProfile -ExecutionPolicy Bypass -Command ". '$($Profile1.Replace("'", "''"))'; (Get-Module TerminalAI).Name" | Should -Be 'TerminalAI'
            (Get-Backup).Count | Should -Be 0
        }

        It 'does the other profile when one cannot be changed' {
            $other = Join-Path $Case 'docs\other.ps1'
            [IO.File]::WriteAllText($Profile1, "'locked'")
            $lock = [IO.File]::Open($Profile1, 'Open', 'Read', 'None')
            try {
                $out = Install @{ ProfilePath = $Profile1, $other }
                $out | Should -Match '(?s)Could not change\s.*profile\.ps1'
                $out | Should -Match 'Done\.'
                [IO.File]::ReadAllText($other) | Should -Match 'Import-Module'
                { Install } | Should -Throw '*Could not change*'
            }
            finally { $lock.Dispose() }
            [IO.File]::ReadAllText($Profile1) | Should -Be "'locked'"
        }
    }

    Context 'Install and update' {
        It 'installs exactly the listed files' {
            Install | Should -Match 'TerminalAI 2\.\S+ installed in'
            $list = @((Test-ModuleManifest (Join-Path $Repo 'src\TerminalAI.psd1')).FileList | ForEach-Object { $_.Substring("$Repo\src\".Length).Replace('\', '/') })
            Get-Installed | Should -Be @($list + 'TerminalAI.psd1' + 'uninstall.ps1' + 'modelfile' | Select-Object -Unique | Sort-Object)
        }

        It 'lists every file in src' {
            $source = @(Get-ChildItem (Join-Path $Root 'src') -Recurse -File | ForEach-Object { $_.FullName.Substring("$Root\src\".Length).Replace('\', '/') } | Sort-Object)
            $null = Install
            @(Get-Installed) -notmatch '^(uninstall\.ps1|modelfile)$' | Should -Be $source
        }

        It 'updates version 1, keeps the settings, and says what changed' {
            $null = New-Item -ItemType Directory $Dir
            [IO.File]::WriteAllText("$Dir\TerminalAI.psd1", "@{ RootModule = 'TerminalAI.psm1'; ModuleVersion = '1.0.0' }")
            foreach ($file in 'TerminalAI.psm1', 'uninstall.ps1') { [IO.File]::WriteAllText("$Dir\$file", 'old') }
            [IO.File]::WriteAllText("$Dir\notes.txt", 'mine')
            [IO.File]::WriteAllText($Profile1, "'a'`r`n# >>> TerminalAI >>>`r`nif (Test-Path 'x') { Import-Module 'x' -DisableNameChecking }`r`n# <<< TerminalAI <<<`r`n'b'`r`n")
            Save-Setting enabled $false
            $before = Get-Byte $Settings
            $out = Install
            $out | Should -Match 'updated from 1\.0\.0 to 2\.'
            $out | Should -Match 'Your settings were kept'
            $out | Should -Match 'Commands now start with terminalai'
            Get-Byte $Settings | Should -Be $before
            [IO.File]::ReadAllText($Profile1) | Should -Match "^'a'\r\n'b'\r\n# >>> TerminalAI >>>\r\n[^\n]+\r\n# <<< TerminalAI <<<\r\n\z"
            [IO.File]::ReadAllText("$Dir\TerminalAI.psm1") | Should -Not -Be 'old'
            [IO.File]::ReadAllText("$Dir\notes.txt") | Should -Be 'mine'
        }

        It 'uses the default folder, also when the user name has an accent' {
            $env:LOCALAPPDATA = "$Case\caff" + [char]0xE8
            $env:TERMINALAI_SETTINGS = ''
            $folder = "$env:LOCALAPPDATA\TerminalAI"
            & (Join-Path $Repo 'install.ps1') -ProfilePath $Profile1 -SkipOllama -OhMyPosh No 6> $null
            [IO.File]::ReadAllText($Profile1) | Should -Match ([regex]::Escape('Import-Module "$env:LOCALAPPDATA\TerminalAI\TerminalAI.psd1"'))
            & $Shell -NoProfile -ExecutionPolicy Bypass -File $Profile1 | Should -BeNullOrEmpty
            Save-Setting enabled $false
            & (Join-Path $Repo 'uninstall.ps1') -ProfilePath $Profile1 -Force 6> $null
            (Get-ChildItem $folder).Name | Should -Be 'settings.json'
            & (Join-Path $Repo 'uninstall.ps1') -ProfilePath $Profile1 -Force -RemoveSettings 6> $null
            Test-Path $folder | Should -BeFalse
        }

        It 'refreshes the same version' {
            $null = Install
            Remove-Item "$Dir\lang\it.json"
            $out = Install
            $out | Should -Match 'was already installed'
            $out | Should -Not -Match 'Commands now start'
            Test-Path "$Dir\lang\it.json" | Should -BeTrue
        }

        It 'removes files an older version had, and only those' {
            $null = Install
            $manifest = [IO.File]::ReadAllText("$Dir\TerminalAI.psd1")
            [IO.File]::WriteAllText("$Dir\TerminalAI.psd1", ($manifest -replace "FileList\s*=\s*@\(", "`$0'Gone.ps1', 'lang/xx.json', "))
            foreach ($file in 'Gone.ps1', 'lang\xx.json', 'lang\mine.json', 'Mine.ps1') { [IO.File]::WriteAllText("$Dir\$file", '{}') }
            $null = Install
            Test-Path "$Dir\Gone.ps1" | Should -BeFalse
            Test-Path "$Dir\lang\xx.json" | Should -BeFalse
            Test-Path "$Dir\lang\mine.json" | Should -BeTrue
            Test-Path "$Dir\Mine.ps1" | Should -BeTrue
        }

        It 'speaks the saved language' {
            [IO.File]::WriteAllText($Settings, '{"language":"it"}')
            Install | Should -Match 'Installazione di TerminalAI'
        }

        It 'works in a window with strict mode on' {
            Set-StrictMode -Version Latest
            try { Install | Should -Match 'Done\.' } finally { Set-StrictMode -Off }
        }

        It 'does not touch anything when a download fails' {
            [IO.File]::WriteAllText($Profile1, "'hi'")
            $copy = Join-Path $Case 'install.ps1'   # alone in a folder, so it must download
            Copy-Item (Join-Path $Repo 'install.ps1') $copy
            { & $copy -InstallDir $Dir -ProfilePath $Profile1 -SkipOllama -SourceUrl 'http://127.0.0.1:9' 6> $null } | Should -Throw
            [IO.File]::ReadAllText($Profile1) | Should -Be "'hi'"
            Test-Path $Dir | Should -BeFalse
        }

        It 'downloads itself, and what the uninstaller needs' {
            $null = Start-Process "$FakeBin\ollama.exe" serve -WindowStyle Hidden
            for ($i = 0; $i -lt 100 -and -not (Test-Path "$Case\port.txt"); $i++) { Start-Sleep -Milliseconds 100 }
            $url = "http://127.0.0.1:$(Get-Content "$Case\port.txt")"
            $install = [scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Repo 'install.ps1')))
            $uninstall = [scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Repo 'uninstall.ps1')))
            & $install -InstallDir $Dir -ProfilePath $Profile1 -SkipOllama -OhMyPosh No -SourceUrl $url 6> $null
            foreach ($file in 'lang\it.json', 'TerminalAI.psm1') { Get-Byte "$Dir\$file" | Should -Be (Get-Byte "$Repo\src\$file") }
            Get-Byte "$Dir\modelfile" | Should -Be (Get-Byte "$Repo\ollama model\modelfile")
            Remove-Item "$Dir\Common.ps1", "$Dir\OhMyPosh.ps1"
            & $uninstall -InstallDir $Dir -ProfilePath $Profile1 -Force -SourceUrl $url 6> $null
            Test-Path $Dir | Should -BeFalse
            [IO.File]::ReadAllText($Profile1) | Should -Be ''
        }
    }

    Context 'The AI model' {
        BeforeAll {
            function Set-Model([string]$File, [string[]]$Name = @()) {
                [IO.File]::WriteAllText("$FakeDir\$File.json", (@{ models = @($Name | ForEach-Object { @{ name = $_ } }) } | ConvertTo-Json))
            }
            function Get-Run { @([IO.File]::ReadAllLines("$FakeDir\log.txt") -notmatch '^serve') }
        }

        It 'never touches a model listed as <_>' -ForEach 'ps-helper:latest', 'Ps-Helper', 'PS-HELPER:LATEST' {
            Set-Model tags 'llama3:latest', $_
            Install @{ SkipOllama = $false } | Should -Match 'Ps-Helper is already installed and was left as it is'
            Install @{ SkipOllama = $false } | Should -Match 'left as it is'
            Get-Run | Should -BeNullOrEmpty
        }

        It 'creates it from the modelfile, on the server TerminalAI uses' {
            Set-Model tags 'qwen2.5-coder:3b', 'my-ps-helper:latest', 'ps-helper:old'
            $env:OLLAMA_HOST = 'elsewhere:1'
            try {
                Install @{ SkipOllama = $false } | Should -Match 'Ps-Helper created'
                $env:OLLAMA_HOST | Should -Be 'elsewhere:1'
            }
            finally { $env:OLLAMA_HOST = $null }
            Get-Run | Should -HaveCount 1
            Get-Run | Should -Match '^create\|Ps-Helper\|-f\|.*\|127\.0\.0\.1:11434$'
            [IO.File]::ReadAllText("$Case\created.txt") | Should -Be $Modelfile
        }

        It 'downloads the base first when that is missing too' {
            Set-Model tags
            Set-Model after-pull 'qwen2.5-coder:3b'
            Install @{ SkipOllama = $false } | Should -Match 'Downloading qwen2\.5-coder:3b'
            @(Get-Run)[0] | Should -Be 'pull|qwen2.5-coder:3b|127.0.0.1:11434'
            @(Get-Run)[1] | Should -Match '^create'
        }

        It 'leaves a model alone that appeared during the download' {
            Set-Model tags
            Set-Model after-pull 'qwen2.5-coder:3b', 'ps-helper:latest'
            Install @{ SkipOllama = $false } | Should -Match 'left as it is'
            @(Get-Run) | Should -Be 'pull|qwen2.5-coder:3b|127.0.0.1:11434'
        }

        It 'stops when the list is <Name>' -ForEach @(
            @{ Name = 'an error'; Json = $null }
            @{ Name = 'not JSON'; Json = 'hello' }
            @{ Name = 'null'; Json = '{"models":null}' }
            @{ Name = 'another shape'; Json = '{"items":[]}' }
            @{ Name = 'without names'; Json = '{"models":[{"id":"x"}]}' }
        ) {
            if ($Json) { [IO.File]::WriteAllText("$Case\tags.json", $Json) }
            { Install @{ SkipOllama = $false } } | Should -Throw '*did not say which models*'
            Get-Run | Should -BeNullOrEmpty
            Test-Path $Dir | Should -BeFalse
            Test-Path $Profile1 | Should -BeFalse
        }

        It 'shows a strong PC and asks nothing' {
            Set-Model tags 'ps-helper:latest'
            Set-Answer
            $out = Install @{ SkipOllama = $false }
            $out | Should -Match '\+\s+Processor: Test CPU \(12 threads\)'
            $out | Should -Match '\+\s+Memory: 16 GB'
            $out | Should -Match '\+\s+Graphics card: Test GPU \(8 GB\)'
            $out | Should -Match 'Free disk space: \d+ GB'
            $out | Should -Match 'TerminalAI .* installed in'
        }

        It 'counts memory that the graphics part of the processor took, and needs no card' {
            Set-Model tags 'ps-helper:latest'
            Set-Answer
            $Computer.Sticks = 4, 4; $Computer.Usable = 5.9; $Computer.Cards = @{ 'Small GPU' = 2 }
            $out = Install @{ SkipOllama = $false }
            $out | Should -Match '\+\s+Memory: 8 GB'
            $out | Should -Match 'No graphics card with 4 GB or more'
            $out | Should -Match 'installed in'
        }

        It 'installs nothing on a weak PC (<Part>) after "<Answer>"' -ForEach @(
            @{ Part = 'Memory'; Value = @{ Sticks = @(4); Usable = 3.9 }; Text = '!\s+Memory: 4 GB - at least 8 needed'; Answer = '' }
            @{ Part = 'virtual PC'; Value = @{ Sticks = @(); Usable = 4 }; Text = '!\s+Memory: 4 GB - at least 8 needed'; Answer = 'n' }
            @{ Part = 'Processor'; Value = @{ Threads = 2 }; Text = '!\s+Processor: Test CPU \(2 threads\) - at least 4 needed'; Answer = 'n' }
        ) {
            Set-Model tags
            foreach ($name in $Value.Keys) { $Computer[$name] = $Value[$name] }
            Set-Answer $Answer
            $out = Install @{ SkipOllama = $false }
            $out | Should -Match $Text
            $out | Should -Match 'Nothing was installed\.'
            $Person.Asked | Should -Be '  ? Are you sure you want to install TerminalAI? Your computer is too weak. (y/N)'
            Test-Path "$Case\log.txt" | Should -BeFalse   # Ollama was not even started
            Test-Path $Dir | Should -BeFalse
            Test-Path $Profile1 | Should -BeFalse
        }

        It 'installs on a weak PC after a yes, and does not ask again for an update' {
            Set-Model tags 'ps-helper:latest'
            $Computer.Sticks = @(4); $Computer.Usable = 4
            Set-Answer 'y'
            Install @{ SkipOllama = $false } | Should -Match 'installed in'
            Install @{ SkipOllama = $false } | Should -Match 'its files were refreshed'
            $Person.Asked | Should -HaveCount 1
        }

        It 'goes on when nobody can answer' {
            Set-Model tags 'ps-helper:latest'
            $Computer.Threads = 1
            $out = Install @{ SkipOllama = $false }
            $out | Should -Match 'at least 4 needed'
            $out | Should -Match 'installed in'
        }

        It 'does not call a PC weak when Windows tells nothing about it' {
            Set-Model tags 'ps-helper:latest'
            Set-Answer
            $Computer.Silent = $true
            $out = Install @{ SkipOllama = $false }
            $out | Should -Not -Match 'Processor|Memory'
            $out | Should -Match 'installed in'
        }

        It 'asks in Italian' {
            Set-Model tags
            [IO.File]::WriteAllText($Settings, '{"language":"it"}')
            $Computer.Threads = 2
            Set-Answer 'no'
            $null = Install @{ SkipOllama = $false }
            "$($Person.Asked)" | Should -Match ('Vuoi davvero installare TerminalAI\? Il tuo computer ' + [char]0xE8 + ' troppo debole\.')
        }

        It 'stops before the profile when <_> fails' -ForEach 'pull', 'create' {
            Set-Model tags
            [IO.File]::WriteAllText("$Case\fail-$_", '')
            { Install @{ SkipOllama = $false } } | Should -Throw '*Could not set up Ps-Helper*'
            Test-Path $Profile1 | Should -BeFalse
        }
    }

    Context 'The AI model, with every stream captured' {
        # 5.1 turns what a program writes to stderr into errors then, like ISE does.
        It 'takes progress for progress, and only a failure for a failure' {
            [IO.File]::WriteAllText("$Case\tags.json", '{"models":[]}')
            $options = @{ InstallDir = $Dir; ProfilePath = $Profile1; OhMyPosh = 'No' }
            $out = & (Join-Path $Repo 'install.ps1') @options *>&1 | Out-String
            $out | Should -Match 'pull progress'
            $out | Should -Match 'create progress'
            $out | Should -Match 'Ps-Helper created'
            [IO.File]::WriteAllText("$Case\fail-create", '')
            { & (Join-Path $Repo 'install.ps1') @options *>&1 } | Should -Throw '*Could not set up Ps-Helper*'
        }

        It 'stops when the program cannot start' {
            [IO.File]::WriteAllText("$Case\tags.json", '{"models":[{"name":"qwen2.5-coder:3b"}]}')
            $null = New-Item -ItemType Directory "$Case\broken"
            [IO.File]::WriteAllText("$Case\broken\ollama.exe", 'not a program')
            $env:PATH = "$Case\broken;$env:PATH"
            & "$env:windir\System32\cmd.exe" /c exit 0   # an old exit code must not count
            { Install @{ SkipOllama = $false } } | Should -Throw
            Test-Path $Profile1 | Should -BeFalse
        }
    }

    Context 'The Oh My Posh question' {
        It 'does not ask when it is already there' {
            Set-Answer
            $env:TERMINALAI_OMP = "$FakeBin\ollama.exe"
            Install @{ OhMyPosh = 'Ask' } | Should -Match 'Oh My Posh found'
            Save-Setting ohMyPosh $true
            Install @{ OhMyPosh = 'Ask' } | Should -Not -Match 'Oh My Posh'
            [IO.File]::ReadAllText($Profile1) | Should -Not -Match 'Oh My Posh'
        }

        It 'remembers a no' {
            Set-Answer 'what', ''
            $null = Install @{ OhMyPosh = 'Ask' }
            $Person.Asked | Should -HaveCount 2
            $null = Install @{ OhMyPosh = 'Ask' }
            $Person.Asked | Should -HaveCount 2
            (Read-Settings).ohMyPosh | Should -BeFalse
            Test-Path "$env:TEST_OMP.log" | Should -BeFalse
            [IO.File]::ReadAllText($Profile1) | Should -Not -Match 'Oh My Posh'
        }

        It 'sets everything up after a yes' {
            [IO.File]::WriteAllText($Profile1, "'mine'`r`n")
            $before = Get-Byte $Profile1
            [IO.File]::WriteAllText($env:TEST_OMP, '')
            Set-Answer 'y'
            Install @{ OhMyPosh = 'Ask' } | Should -Match 'Oh My Posh set up in'
            $text = [IO.File]::ReadAllText($Profile1)
            $text | Should -Match "(?s)^'mine'\r\n.*# >>> TerminalAI Oh My Posh >>>.*theme\.omp\.json.*# <<< TerminalAI Oh My Posh <<<\s+# >>> TerminalAI >>>.*# <<< TerminalAI <<<\r\n\z"
            (Read-Settings).ohMyPosh | Should -BeTrue
            $null = Install @{ OhMyPosh = 'Ask' }
            [IO.File]::ReadAllText($Profile1) | Should -Be $text
            $null = Uninstall @{ Force = $true; RemoveOhMyPosh = $true }
            Get-Byte $Profile1 | Should -Be $before
            Test-Path $Dir | Should -BeFalse
        }

        It 'continues when the installation fails' {
            Set-Answer 'yes'
            $out = Install @{ OhMyPosh = 'Ask' }
            $out | Should -Match 'Oh My Posh could not be installed'
            $out | Should -Match 'Done\.'
            (Read-Settings).ohMyPosh | Should -BeFalse
            [IO.File]::ReadAllText($Profile1) | Should -Not -Match 'Oh My Posh'
        }

        It 'neither asks nor remembers when nobody is there' {
            Install @{ OhMyPosh = 'Ask' } | Should -Match 'Done\.'
            (Read-Settings).ohMyPoshAsked | Should -BeFalse
            Test-Path "$env:TEST_OMP.log" | Should -BeFalse
        }

        It 'takes Yes and No from the command line' {
            [IO.File]::WriteAllText($env:TEST_OMP, '')
            $null = Install @{ OhMyPosh = 'No' }
            Test-Path "$env:TEST_OMP.log" | Should -BeFalse
            $null = Install @{ OhMyPosh = 'Yes' }
            [IO.File]::ReadAllText($Profile1) | Should -Match 'Oh My Posh'
        }
    }

    Context 'Uninstall' {
        BeforeEach {
            [IO.File]::WriteAllText($Profile1, "'mine'`r`n")
            [IO.File]::WriteAllText($env:TEST_OMP, '')
            $script:Before = Get-Byte $Profile1
        }

        It 'changes nothing after <Name>' -ForEach @(@{ Name = 'Enter'; Answer = '' }, @{ Name = 'no'; Answer = 'n' }) {
            $null = Install
            $files = Get-Installed
            $profileText = Get-Byte $Profile1
            Set-Answer $Answer
            Uninstall @{} | Should -Match 'Nothing was removed'
            Get-Installed | Should -Be $files
            Get-Byte $Profile1 | Should -Be $profileText
        }

        It 'changes nothing when nobody can answer' {
            $null = Install
            $files = Get-Installed
            Uninstall @{} | Should -Match 'Add -Force'
            Get-Installed | Should -Be $files
            [IO.File]::ReadAllText($Profile1) | Should -Match 'Import-Module'
        }

        It 'asks about the settings: <Name>' -ForEach @(@{ Name = 'Enter keeps them'; Answer = ''; Kept = $true }, @{ Name = 'no removes them'; Answer = 'n'; Kept = $false }) {
            $null = Install
            Set-Answer 'y', $Answer
            $out = Uninstall @{}
            $Person.Asked | Should -HaveCount 2
            Test-Path $Settings | Should -Be $Kept
            $out -match 'Settings kept in' | Should -Be $Kept
            Test-Path $Dir | Should -BeFalse
            Get-Byte $Profile1 | Should -Be $Before
        }

        It 'asks about our Oh My Posh block: <Name>' -ForEach @(@{ Name = 'Enter keeps it'; Answer = ''; Kept = $true }, @{ Name = 'yes removes it'; Answer = 'y'; Kept = $false }) {
            $null = Install @{ OhMyPosh = 'Yes' }
            Set-Answer 'y', '', $Answer
            $null = Uninstall @{}
            $Person.Asked | Should -HaveCount 3
            $text = [IO.File]::ReadAllText($Profile1)
            $text | Should -Not -Match 'Import-Module'
            if ($Kept) {
                $text | Should -Match '# >>> TerminalAI Oh My Posh >>>'
                Get-Installed | Should -Be 'theme.omp.json'
            }
            else {
                Get-Byte $Profile1 | Should -Be $Before
                Test-Path $Dir | Should -BeFalse
            }
        }

        It 'asks nothing with -Force, and keeps what may be wanted' {
            $null = Install @{ OhMyPosh = 'Yes' }
            Set-Answer
            Uninstall | Should -Match 'Done\.'
            $Person.Asked | Should -BeNullOrEmpty
            Test-Path $Settings | Should -BeTrue
            Get-Installed | Should -Be 'theme.omp.json'
        }

        It 'removes the rest with the switches' {
            $null = Install @{ OhMyPosh = 'Yes' }
            $null = Uninstall @{ Force = $true; RemoveOhMyPosh = $true; RemoveSettings = $true }
            Test-Path $Settings | Should -BeFalse
            Test-Path $Dir | Should -BeFalse
            Get-Byte $Profile1 | Should -Be $Before
        }

        It 'leaves files it does not own' {
            $null = Install
            foreach ($file in 'notes.txt', 'lang\mine.txt') { [IO.File]::WriteAllText("$Dir\$file", 'mine') }
            $prompts = New-Item -ItemType Directory (Join-Path (Split-Path $Settings) 'omp')
            foreach ($file in '0123456789AB.json', '0123456789AB.theme.json', 'mine.json') { [IO.File]::WriteAllText("$prompts\$file", '{}') }
            $null = Uninstall
            Get-Installed | Should -Be 'lang/mine.txt', 'notes.txt'
            (Get-ChildItem $prompts).Name | Should -Be 'mine.json'
        }

        It 'finishes when one profile cannot be changed' {
            $other = Join-Path $Case 'docs\other.ps1'
            $null = Install @{ ProfilePath = $Profile1, $other }
            $lock = [IO.File]::Open($Profile1, 'Open', 'Read', 'None')
            try {
                $out = & (Join-Path $Repo 'uninstall.ps1') -InstallDir $Dir -ProfilePath $Profile1, $other -Force 6>&1 | Out-String
            }
            finally { $lock.Dispose() }
            $out | Should -Match '(?s)Could not change\s.*profile\.ps1'
            $out | Should -Match 'Done\.'
            [IO.File]::ReadAllText($other) | Should -Be ''
            Get-Installed | Should -Be 'theme.omp.json'   # nobody could see whether that profile needs it
            $null = Uninstall
            Test-Path $Dir | Should -BeFalse
        }

        It 'keeps the theme of a profile it cannot read: <Name>' -ForEach @(@{ Name = '-Force'; Asks = $false }, @{ Name = 'Enter'; Asks = $true }) {
            $null = Install @{ OhMyPosh = 'Yes' }
            Set-Answer 'y', ''
            $lock = [IO.File]::Open($Profile1, 'Open', 'Read', 'None')
            try { Uninstall @{ Force = -not $Asks } | Should -Match '(?s)Could not change\s.*profile\.ps1' } finally { $lock.Dispose() }
            $Person.Asked | Should -HaveCount $(if ($Asks) { 2 } else { 0 })
            [IO.File]::ReadAllText($Profile1) | Should -Match '# >>> TerminalAI Oh My Posh >>>'
            Get-Installed | Should -Be 'theme.omp.json'
        }

        It 'only names the models, and never runs Ollama' {
            $null = Install
            $out = Uninstall
            $out | Should -Match 'ollama rm Ps-Helper'
            $out | Should -Match 'ollama rm qwen2\.5-coder:3b'
            Test-Path "$Case\log.txt" | Should -BeFalse
        }

        It 'finds its own folder and gives the window its prompt back when the module calls it' {
            $null = Install
            # The real Documents folder cannot be redirected, so this copy looks elsewhere.
            $script = "$Dir\uninstall.ps1"
            $text = [IO.File]::ReadAllText($script).Replace("[Environment]::GetFolderPath('MyDocuments')", '$env:TEST_DOCUMENTS')
            $text | Should -Match 'TEST_DOCUMENTS'
            [IO.File]::WriteAllText($script, $text.Replace('if (-not $Force)', 'if ($false)'))
            $env:TEST_DOCUMENTS = "$Case\docs"
            $null = New-Item -ItemType Directory "$Case\docs\WindowsPowerShell"
            Copy-Item $Profile1 "$Case\docs\WindowsPowerShell\Microsoft.PowerShell_profile.ps1"
            Remove-Item $Settings
            [IO.File]::WriteAllText("$Case\window.ps1", @'
function global:prompt { 'MINE> ' }
Import-Module '{0}' -Global -DisableNameChecking
$hooked = "$function:prompt" -ne " 'MINE> ' "
$null = terminalai uninstall 6>&1
$first = prompt
"$hooked|$first|$([bool](Get-Module TerminalAI))|$([bool](Get-Command outputask -ErrorAction Ignore))|$(prompt)"
'@.Replace('{0}', "$Dir\TerminalAI.psd1".Replace("'", "''")))
            & $Shell -NoProfile -ExecutionPolicy Bypass -File "$Case\window.ps1" | Select-Object -Last 1 | Should -Be 'True|MINE> |False|False|MINE> '
            Test-Path $Dir | Should -BeFalse
            Get-Byte "$Case\docs\WindowsPowerShell\Microsoft.PowerShell_profile.ps1" | Should -Be $Before
        }
    }
}
