@{
    RootModule           = 'TerminalAI.psm1'
    ModuleVersion        = '2.0.0'
    GUID                 = '7c0b1c0e-5f0a-4b52-9d1e-3a5f6e2b8c41'
    Author               = 'AlbertinoTheCoder'
    Copyright            = '(c) 2026 AlbertinoTheCoder. MIT License.'
    Description          = 'Short, local explanations for PowerShell errors, powered by Ollama.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @('terminalai', 'outputask', 'resumeterminal')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    # Everything the installer has to fetch, relative to this file.
    FileList             = @(
        'TerminalAI.psd1'
        'TerminalAI.psm1'
        'Common.ps1'
        'OhMyPosh.ps1'
        'theme.omp.json'
        'lang/en.json'
        'lang/it.json'
    )
    PrivateData          = @{
        PSData = @{
            Tags       = @('PowerShell', 'Ollama', 'AI', 'Windows', 'Terminal')
            LicenseUri = 'https://github.com/AlbertinoTheCoder/TerminalAI/blob/main/LICENSE'
            ProjectUri = 'https://github.com/AlbertinoTheCoder/TerminalAI'
        }
    }
}
