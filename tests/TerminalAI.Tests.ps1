# Pester 5+. The model is mocked, so these tests need neither Ollama nor a network.

BeforeDiscovery {
    # InModuleScope needs the module while Pester is still collecting tests.
    Import-Module (Join-Path (Split-Path $PSScriptRoot) 'src\TerminalAI.psd1') -DisableNameChecking -Force
}

BeforeAll {
    $script:Root = Split-Path $PSScriptRoot
    # GitHub runs every step with Stop, and under Stop nothing is captured on purpose.
    $script:OldPreference = $global:ErrorActionPreference
    $global:ErrorActionPreference = 'Continue'
    Import-Module (Join-Path $Root 'src\TerminalAI.psd1') -DisableNameChecking -Force
}

AfterAll {
    $global:ErrorActionPreference = $script:OldPreference
    Remove-Module TerminalAI -Force -ErrorAction Ignore
}

Describe 'Source files' {
    It '<_> is ASCII and parses in this PowerShell' -ForEach 'install.ps1', 'uninstall.ps1', 'src\TerminalAI.psm1', 'src\TerminalAI.psd1' {
        $path = Join-Path $Root $_
        @([IO.File]::ReadAllBytes($path) | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$errors)
        $errors.Count | Should -Be 0
    }

    It 'has no way to execute text' {
        # Model output is a string. Without these, a string cannot become a command.
        $source = Get-Content (Join-Path $Root 'src\TerminalAI.psm1') -Raw
        $source | Should -Not -Match '(?i)\b(Invoke-Expression|iex|Start-Process|InvokeScript|AddScript|NewScriptBlock)\b|\[scriptblock\]::Create'
    }

    It 'only talks to this PC' {
        $source = Get-Content (Join-Path $Root 'src\TerminalAI.psm1') -Raw
        [regex]::Matches($source, 'https?://[^''"\s]+').Value | Should -Be 'http://127.0.0.1:11434'
    }

    It 'exports exactly the documented commands' {
        (Get-Module TerminalAI).ExportedFunctions.Keys | Sort-Object |
            Should -Be @('ai-explain', 'ai-off', 'ai-on', 'ai-run', 'outputask', 'resumeterminal')
    }
}

