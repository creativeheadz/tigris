# Tigris for Windows (`windows/tigris.ps1`)

`windows/tigris.ps1` implements the Tigris schema v1 contract in
PowerShell (Windows PowerShell 5.1 and PowerShell 7), with nothing to
install, read-only and offline.

It shares with the POSIX engine the finding metadata (`meta/win*`), the
compliance mapping (`doc/controls.map`: CIS v8, NIST 800-53, ISO
27001:2022, UK Cyber Essentials), the JSON Lines report
(`doc/tigris-report.schema.json`, plain ASCII, lines ending in LF), the
acceptance file (`tigris.accepted`), the score and its formula, and the
exit status (`0`, `1`, `2`, `3`, `4`, `5`). A report made on Windows
goes through `tigris-diff` and `tigris-export` like any other.

## Usage

```powershell
# A full audit: the text report and the .jsonl go to .\log\
.\windows\tigris.ps1

# Name the kind of scan, for tigris-diff and whoever collects the reports
.\windows\tigris.ps1 -Profile server -Identity nightly -OutDir C:\ProgramData\Tigris\log

# What a finding means and how to fix it (any id: Linux, macOS, BSD or Windows)
.\windows\tigris.ps1 explain win001f

# Findings you have looked at and decided to live with
.\windows\tigris.ps1 -AcceptFile C:\ProgramData\Tigris\tigris.accepted

# A fixture run: no Windows API is called (this is what the tests do)
.\windows\tigris.ps1 -FixtureFile .\tests\fixtures\windows\weak.json -OutDir .\tmp
```

Run it from an elevated prompt. Without Administrator the two checks
that cannot read their answer (`check_bitlocker.ps1`, `check_audit.ps1`)
are skipped and listed, and the exit status is at least 2.

## Accepted findings

`tigris.accepted` is the file `tigris-accept` writes, one entry per
line, tab-separated: the finding id, an expiry (`YYYY-MM-DD`, or `-`
for none), a pattern the message must match (`-` for any message) and
the reason. With no `-AcceptFile`, the one beside `tigris`, when there
is one, is read.

```text
win017w	-	-	signing is enforced at the domain controllers
win029w	2027-03-31	Service 'CustomAgent'*	vendor fix due in March
```

An accepted finding stays in the JSON, marked `accepted`, and out of
the text report, the score and the exit status. An entry past its date
accepts nothing and is reported once (`acpt001w`). The pattern is
matched against the whole message, case kept, with PowerShell's
wildcards (`*`, `?`, `[a-z]`): the same as the shell's for these, but a
backtick escapes where the shell has a backslash, and there is no
`[!a-z]`.

## Checks (`windows/checks/`)

| Script | What it looks at | Finding ids |
|---|---|---|
| `check_defender.ps1` | Defender real-time protection, Tamper Protection, signature age, cloud protection, the WinDefend service | `win001f` to `win005w` |
| `check_firewall.ps1` | The Domain, Private and Public profiles and their default for inbound traffic, as in force (Group Policy included) | `win006f`, `win007w` |
| `check_bitlocker.ps1` | BitLocker on the system volume: a WARN on a machine with a battery, an INFO elsewhere (needs Administrator) | `win008w`, `win009i` |
| `check_uac.ps1` | UAC on, prompting, and on the secure desktop | `win010f`, `win011w` |
| `check_accounts.ps1` | The Guest account, accounts that need no password, who is an administrator, password length and lockout | `win012w` to `win015w` |
| `check_smb_rdp.ps1` | SMBv1, SMB signing, Remote Desktop and Network Level Authentication | `win016f` to `win019i` |
| `check_updates.ps1` | A reboot pending, no update in 90 days, the Windows Update service disabled | `win020w` to `win022w` |
| `check_boot_kernel.ps1` | Secure Boot, virtualization-based security, PowerShell 2, script block logging | `win023w` to `win026i` |
| `check_audit.ps1` | The audit subcategories that matter set to No Auditing, the Security log's size (needs Administrator) | `win027w`, `win028w` |
| `check_services.ps1` | Unquoted service paths with spaces, legacy services running | `win029w`, `win030w` |
| `check_asr.ps1` | Defender's Attack Surface Reduction rules and Network Protection | `win032w` to `win034w` |
| `check_credentials.ps1` | WDigest, LSASS as a protected process, the NTLM level, LAPS on a domain member | `win035w` to `win038i` |
| `check_winrm_tls.ps1` | WinRM unencrypted or Basic over HTTP, an HTTP-only listener, SSL 3 and TLS 1.0/1.1 enabled in Schannel | `win039f` to `win041w` |
| `check_tasks_autoruns.ps1` | Privileged scheduled tasks and Run/RunOnce entries started from a temp or public path, or with encoded PowerShell | `win042w`, `win043w` |

A check that throws, or that cannot learn what it is there to judge
(Defender running and answering nothing), is one ERROR, `win031e`,
naming it. The other checks still run.

## What is tested, and what is not

Each check has two halves: one reads the host and builds a plain object
(`defender`, `firewall`, `accounts`, ...), the other judges that
object. A fixture is those objects as JSON, so the judging half, the
engine around it, the report, the acceptance file, the score and the
exit status run anywhere PowerShell does. `tests/windows_check.sh` runs
them under PowerShell 7 in a container on every push (CI's windows
job): every script parses, every `win` id is raised by a fixture, the
clean fixture raises nothing, each report validates against the schema.

The halves that read the host run on Windows alone. They had their
first field pass on 25 December 2026, on GitHub's Windows Server 2025
runner, under Windows PowerShell 5.1 and PowerShell 7
(`.github/workflows/windows-field.yml`, started by hand): the fixtures
first, then a live audit under each, then every source a check reads
printed as the host gives it, so that each finding, and each silence,
can be held against the host's own answer. Both PowerShells gave the
same fifteen findings and no check threw. Two readings were wrong and
are mended: a lockout threshold of 10 was reported as "Never", and the
audit check looked for its words where `auditpol` puts a comma, so it
could not report at all. Both are now read by number (`secedit
/export`, `auditpol /backup`), in any language, and what that host
printed is a fixture.

One host is not the field. Still to come, and known limits until then:

- Windows 11, Windows Server 2022 and a domain member have not been
  audited; the pass so far is one workgroup server.
- Without Administrator the password policy is read from `net
  accounts`, in English: on a Windows in another language, run as an
  administrator, or nothing is judged there.
- A third-party antivirus is recognised by its registration in the
  Security Center, which a server may not have, and a product that is
  registered but expired counts as active.
- Remote Desktop and its Network Level Authentication are read from the
  local settings, not from the policy keys a domain may set over them.
- Without the BitLocker module (a server without the feature) the
  system volume is not judged.

Findings from a real host that look wrong are worth an issue: they are
how this list gets shorter.
