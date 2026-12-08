# =============================================================================
# PSScriptAnalyzerSettings.psd1
#
# Severity Error/Warning only: informational style rules are not actionable in
# a CLI tool that prints progress to the console.
#
# Version:  0.2.0
# Updated:  2026-12-07 CST
# =============================================================================
@{
    Severity = @('Error', 'Warning')

    ExcludeRules = @(
        # These scripts are console tools; host output is the interface.
        'PSAvoidUsingWriteHost'
        # -WhatIf/ShouldProcess is used instead of per-call confirmation prompts.
        'PSUseShouldProcessForStateChangingFunctions'
        # Parameters are documented through comment-based help, not inline.
        'PSReviewUnusedParameter'
    )
}
