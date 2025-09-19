<# 
 WUfB Reports – Single-file Intune Detection Script
 - Replaces RunConfig.bat + ConfigScript.ps1
 - Hard-code settings below
 - Downloads the latest Microsoft package, runs ConfigScript.ps1 with your settings
 - Writes ONLY the numeric error code to stdout (so Intune shows it in Pre-remediation output)
 - Optionally return 0 (always compliant) or the tool's exit code (flag noncompliant)
 References:
   - Variable meanings and error codes: https://learn.microsoft.com/windows/deployment/update/wufb-reports-configuration-script
   - Official package (contains ConfigScript.ps1): https://www.microsoft.com/en-us/download/details.aspx?id=101086
#>

#region ======= HARD-CODED SETTINGS (edit these) =======

# Run Mode: 'Pilot' (verbose diagnostics) or 'Deployment'
$RunMode            = 'Pilot'          # Pilot | Deployment

# Where to store the script's logs (same meaning as the .bat)
$LogPath            = 'C:\ProgramData\UCLogs'  # e.g. 'C:\Temp\UCLogs' or '.\UCLogs'

# Logging mode: 0=console only, 1=file+console, 2=file only
$LogMode            = 1                # 0 | 1 | 2

# Send device name to Microsoft (OS build >= 16300)
$DeviceNameOptIn    = $true            # $true | $false

# Proxy mode: 'Direct' (no proxy), 'System' (WinHTTP), or 'User' (per-user/IE)
$ClientProxy        = 'Direct'         # Direct | System | User

# Optional - only used when ClientProxy='User' and you want to force a value
# Leave $null to let the Microsoft script autodetect. 
$HKCUProxyEnable    = $null            # $null or 0/1
$HKCUProxyServer    = $null            # $null or 'proxy.contoso.com:8080'

# If Intune should mark device non-compliant when the tool finds an issue:
# - $true  => exit with the tool's exit code (non-zero => Not compliant)
# - $false => always exit 0 (shows code in output but doesn't flip compliance)
$ExitAsDetectionNonCompliant = $false

# Optional pin to a known package version (leave $null to use the current)
# Example known ID stays the same; Microsoft updates the file behind it.
$DownloadPageUrl    = 'https://www.microsoft.com/en-us/download/details.aspx?id=101086'

#endregion ===== HARD-CODED SETTINGS =====

# Ensure we’re running as 64-bit PowerShell (Intune does this if you tick the box)
# and as SYSTEM (Intune Remediations/Detection runs as SYSTEM). No psexec needed.

# Practical niceties
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Make sure log path exists if used
if ($LogMode -in 1,2) {
    try { New-Item -ItemType Directory -Path $LogPath -Force | Out-Null } catch {}
}

function Write-Log {
    param([string]$Message,[string]$Level='INFO')
    $ts = (Get-Date).ToString('s')
    $line = "[$ts][$Level] $Message"
    if ($LogMode -in 0,1) { Write-Host $line }
    if ($LogMode -in 1,2) {
        try {
            $null = New-Item -ItemType Directory -Path $LogPath -Force -ErrorAction SilentlyContinue
            Add-Content -Path (Join-Path $LogPath 'WUfB-Reports-Config-Detection.log') -Value $line
        } catch {}
    }
}

