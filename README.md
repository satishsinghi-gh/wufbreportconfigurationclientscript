This script helps inventory the health status of Windows Update components and dependencies on your managed devices by deploying as an Intune Detection Script
This script is built on top of Microsoft's own WUfB-Reports-Configuration-Script for Windows Clients.

Modded as an Intune detection script that:
Combines two files into one: replaces RunConfig.bat (config) + ConfigScript.ps1 (Microsoft’s tool) with a single PowerShell file.

Hard-codes all settings at the top: RunMode, LogPath, LogMode, DeviceNameOptIn, ClientProxy, optional HKCU proxy, and a toggle to decide if non-zero exit codes should trigger remediation/non-compliance.

Fetches the latest Microsoft package (online version): pulls the current ZIP from Microsoft Download Center, extracts it, and locates ConfigScript.ps1.
(If you use the offline variant, it skips the download and uses the embedded copy.)

Runs as SYSTEM and 64-bit (Intune-friendly): no PsExec required; aligns with Proactive Remediations defaults.

Executes the Microsoft script with your parameters and captures its exit code reliably.

Outputs only the numeric exit code to STDOUT so it appears cleanly in Intune’s Pre-remediation detection output column.

Optional compliance behavior: with $ExitAsDetectionNonCompliant = $true, the script exits with the tool’s code (non-zero → remediation required). With $false, it always exits 0 but still prints the code for reporting.

Simple logging: writes a wrapper log (WUfB-Reports-Config-Detection.log) to your chosen $LogPath, and the Microsoft script logs according to -logMode
