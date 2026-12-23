@{
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'                        # talking to the person is the whole point
        'PSUseApprovedVerbs'                           # ai-on, ai-off and friends are the product's names
        'PSUseShouldProcessForStateChangingFunctions'  # private helpers, not public cmdlets
        'PSAvoidGlobalVars'                            # $Error and $LASTEXITCODE are global
    )
}