# Download and extract the official package to a temp working folder
$workRoot = Join-Path $env:TEMP ("WUfB_Reports_Config_" + [Guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $workRoot -Force
Write-Log "Working folder: $workRoot"

try {
    # Microsoft’s Download Center serves a web page which links to the actual file.
    # The direct URL behind the page can change. Use Start-BitsTransfer/Invoke-WebRequest
    # and follow the Location to get the file.
    Write-Log "Fetching package from: $DownloadPageUrl"
    $page = Invoke-WebRequest -UseBasicParsing -Uri $DownloadPageUrl

    # Find the actual download link on the page (the package is a .zip)
    $zipLink = ($page.Links | Where-Object { $_.href -match '\.zip($|\?)' } | Select-Object -First 1).href
    if (-not $zipLink) {
        # Fallback: some locales render the link as data-bi-id anchor – search raw HTML
        $zipLink = ($page.RawContent -split '"') | Where-Object { $_ -match '\.zip($|\?)' } | Select-Object -First 1
    }
    if (-not $zipLink) { throw "Could not locate .zip link on the Download Center page." }

    # Resolve to absolute URL if needed
    if ($zipLink -notmatch '^https?://') {
        $uri = [System.Uri]$DownloadPageUrl
        $zipLink = "$($uri.Scheme)://$($uri.Host)$zipLink"
    }
    Write-Log "Resolved package URL: $zipLink"

    $zipPath = Join-Path $workRoot 'WUfB_Config_Package.zip'
    Invoke-WebRequest -UseBasicParsing -Uri $zipLink -OutFile $zipPath
    Write-Log "Package downloaded to: $zipPath"

    # Extract zip
    $extractPath = Join-Path $workRoot 'pkg'
    $null = New-Item -ItemType Directory -Path $extractPath -Force
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractPath)
    Write-Log "Package extracted to: $extractPath"
}
catch {
    Write-Log "Failed to download/extract Microsoft package: $($_.Exception.Message)" 'ERROR'
    # Emit a special code 1 (Unexpected error) per MS table
    Write-Output 1
    if ($ExitAsDetectionNonCompliant) { exit 1 } else { exit 0 }
}

# Locate ConfigScript.ps1 in extracted content
$configScript = Get-ChildItem -Path $extractPath -Recurse -Filter 'ConfigScript.ps1' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $configScript) {
    Write-Log "ConfigScript.ps1 not found in package." 'ERROR'
    Write-Output 1
    if ($ExitAsDetectionNonCompliant) { exit 1 } else { exit 0 }
}

# Prepare arguments for the Microsoft script
# Script accepts named params like: -runMode -logPath -logMode -DeviceNameOptIn -ClientProxy -HKCUProxyEnable -HKCUProxyServer
$argList = @()
$argList += '-ExecutionPolicy Bypass'
$argList += '-NoProfile'
$argList += '-File'
$argList += ('"{0}"' -f $configScript.FullName)
$argList += ('-runMode "{0}"'        -f $RunMode)
$argList += ('-logPath "{0}"'        -f $LogPath)
$argList += ('-logMode {0}'          -f [int]$LogMode)
$argList += ('-DeviceNameOptIn {0}'  -f ([bool]$DeviceNameOptIn))
$argList += ('-ClientProxy "{0}"'    -f $ClientProxy)
if ($HKCUProxyEnable -ne $null) { $argList += ('-HKCUProxyEnable {0}' -f [int]$HKCUProxyEnable) }
if ($HKCUProxyServer)          { $argList += ('-HKCUProxyServer "{0}"' -f $HKCUProxyServer) }

Write-Log "Invoking ConfigScript.ps1 with args: $($argList -join ' ')"

# Run the script in a child PowerShell so we reliably get $LastExitCode
$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = (Get-Command powershell.exe).Source
$psi.Arguments = $argList -join ' '
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError  = $true
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true

$proc = New-Object System.Diagnostics.Process
$proc.StartInfo = $psi
$null = $proc.Start()
$stdOut = $proc.StandardOutput.ReadToEnd()
$stdErr = $proc.StandardError.ReadToEnd()
$proc.WaitForExit()

if ($stdOut) { Write-Log $stdOut.Trim() 'MSFT' }
if ($stdErr) { Write-Log $stdErr.Trim() 'MSFTERR' }

$exitCode = $proc.ExitCode
Write-Log "Microsoft script exit code: $exitCode"

# IMPORTANT: For Intune Pre-remediation output, WRITE ONLY THE CODE
# This is what you’ll see in the report column “Pre-remediation detection output”
Write-Output $exitCode

# Decide compliance signal
if ($ExitAsDetectionNonCompliant) {
    exit ([int]$exitCode)  # non-zero => Not compliant (or remediation needed)
} else {
    exit 0                 # always compliant; use output for reporting
}

# Cleanup (best effort) – Intune detection scripts are ephemeral but we try
# NOTE: We return above, so this only runs if you comment out the exit lines.
try { Remove-Item -Path $workRoot -Recurse -Force -ErrorAction SilentlyContinue } catch {}

