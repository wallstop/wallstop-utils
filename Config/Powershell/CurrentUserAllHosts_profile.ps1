# CurrentUserAllHosts profile: intentionally minimal.
#
# This file loads before the CurrentUserCurrentHost profile in every host,
# so session-independent definitions belong here and interactive-only setup
# (PSReadLine, pshazz) belongs in the CurrentHost profile only. Repeating
# interactive setup here would run it twice per shell startup; omitting it
# here keeps redirected/non-interactive hosts (scripts, CI, agent shells)
# at bare-pwsh startup cost. See Microsoft.PowerShell_profile.ps1.

# Local LLM launcher (D:\LLMTest)
function go { & 'D:\LLMTest\go.ps1' @args }