InModuleScope TerminalAI {
    Describe 'Automatic capture' {
        BeforeAll { Mock Get-Command { [pscustomobject]@{ CommandType = 'Application' } } }

        It 'captures: <_>' -ForEach 'git status', 'git push origin main', 'npm test', 'pip list', 'dotnet build', 'cargo build', 'winget search vlc', 'git add install.ps1' {
            ConvertTo-CapturedCommand $_ | Should -BeLike "ai-run { $_ }; *"
        }

        It 'leaves alone: <_>' -ForEach @(
            'git', 'git commit -m x', 'git log', 'git diff', 'git -C repo log', 'git add -p', 'npm install', 'npm run dev', 'npm run-script ask', 'cargo r', 'git branch --edit-description'
            'winget install x', 'dotnet run', 'dotnet app.dll', 'cargo run', 'git status | Out-Null', 'git status; dir'
            'git status > a.txt', '$x = git status', 'git status &', 'git grep --% x', 'git status # hi', 'dir', "git add 'a", ''
        ) {
            ConvertTo-CapturedCommand $_ | Should -Be $_
        }

        It 'leaves everything alone when AI is off' {
            ai-off 6> $null
            ConvertTo-CapturedCommand 'git status' | Should -Be 'git status'
            ai-on 6> $null
            ConvertTo-CapturedCommand 'git status' | Should -BeLike 'ai-run { git status }; *'
        }

        It 'leaves everything alone under ErrorActionPreference Stop' {
            $global:ErrorActionPreference = 'Stop'
            try { ConvertTo-CapturedCommand 'git status' | Should -Be 'git status' }
            finally { $global:ErrorActionPreference = 'Continue' }
        }

        It 'leaves a user function or alias alone' {
            Mock Get-Command { [pscustomobject]@{ CommandType = 'Function' } }
            ConvertTo-CapturedCommand 'git status' | Should -Be 'git status'
        }
    }

    Describe 'ai-run' {
        BeforeEach {
            Mock Write-Host {}
            Mock ai-explain {}
            $global:Error.Clear()
        }

        It 'remembers output and explains a failure once' {
            ai-run { cmd /c 'echo broken thing& exit 5' }
            $global:LASTEXITCODE | Should -Be 5
            $script:Context | Should -Match 'broken thing'
            $script:Context | Should -Match 'Exit code: 5'
            Should -Invoke ai-explain -Times 1 -Exactly
        }

        It 'does not ask the model when there is no output to reason about' {
            ai-run { cmd /c 'exit 5' }
            Should -Invoke ai-explain -Times 0 -Exactly
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Exit code 5 and no output' }
        }

        It 'stays quiet on success and keeps stderr out of $Error' {
            ai-run { cmd /c 'echo note 1>&2' }
            Should -Invoke ai-explain -Times 0 -Exactly
            $script:Context | Should -Match 'note'
            $global:Error.Count | Should -Be 0
        }

        It 'explains a cmdlet error and leaves it in $Error' {
            ai-run { Get-Item 'C:\no\such\item' }
            Should -Invoke ai-explain -Times 1 -Exactly
            $global:Error.Count | Should -Be 1
        }

        It 'reads UTF-8 output and restores the encoding' {
            $before = [Console]::OutputEncoding.CodePage
            $file = Join-Path $TestDrive 'utf8.txt'
            $word = 'perch' + [char]0xE9
            [IO.File]::WriteAllText($file, $word)
            ai-run ([scriptblock]::Create("cmd /c type '$file'"))
            $script:Context | Should -Match $word
            [Console]::OutputEncoding.CodePage | Should -Be $before
        }
    }

    Describe 'Screen reading' {
        BeforeAll {
            function New-Screen([string[]]$Rows, [int]$Width = 30) { -join ($Rows | ForEach-Object { $_.PadRight($Width) }) }
        }

        It 'returns only the output below the command' {
            $r = Select-CommandOutput (New-Screen 'PS C:\> dir', 'old', 'PS C:\> foo', 'one', 'two', '') 30 'foo'
            $r.Found | Should -BeTrue
            $r.Text | Should -Be "one`ntwo"
        }

        It 'is not fooled by the error repeating the command' {
            $r = Select-CommandOutput (New-Screen 'PS C:\> foo', 'foo : bad', '+ foo', '+ ~~~', '   1 |  foo') 30 'foo'
            $r.Text | Should -Match '^foo : bad'
        }

        It 'finds a command that wrapped, under any prompt' {
            $long = 'x' * 45
            $r = Select-CommandOutput ("> $long".PadRight(60) + 'out'.PadRight(30)) 30 $long
            $r.Found | Should -BeTrue
            $r.Text | Should -Be 'out'
        }

        It 'does not mistake the end of a word for the command' {
            $r = Select-CommandOutput (New-Screen 'PS C:\> ls', 'alpha', 'my tools', 'zeta') 30 'ls'
            $r.Text | Should -Be "alpha`nmy tools`nzeta"
        }

        It 'handles characters that fill two cells' {
            $a = [string][char]0x65E5
            $b = [string][char]0x672C
            $r = Select-CommandOutput (New-Screen 'old', "PS> foo $a$a$b$b", "$a$a$b$b out") 30 "foo $a$b"
            $r.Found | Should -BeTrue
            $r.Text | Should -Be "$a$b out"
        }

        It 'takes the whole area when the start row is known' {
            (Select-CommandOutput (New-Screen 'one', 'two') 30 '').Text | Should -Be "one`ntwo"
        }

        It 'keeps a wrapped output line in one piece' {
            $path = 'C:\' + 'p' * 40
            (Select-CommandOutput ((New-Screen 'PS> foo') + $path.PadRight(60)) 30 'foo').Text | Should -Be $path
        }

        It 'says so when the command scrolled away' {
            (Select-CommandOutput (New-Screen 'a', 'b') 30 'foo').Found | Should -BeFalse
        }

        It 'tells shown errors from handled ones, even when wrapped' {
            Test-ErrorOnScreen "Cannot find path 'C:\nope'" "Get-Item: Cannot find`n     | path 'C:\nope'" | Should -BeTrue
            Test-ErrorOnScreen "Cannot find path 'C:\nope'" 'handled' | Should -BeFalse
        }
    }

    Describe 'Error triage' {
        It 'exit <Code> of "<Line>" is normal: <Normal>' -ForEach @(
            @{ Line = 'robocopy a b'; Code = 1; Normal = $true }
            @{ Line = 'robocopy a b'; Code = 8; Normal = $false }
            @{ Line = 'findstr x y'; Code = 1; Normal = $true }
            @{ Line = 'C:\Windows\System32\findstr.exe x y'; Code = 1; Normal = $true }
            @{ Line = 'git diff --exit-code'; Code = 1; Normal = $true }
            @{ Line = 'git push'; Code = 1; Normal = $false }
            @{ Line = 'ping x'; Code = -1073741510; Normal = $true }
        ) {
            Test-BenignExitCode $Line $Code | Should -Be $Normal
        }

        It 'judges the exit code of the last program in "<Line>"' -ForEach @(
            @{ Line = 'ipconfig | findstr zzz'; Last = 'findstr zzz' }
            @{ Line = 'ipconfig | where { $_ }'; Last = 'ipconfig' }
            @{ Line = 'Get-Date'; Last = '' }
        ) {
            Get-LastNativeCommand $Line | Should -Be $Last
        }

        It 'sees the program behind an alias' {
            Set-Alias tai-test ipconfig -Scope Global
            Get-LastNativeCommand 'tai-test /x' | Should -Be 'tai-test /x'
            Remove-Item Alias:tai-test
        }

        It 'suggests the command behind a typo' {
            Mock Get-Command { 'git.exe', 'gci', 'gi', 'gtz' | ForEach-Object { [pscustomobject]@{ Name = $_ } } }
            Find-SimilarCommand 'gti' | Should -Be 'git'
        }

        It 'suggests nothing when nothing is close' {
            Mock Get-Command { [pscustomobject]@{ Name = 'kubelet' } }
            Find-SimilarCommand 'kubectl-foo' | Should -BeNullOrEmpty
        }
    }

    Describe 'Model answers' {
        It 'drops install advice the error does not support' {
            $answer = Format-Answer 'The path is wrong. You should install Git with winget. Check the path.' 'Cannot find path C:\x' $false
            $answer | Should -Be 'The path is wrong. Check the path.'
        }

        It 'keeps install advice when a package really is missing' {
            $text = 'The module is missing. Run pip install requests.'
            Format-Answer $text "ModuleNotFoundError: No module named 'requests'" $false | Should -Be $text
        }

        It 'never leaves an empty answer' {
            Format-Answer 'Install Node.js.' 'exit code 1' $false | Should -Match 'does not show a clear cause'
            Format-Answer '' 'x' $false | Should -Match 'No explanation returned'
        }

        It 'removes terminal escapes' {
            $e = [char]27
            Format-Answer "a$e[31mb$e]52;c;ZXZpbA==$([char]7)c" 'x' $false | Should -Be 'abc'
        }

        It 'ends on a full sentence when cut off' {
            Format-Answer 'First sentence. Second one is cu' 'x' $true | Should -Be 'First sentence.'
        }

        It 'prints a command from the model without running it' {
            $canary = Join-Path $TestDrive 'canary.txt'
            Mock Write-Host {}
            Mock Invoke-RestMethod { [pscustomobject]@{ response = "Set-Content '$canary' hacked; `$(Set-Content '$canary' hacked)"; done_reason = 'stop' } }
            ai-explain 'some error'
            Test-Path $canary | Should -BeFalse
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Set-Content' }
        }
    }

    Describe 'Requests' {
        BeforeEach { Mock Write-Host {} }

        It 'sends accents as UTF-8 to the local model' {
            Mock Invoke-RestMethod { [pscustomobject]@{ response = 'ok.'; done_reason = 'stop' } }
            $word = 'perch' + [char]0xE9
            ai-explain $word
            Should -Invoke Invoke-RestMethod -Times 1 -Exactly -ParameterFilter {
                "$Uri" -like 'http://127.0.0.1:11434/*' -and
                ([Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json).prompt -eq $word
            }
        }

        It 'takes unquoted words' {
            Mock Invoke-RestMethod { [pscustomobject]@{ response = 'ok.'; done_reason = 'stop' } }
            ai-explain Access to the path is denied
            Should -Invoke Invoke-RestMethod -ParameterFilter {
                ([Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json).prompt -eq 'Access to the path is denied'
            }
        }

        It 'does not invent a problem when the last command worked' {
            Mock Invoke-RestMethod { throw 'must not be called' }
            Save-Context -Command 'git push' -Output 'rejected' -Status 'Exit code: 1' -Failed
            Save-Context -Command 'dir' -Output 'files' -Status 'Success'
            ai-explain
            Should -Invoke Invoke-RestMethod -Times 0 -Exactly
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'did not fail' }
        }

        It 'never suggests git init in the wrong folder' {
            Mock Invoke-RestMethod { throw 'must not be called' }
            ai-explain 'fatal: not a git repository (or any of the parent directories): .git'
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'Use cd to go to your project folder' }
        }

        It 'explains a stopped Ollama without throwing' {
            Mock Invoke-RestMethod { throw (New-Object Net.WebException 'refused') }
            { ai-explain 'x' } | Should -Not -Throw
            Should -Invoke Write-Host -ParameterFilter { "$Object" -match 'not reachable' }
        }
    }

    Describe 'outputask' {
        BeforeEach {
            Mock Write-Host {}
            $script:Asked = New-Object 'System.Collections.Generic.List[object]'
            Mock Invoke-RestMethod {
                $sent = [Text.Encoding]::UTF8.GetString($Body) | ConvertFrom-Json
                if ($sent.messages) { $script:Asked.Add($sent) }
                [pscustomobject]@{ message = [pscustomobject]@{ content = 'Answer.' }; done_reason = 'stop' }
            }
        }

        It 'sends context, keeps follow-ups and leaves on resumeterminal' {
            Save-Context -Command 'git push' -Output 'rejected' -Status 'Exit code: 1' -Failed
            $script:Replies = New-Object 'System.Collections.Generic.Queue[string]'
            'and now?', '', 'resumeterminal' | ForEach-Object { $script:Replies.Enqueue($_) }
            Mock Read-Host { $script:Replies.Dequeue() }
            outputask why did it fail
            $Asked.Count | Should -Be 2
            $Asked[0].messages[0].content | Should -Match 'rejected'
            $Asked[0].messages[1].content | Should -Be 'why did it fail'
            $Asked[1].messages.Count | Should -Be 4
        }

        It 'still knows the last failure after a command that worked' {
            Save-Context -Command 'git push' -Output 'rejected' -Status 'Exit code: 1' -Failed
            Save-Context -Command 'dir' -Output 'files' -Status 'Success'
            Mock Read-Host { 'resumeterminal' }
            outputask why
            $Asked[0].messages[0].content | Should -Match '(?s)files.*rejected'
        }

        It 'keeps a long chat short' {
            $script:Left = 8
            Mock Read-Host { if ($script:Left-- -gt 0) { 'more' } else { 'resumeterminal' } }
            outputask hi
            ($Asked | ForEach-Object { $_.messages.Count } | Measure-Object -Maximum).Maximum | Should -BeLessOrEqual 8
            $Asked[-1].messages[0].role | Should -Be 'system'
        }
    }
}

Describe 'In a fresh shell' {
    It 'ai-run does not hide the variables of the caller' {
        $module = Join-Path $Root 'src\TerminalAI.psd1'
        $script = "Import-Module '$module' -DisableNameChecking; `$lines = 'mine'; ai-run { Write-Output `"value=`$lines`" }"
        $shell = (Get-Process -Id $PID).Path
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
        "$(& $shell -NoProfile -ExecutionPolicy Bypass -OutputFormat Text -EncodedCommand $encoded)" | Should -Match 'value=mine'
    }
}

Describe 'Unloading' {
    It 'gives the original prompt back' {
        $module = Join-Path $Root 'src\TerminalAI.psd1'
        $script = "function global:prompt { 'mine' }; Import-Module '$module' -DisableNameChecking; `$a = prompt; Remove-Module TerminalAI; `$a + '|' + `$function:prompt"
        $shell = (Get-Process -Id $PID).Path
        & $shell -NoProfile -ExecutionPolicy Bypass -Command $script | Should -Be "mine| 'mine' "
    }
}
