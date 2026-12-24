# nip2script

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Windows%2010%2F11%20x64-161616?style=flat-square&logo=windows&logoColor=c4c4c4&labelColor=0c0c0c" alt="Windows 10/11 x64" />
  <img src="https://img.shields.io/badge/PowerShell-5.1%2B%20%2F%207%2B-161616?style=flat-square&logo=powershell&logoColor=c4c4c4&labelColor=0c0c0c" alt="PowerShell 5.1+ / 7+" />
  <img src="https://img.shields.io/badge/Dependencies-None-161616?style=flat-square&labelColor=0c0c0c" alt="Dependencies: None" />
  <a href="https://www.virustotal.com/gui/file/cff7a61fe4f2b4741715832b26d418a20da506de71b4d53e75f071ba02a4ed11"><img src="https://img.shields.io/badge/VirusTotal-0%20%2F%2062-2e7d32?style=flat-square&logo=virustotal&logoColor=c4c4c4&labelColor=0c0c0c" alt="VirusTotal: 0 / 62" /></a>
  <a href="https://github.com/beltraminoalessio/nip2script/releases"><img src="https://img.shields.io/github/downloads/beltraminoalessio/nip2script/total?style=flat-square&color=161616&labelColor=0c0c0c&label=Downloads" alt="GitHub Downloads" /></a>
</p>

<p align="center">
  <img src="https://files.catbox.moe/1rhjre.png" alt="nip2script Main Menu" width="760" />
</p>

Takes any NVIDIA Profile Inspector `.nip` file and generates a single self-contained **`.cmd`** or **`.ps1`** script that applies it directly via `nvapi64.dll` — plus a standalone **reset `.ps1`** generator to restore NVIDIA defaults.

No `nvidiaProfileInspector.exe`, no external `.nip` files, no bundled presets, no temporary files dropped to disk.

---

## Quick Start

- **Double-click `nip2script.cmd`** (or right-click `nip2script.ps1` → *Run with PowerShell*): opens the centered TUI menu with `[1]` (`.cmd`), `[2]` (`.ps1`), and `[3]` (reset `.ps1`). Native Windows Explorer dialogs open to pick your `.nip` and save destination, and you choose whether the generated script saves a DRS backup (`Y/n`) and prints a log of failed/skipped settings (`Y/n`).
- **CLI:**

```powershell
# Generate a standalone .cmd from a .nip
.\nip2script.ps1 -cmd -in profile.nip -out apply_nvidia.cmd

# Generate a standalone .ps1 (no DRS backup, hide skipped/failed setting log)
.\nip2script.ps1 -ps1 -in profile.nip -out apply_nvidia.ps1 -nobackup -nofaillog

# Generate a standalone reset .ps1 (restores Base Profile to NVIDIA defaults)
.\nip2script.ps1 -reset -out reset_nvidia.ps1

# Show help
.\nip2script.ps1 -help
```

> [!TIP]
> Omit `-in` (or `-out` for `-reset`) to launch interactive mode with native Windows Explorer dialogs. Omitting `-out` when passing `-in` saves the generated script next to the `.nip` file. You can also call every command through `nip2script.cmd` (which auto-redirects 32-bit shells to 64-bit PowerShell).

---

## Screenshots

### Script Options
<p align="center">
  <img src="https://files.catbox.moe/jrnn98.png" alt="nip2script Script Options" width="760" />
</p>

### Reset Script
<p align="center">
  <img src="https://files.catbox.moe/4t8y7q.png" alt="nip2script Reset Script Options" width="760" />
</p>

---

## Generated Scripts

Run the generated scripts as Administrator when applying or resetting NVIDIA settings.

