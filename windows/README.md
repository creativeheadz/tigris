# Tigris for Windows (`windows/tigris.ps1`)

`windows/tigris.ps1` implements the Tigris schema v1 contract in pure
PowerShell 5.1+ (zero external dependencies, read-only, offline by default).

It shares the same finding metadata (`meta/win*`), compliance mappings
(`doc/controls.map`: CIS v8, NIST 800-53, ISO 27001:2022, UK Cyber
Essentials), JSON Lines schema (`doc/tigris-report.schema.json`),
acceptance file format (`tigris.accepted`), transparent 0–100 score,
and exit codes (`0`, `1`, `2`, `3`, `4`, `5`) as the POSIX engine.

## Usage

```powershell
# Run a full audit (writes text + .jsonl report into .\log\)
.\windows\tigris.ps1

# Tag a scan series for tigris-diff / downstream ingestion
.\windows\tigris.ps1 -Profile server -Identity nightly -OutDir C:\ProgramData\Tigris\log

# Explain any finding id (Linux, macOS, BSD or Windows)
.\windows\tigris.ps1 explain win001f

# Deterministic fixture run (no live host APIs called)
.\windows\tigris.ps1 -FixtureFile .\tests\fixtures\windows\weak.json -OutDir .\tmp
```

## Checks included (`windows/checks/`)

| Script | Coverage | Finding IDs |
|---|---|---|
| `check_defender.ps1` | Defender real-time, Tamper Protection, signature age, MAPS, WinDefend service | `win001f`–`win005w` |
| `check_firewall.ps1` | Domain/Private/Public firewall profiles and default inbound policy | `win006f`–`win007w` |
| `check_bitlocker.ps1` | OS volume BitLocker protection (battery-aware WARN vs INFO; needs Admin) | `win008w`–`win009i` |
| `check_uac.ps1` | UAC EnableLUA, ConsentPromptBehaviorAdmin, PromptOnSecureDesktop | `win010f`–`win011w` |
| `check_accounts.ps1` | Guest account, PASSWD_NOTREQD, Administrators membership, password/lockout policy | `win012w`–`win015w` |
| `check_smb_rdp.ps1` | SMBv1, SMB server signing, RDP NLA, RDP enabled | `win016f`–`win019i` |
| `check_updates.ps1` | Pending reboot, hotfix currency (> 90 days), Windows Update service | `win020w`–`win022w` |
| `check_boot_kernel.ps1` | UEFI Secure Boot, VBS/Credential Guard, PowerShell v2, Script Block Logging | `win023w`–`win026i` |
| `check_audit.ps1` | Critical Advanced Audit subcategories, Security event log sizing (needs Admin) | `win027w`–`win028w` |
| `check_services.ps1` | Unquoted service paths with spaces, legacy insecure services | `win029w`–`win030w` |
| `check_asr.ps1` | Defender Attack Surface Reduction (ASR) rules and Network Protection | `win032w`–`win034w` |
| `check_credentials.ps1` | WDigest cleartext caching, LSASS RunAsPPL, NTLM LmCompatibilityLevel, LAPS | `win035w`–`win038i` |
| `check_winrm_tls.ps1` | WinRM AllowUnencrypted/Basic/HTTP-only, Schannel legacy SSL/TLS 1.0/1.1 | `win039f`–`win041w` |
| `check_tasks_autoruns.ps1` | Privileged scheduled tasks and Run/RunOnce autoruns from temp paths or encoded PowerShell | `win042w`–`win043w` |
