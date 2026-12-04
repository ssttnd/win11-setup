# Turns off Windows 11-only features that Windows 7 never had. All registry changes are journaled (undoable).
@{
    Name  = 'Debloat'
    Apply = {
        $m   = 'Debloat'
        $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'

        # Widgets (policy works even where TaskbarDa is locked by UCPD on 24H2+)
        Set-Reg $m 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0
        # Copilot
        Set-Reg $m 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
        Set-Reg $m 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
        Set-Reg $m $adv 'ShowCopilotButton' 0
        # Chat / Teams button, Task View button
        Set-Reg $m $adv 'TaskbarMn' 0
        Set-Reg $m $adv 'ShowTaskViewButton' 0
        # Recall and Click to Do
        Set-Reg $m 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1
        Set-Reg $m 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'AllowRecallEnablement' 0
        Set-Reg $m 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableClickToDo' 1
        # Web results and Bing in search
        Set-Reg $m 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1
        # Snap layouts flyout on the maximize button (Win7 had Aero Snap by drag only)
        Set-Reg $m $adv 'EnableSnapAssistFlyout' 0
        Set-Reg $m $adv 'EnableSnapBar' 0
        # Suggestions, tips and ads
        $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
        foreach ($v in 'SubscribedContent-338388Enabled','SubscribedContent-338389Enabled','SubscribedContent-353694Enabled',
                       'SubscribedContent-353696Enabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled') {
            Set-Reg $m $cdm $v 0
        }
        Set-Reg $m $adv 'Start_IrisRecommendations' 0
        Set-Reg $m $adv 'ShowSyncProviderNotifications' 0

        # Inbox apps with no Windows 7 counterpart (re-installable from the Store).
        # Provisioned packages are listed once; without full DISM rights this fails and is skipped.
        $prov = @()
        try { $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop) }
        catch { Write-Warn2 "cannot list provisioned apps, skipping that step (new user accounts may still get them): $($_.Exception.Message)" }
        foreach ($a in 'Microsoft.Copilot','Microsoft.Windows.Ai.Copilot.Provider','MicrosoftWindows.Client.WebExperience',
                       'MicrosoftTeams','MSTeams','Microsoft.BingNews','Microsoft.BingWeather','Microsoft.GetHelp',
                       'Microsoft.Getstarted','Clipchamp.Clipchamp','Microsoft.PowerAutomateDesktop','Microsoft.Todos') {
            Get-AppxPackage -Name $a -ErrorAction SilentlyContinue | ForEach-Object {
                try { Remove-AppxPackage -Package $_.PackageFullName -ErrorAction Stop; Write-Ok "removed app $a" }
                catch { Write-Warn2 "could not remove $a : $_" }
            }
            $prov | Where-Object DisplayName -eq $a | ForEach-Object {
                Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null
            }
        }
        Write-Ok 'Windows 11 extras turned off'
    }
    Undo = { Undo-Module 'Debloat'; Write-Ok 'Debloat registry changes restored (removed apps: reinstall from the Store)' }
}
