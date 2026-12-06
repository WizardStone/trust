#requires -Version 5.1

param(
    [ValidateSet("", "CurrentUser", "LocalMachine")]
    [string]$InstallScope = "",
    [ValidateSet("", "Install", "Uninstall")]
    [string]$Action = "",
    [ValidateSet("", "CurrentUser", "LocalMachine", "Both")]
    [string]$UninstallScope = "",
    [switch]$InstallUser,
    [switch]$InstallMachine,
    [switch]$UninstallUser,
    [switch]$UninstallMachine
)

$ErrorActionPreference = "Stop"

$certificateUrl = "https://wizardstone.github.io/trust/WizardStone-CodeSigning.cer"
$expectedThumbprint = "30fddb1bb5b5e1ddf37a0c883a65baf18ff404ae"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]$identity

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

function Select-MenuOption {
    param(
        [string]$Title,
        [object[]]$Options,
        [string]$Instructions
    )
    $selected = 0

    while ($true) {
        Clear-Host
        Write-Host $Title
        Write-Host ""

        for ($i = 0; $i -lt $Options.Count; $i++) {
            $shortcut = if ($Options[$i].Value -eq "Cancel") { "Esc" } else { $i + 1 }

            if ($i -eq $selected) {
                Write-Host "[>$shortcut<] $($Options[$i].Label)" -ForegroundColor Cyan
            }
            else {
                Write-Host "[ $shortcut ] $($Options[$i].Label)"
            }
        }

        Write-Host ""
        Write-Host $Instructions

        $key = [Console]::ReadKey($true)

        switch ($key.Key) {
            "UpArrow" {
                $selected = ($selected - 1 + $Options.Count) % $Options.Count
            }
            "DownArrow" {
                $selected = ($selected + 1) % $Options.Count
            }
            "Enter" {
                return $Options[$selected].Value
            }
            "Escape" {
                return "Cancel"
            }
        }

        if ($key.Key.ToString() -match "^(D|NumPad)([1-9])$") {
            $optionIndex = [int]$Matches[2] - 1

            if ($optionIndex -lt $Options.Count -and $Options[$optionIndex].Value -ne "Cancel") {
                return $Options[$optionIndex].Value
            }
        }
    }
}

function Test-EnvironmentSwitch {
    param([string]$Name)

    $value = [Environment]::GetEnvironmentVariable($Name)

    if ([string]::IsNullOrWhiteSpace($value)) {
        return $false
    }

    $value = $value.Trim()

    if ($value -match "^(1|true|yes|on)$") {
        return $true
    }

    if ($value -match "^(0|false|no|off)$") {
        return $false
    }

    throw "Environment variable $Name must be set to true/false, yes/no, on/off, or 1/0."
}

$currentUserStore = "Cert:\CurrentUser\TrustedPublisher"
$localMachineStore = "Cert:\LocalMachine\TrustedPublisher"
$expectedThumbprint = $expectedThumbprint.Replace(" ", "").ToUpperInvariant()
$tempPath = $null