- When finished, every generated script prints the result and pauses when run interactively (pass `--no-pause` / `-NoPause` to skip).
- If no NVIDIA GPU or active NVIDIA driver is detected, the script prints `[ERROR] No NVIDIA GPU or driver detected.` and exits with code `2` without changing anything.
- Ready-made Platinum+ Optimizer profiles (Performance, Balanced, Quality) as `.nip`, `.ps1`, and `.cmd`: [platinum-nip](https://github.com/beltraminoalessio/platinum-nip).

| Script | Optional Flags |
| :--- | :--- |
| Generated `.cmd` | `--dry-run`, `--clean` (reset Base Profile first), `--backup`, `--no-backup`, `--fail-log`, `--no-fail-log`, `--silent`, `--no-pause` |
| Generated `.ps1` | `-DryRun`, `-CleanBaseFirst`, `-NoBackup`, `-ShowFailLog`, `-Silent`, `-NoPause` |
| Generated `reset.ps1` | `-DryRun`, `-Profile <name>` (default: `Base Profile`), `-NoBackup`, `-Silent`, `-NoPause` |

### Exit Codes

| Code | Meaning |
| ---: | :--- |
| `0` | Success (or dry run completed). |
| `1` | Partial apply (non-`-104` setting error) or invalid arguments. |
| `2` | No active NVIDIA GPU / driver / `nvapi64.dll` detected. |
| `3` | Fatal NVAPI, DRS, backup, or XML error (auto-restores backup if taken). |
| `4` | 32-bit PowerShell process (64-bit required). |

---

## How It Works

- Reads UTF-16 and UTF-8 `.nip` files (including UTF-8 files that declare `encoding="utf-16"` without a BOM), supporting `Base Profile`, named application profiles, `<Executeables>`, `<ExecutableFindFiles>`, and all 5 value types (`Dword`, `Binary` Base64/hex, `AnsiString`, `String`, `Qword`).
- Embeds plain-text ASCII-safe XML (`'` escaped as `&#39;`, non-ASCII as `&#xXXXX;`) and in-memory C# 5 code calling `nvapi64.dll` (`nvapi_QueryInterface`).
- Backs up `nvdrsdb*.bin` and `nvdrssel.bin` under `%ProgramData%\NVIDIA Corporation\Drs_Backup\` before writing (unless `--no-backup` / `-NoBackup` is passed) and restores them if `NvAPI_DRS_SaveSettings` fails.
- Skips `NVAPI_NOT_SUPPORTED` (`-104`) settings cleanly across driver versions.
- `.cmd` outputs are pure 7-bit ASCII without a UTF-8 BOM and redirect 32-bit callers via `Sysnative`.

---

## Project Structure

```text
nip2script/
├── nip2script.ps1          # Standalone single-file tool (menu, Explorer dialogs, CLI, parser, NVAPI engine)
├── nip2script.cmd          # Optional double-click launcher (auto 64-bit)
├── .gitignore
└── README.md
```

> [!NOTE]
> `nip2script.ps1` is completely self-contained — you can copy or run it by itself without any extra files or folders.

---

## Security & Notes

- **Plain text:** no `.exe`, no bundled `.dll`, no Base64-encoded scripts, no telemetry. Antivirus scanners may flag `Add-Type` P/Invoke heuristically; all code is readable line by line.
- **No presets:** `.gitignore` ignores `*.nip` so personal profiles are not committed by mistake.
- **Compatibility:** Windows 10/11 x64, Windows PowerShell 5.1 and PowerShell 7+ (full support for centered TUI sizing and native COM Explorer dialogs in both Windows Terminal and classic `conhost`). Run as Administrator to write changes; reboot if a global driver setting does not apply immediately.

### VirusTotal & Checksums

`nip2script.ps1` scores **0 / 62** on [VirusTotal](https://www.virustotal.com/gui/file/cff7a61fe4f2b4741715832b26d418a20da506de71b4d53e75f071ba02a4ed11) (no security vendors flagged this file as malicious).

<p align="center">
  <a href="https://www.virustotal.com/gui/file/cff7a61fe4f2b4741715832b26d418a20da506de71b4d53e75f071ba02a4ed11">
    <img src="https://files.catbox.moe/zk3g5d.PNG" alt="VirusTotal 0 / 62 - nip2script.ps1" width="760" />
  </a>
</p>

| File | Algorithm | Hash |
| :--- | :--- | :--- |
| `nip2script.ps1` | SHA-256 | `cff7a61fe4f2b4741715832b26d418a20da506de71b4d53e75f071ba02a4ed11` |
| `nip2script.ps1` | MD5 | `a4ab786ea4cd25978f0ed1f4ac8307e3` |
| `nip2script.cmd` | SHA-256 | `545e8760c49c07908a2ff008662b0d640830d65081ddd325b8873549d46175f5` |
| `nip2script.cmd` | MD5 | `264fcc30d39c95adb5674ae56217f7fd` |

---

## Author & Links

| Platform | Link |
| :--- | :--- |
| GitHub | [github.com/beltraminoalessio](https://github.com/beltraminoalessio) |
| Telegram | [@aledect](https://t.me/aledect) |
| YouTube | [@Aledect](https://www.youtube.com/@Aledect) |
| TikTok | [@aledect](https://www.tiktok.com/@aledect) |
| Email | [beltraminoalessio@gmail.com](mailto:beltraminoalessio@gmail.com) |

---

## Disclaimer

Provided "as is", without warranty. Modifying NVIDIA driver settings can cause glitches or instability depending on your `.nip` file. NVIDIA is a trademark of NVIDIA Corporation; this project is independent and not affiliated with NVIDIA.
