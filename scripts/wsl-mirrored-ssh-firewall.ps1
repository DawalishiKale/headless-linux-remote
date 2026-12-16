<#
.SYNOPSIS
  Allow or remove inbound SSH access to WSL2 in mirrored networking mode via Windows Hyper-V Firewall.

.DESCRIPTION
  When WSL2 runs with networkingMode=mirrored, WSL shares the host IP address and does not require
  netsh portproxy rules. Inbound LAN traffic to WSL sockets is filtered by the Windows Hyper-V Firewall.
  Run this script in an elevated (Administrator) PowerShell session on the Windows host.

.PARAMETER Port
  TCP port that sshd listens on inside WSL (default: 2222).

.PARAMETER RuleName
  Name of the Hyper-V firewall rule (default: WSL-SSH-Inbound-<Port>).

.PARAMETER Remove
  Remove the Hyper-V firewall rule instead of creating it.

.EXAMPLE
  .\wsl-mirrored-ssh-firewall.ps1 -Port 2222

.EXAMPLE
  .\wsl-mirrored-ssh-firewall.ps1 -Port 2222 -Remove
#>

[CmdletBinding()]
param(
    [ValidateRange(1, 65535)]
    [int]$Port = 2222,

    [string]$RuleName = "",

    [switch]$Remove
)

$ErrorActionPreference = "Stop"

# Built-in VMCreatorId for WSL2 Hyper-V Firewall
$WslVmCreatorId = '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}'

if ([string]::IsNullOrWhiteSpace($RuleName)) {
    $RuleName = "WSL-SSH-Inbound-$Port"
}

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    throw "This script must be run as Administrator."
}

if ($Remove) {
    $existing = Get-NetFirewallHyperVRule -Name $RuleName -ErrorAction SilentlyContinue
    if ($null -eq $existing) {
        Write-Host "Hyper-V firewall rule '$RuleName' does not exist."
        exit 0
    }
    Remove-NetFirewallHyperVRule -Name $RuleName
    Write-Host "Removed Hyper-V firewall rule '$RuleName'."
    exit 0
}

$existing = Get-NetFirewallHyperVRule -Name $RuleName -ErrorAction SilentlyContinue
if ($null -ne $existing) {
    Remove-NetFirewallHyperVRule -Name $RuleName
}

New-NetFirewallHyperVRule `
    -Name $RuleName `
    -DisplayName "WSL SSH Inbound (TCP $Port)" `
    -Direction Inbound `
    -VMCreatorId $WslVmCreatorId `
    -Protocol TCP `
    -LocalPorts $Port `
    -Profile Any `
    -Action Allow | Out-Null

Write-Host "Created Hyper-V firewall rule '$RuleName' allowing inbound TCP port $Port to WSL."
Get-NetFirewallHyperVRule -Name $RuleName | Format-Table Name, DisplayName, Direction, Protocol, LocalPorts, Action -AutoSize