try {
    $installUserRequested = [bool]$InstallUser -or
        (Test-EnvironmentSwitch -Name "WIZARDSTONE_INSTALL_USER")
    $installMachineRequested = [bool]$InstallMachine -or
        (Test-EnvironmentSwitch -Name "WIZARDSTONE_INSTALL_MACHINE")
    $uninstallUserRequested = [bool]$UninstallUser -or
        (Test-EnvironmentSwitch -Name "WIZARDSTONE_UNINSTALL_USER")
    $uninstallMachineRequested = [bool]$UninstallMachine -or
        (Test-EnvironmentSwitch -Name "WIZARDSTONE_UNINSTALL_MACHINE")

    $hasOperationSwitches = $installUserRequested -or $installMachineRequested -or
        $uninstallUserRequested -or $uninstallMachineRequested
    $requestedOperations = @()

    if ($hasOperationSwitches) {
        if ($Action -ne "" -or $InstallScope -ne "" -or $UninstallScope -ne "") {
            throw "Use either the operation switches or the interactive scope parameters, not both."
        }

        if ($installUserRequested) {
            $requestedOperations += @{ Action = "Install"; Scope = "CurrentUser" }
        }

        if ($installMachineRequested) {
            $requestedOperations += @{ Action = "Install"; Scope = "LocalMachine" }
        }

        if ($uninstallUserRequested) {
            $requestedOperations += @{ Action = "Uninstall"; Scope = "CurrentUser" }
        }

        if ($uninstallMachineRequested) {
            $requestedOperations += @{ Action = "Uninstall"; Scope = "LocalMachine" }
        }
    }
    else {
        if ($Action -eq "" -and $InstallScope -ne "" -and $UninstallScope -eq "") {
            $Action = "Install"
        }
        elseif ($Action -eq "" -and $UninstallScope -ne "" -and $InstallScope -eq "") {
            $Action = "Uninstall"
        }
        elseif ($Action -eq "" -and $InstallScope -ne "" -and $UninstallScope -ne "") {
            throw "InstallScope and UninstallScope cannot both be provided."
        }

        if ([string]::IsNullOrWhiteSpace($Action)) {
            $Action = Select-MenuOption `
                -Title "WizardStone Certificate Manager" `
                -Options @(
                    @{ Label = "Install certificate"; Value = "Install" }
                    @{ Label = "Uninstall certificate"; Value = "Uninstall" }
                    @{ Label = "Cancel"; Value = "Cancel" }
                ) `
                -Instructions "Use Up/Down arrows and Enter, or press 1/2/Esc."

            if ($Action -eq "Cancel") {
                Write-Host "Operation cancelled."
                exit 0
            }
        }

        if ($Action -eq "Install") {
            if ($UninstallScope -ne "") {
                throw "UninstallScope cannot be used with the Install action."
            }

            if ([string]::IsNullOrWhiteSpace($InstallScope)) {
                $InstallScope = Select-MenuOption `
                    -Title "WizardStone Certificate Installer" `
                    -Options @(
                        @{ Label = "Current User"; Value = "CurrentUser" }
                        @{ Label = "Local Machine"; Value = "LocalMachine" }
                        @{ Label = "Cancel"; Value = "Cancel" }
                    ) `
                    -Instructions "Use Up/Down arrows and Enter, or press 1/2/Esc."

                if ($InstallScope -eq "Cancel") {
                    Write-Host "Installation cancelled."
                    exit 0
                }
            }

            $requestedOperations += @{ Action = "Install"; Scope = $InstallScope }
        }
        else {
            if ($InstallScope -ne "") {
                throw "InstallScope cannot be used with the Uninstall action."
            }

            $currentUserCertificate = Get-ChildItem -Path $currentUserStore |
                Where-Object { $_.Thumbprint.Replace(" ", "").ToUpperInvariant() -eq $expectedThumbprint }
            $localMachineCertificate = Get-ChildItem -Path $localMachineStore |
                Where-Object { $_.Thumbprint.Replace(" ", "").ToUpperInvariant() -eq $expectedThumbprint }

            $isInCurrentUser = [bool]$currentUserCertificate
            $isInLocalMachine = [bool]$localMachineCertificate

            if (-not $isInCurrentUser -and -not $isInLocalMachine) {
                Write-Host "The WizardStone certificate is not installed in either TrustedPublisher store."
                exit 0
            }

            if ([string]::IsNullOrWhiteSpace($UninstallScope)) {
                if ($isInCurrentUser -and $isInLocalMachine) {
                    $UninstallScope = Select-MenuOption `
                        -Title "WizardStone Certificate Uninstaller" `
                        -Options @(
                            @{ Label = "Current User only"; Value = "CurrentUser" }
                            @{ Label = "Local Machine only"; Value = "LocalMachine" }
                            @{ Label = "Both stores (whole machine)"; Value = "Both" }
                            @{ Label = "Cancel"; Value = "Cancel" }
                        ) `
                        -Instructions "Use Up/Down arrows and Enter, or press 1/2/3/Esc."
                }
                elseif ($isInCurrentUser) {
                    $UninstallScope = "CurrentUser"
                }
                else {
                    $UninstallScope = "LocalMachine"
                }

                if ($UninstallScope -eq "Cancel") {
                    Write-Host "Uninstallation cancelled."
                    exit 0
                }
            }

            if ($UninstallScope -eq "CurrentUser" -or $UninstallScope -eq "Both") {
                $requestedOperations += @{ Action = "Uninstall"; Scope = "CurrentUser" }
            }

            if ($UninstallScope -eq "LocalMachine" -or $UninstallScope -eq "Both") {
                $requestedOperations += @{ Action = "Uninstall"; Scope = "LocalMachine" }
            }
        }
    }

    foreach ($scope in @("CurrentUser", "LocalMachine")) {
        $hasInstallOperation = @($requestedOperations | Where-Object {
            $_.Scope -eq $scope -and $_.Action -eq "Install"
        }).Count -gt 0
        $hasUninstallOperation = @($requestedOperations | Where-Object {
            $_.Scope -eq $scope -and $_.Action -eq "Uninstall"
        }).Count -gt 0

        if ($hasInstallOperation -and $hasUninstallOperation) {
            throw "Cannot install and uninstall the certificate in $scope during the same run."
        }
    }

    $machineOperations = @($requestedOperations | Where-Object { $_.Scope -eq "LocalMachine" })
    $needsElevation = $machineOperations.Count -gt 0

    if ($needsElevation -and -not (Test-IsAdministrator)) {
        if ([string]::IsNullOrWhiteSpace($PSCommandPath)) {
            throw "Local Machine certificate changes require opening the shell as administrator"
        }

        Write-Host "Administrator permission is required. Requesting elevation..."

        $arguments = @(
            "-NoProfile"
            "-ExecutionPolicy", "Bypass"
            "-File", "`"$PSCommandPath`""
        )

        foreach ($operation in $requestedOperations) {
            if ($operation.Action -eq "Install" -and $operation.Scope -eq "CurrentUser") {
                $arguments += "-InstallUser"
            }
            elseif ($operation.Action -eq "Install") {
                $arguments += "-InstallMachine"
            }
            elseif ($operation.Scope -eq "CurrentUser") {
                $arguments += "-UninstallUser"
            }
            else {
                $arguments += "-UninstallMachine"
            }
        }

        Start-Process `
            -FilePath "powershell.exe" `
            -ArgumentList $arguments `
            -Verb RunAs

        exit 0
    }

    $installOperations = @($requestedOperations | Where-Object { $_.Action -eq "Install" })
    if ($installOperations.Count -gt 0) {
        $tempPath = Join-Path `
            ([System.IO.Path]::GetTempPath()) `
            "WizardStone-CodeSigning.cer"

        if ($expectedThumbprint -eq "30FDBB1BB5B5E1DDF37A0C883A65BAF18FF404AE") {
            throw "Set `$expectedThumbprint to your certificate thumbprint first."
        }

        Write-Host "Downloading the public certificate..."

        Invoke-WebRequest `
            -Uri $certificateUrl `
            -OutFile $tempPath `
            -UseBasicParsing

        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new(
            $tempPath
        )

        $actualThumbprint = $certificate.Thumbprint.Replace(" ", "").ToUpperInvariant()

        if ($actualThumbprint -ne $expectedThumbprint) {
            throw @"
Certificate thumbprint mismatch please open an issue on github.

Expected: $expectedThumbprint
Received: $actualThumbprint

The certificate was not installed.
"@

        }

        if ($certificate.NotAfter -lt (Get-Date)) {
            throw "The certificate has expired. It was not installed."
        }
    }

    foreach ($operation in $requestedOperations) {
        $storePath = if ($operation.Scope -eq "LocalMachine") {
            $localMachineStore
        }
        else {
            $currentUserStore
        }

        if ($operation.Action -eq "Install") {
            $existing = Get-ChildItem -Path $storePath |
                Where-Object { $_.Thumbprint -eq $actualThumbprint }

            if ($existing) {
                Write-Host "The certificate is already installed in $storePath."
            }
            else {
                Import-Certificate `
                    -FilePath $tempPath `
                    -CertStoreLocation $storePath | Out-Null

                Write-Host "Certificate installed successfully."
                Write-Host "Store: $storePath"
            }
        }
        else {
            $certificates = Get-ChildItem -Path $storePath |
                Where-Object { $_.Thumbprint.Replace(" ", "").ToUpperInvariant() -eq $expectedThumbprint }

            if (-not $certificates) {
                Write-Host "The certificate is not installed in $storePath."
                continue
            }

            foreach ($installedCertificate in $certificates) {
                Remove-Item -LiteralPath $installedCertificate.PSPath -Force
                Write-Host "Certificate removed from $storePath."
            }
        }
    }

    if ($installOperations.Count -gt 0) {
        Write-Host "Thumbprint: $actualThumbprint"
    }
    elseif ($requestedOperations.Count -gt 0) {
        Write-Host "Thumbprint: $expectedThumbprint"
    }
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}
finally {
    if ($tempPath -and (Test-Path $tempPath)) {
        Remove-Item $tempPath -Force -ErrorAction SilentlyContinue
    }
}
