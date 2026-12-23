@{
    RootModule           = 'TerminalAI.psm1'
    ModuleVersion        = '1.0.0'
    GUID                 = '7c0b1c0e-5f0a-4b52-9d1e-3a5f6e2b8c41'
    Author               = 'AlbertinoTheCoder'
    Copyright            = '(c) 2026 AlbertinoTheCoder. MIT License.'
    Description          = 'Short, local explanations for PowerShell errors, powered by Ollama.'
    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport    = @('ai-explain', 'ai-run', 'ai-on', 'ai-off', 'outputask', 'resumeterminal')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            Tags       = @('PowerShell', 'Ollama', 'AI', 'Windows', 'Terminal')
            LicenseUri = 'https://github.com/AlbertinoTheCoder/TerminalAI/blob/main/LICENSE'
            ProjectUri = 'https://github.com/AlbertinoTheCoder/TerminalAI'
        }
    }
}
