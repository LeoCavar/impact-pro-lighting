# Impact Pro Lighting

<div align="center">

[![Platform: Windows](https://img.shields.io/badge/platform-Windows-0078D6?logo=windows&logoColor=white)](https://www.microsoft.com/windows)
[![Hardware: 04D9:A09F](https://img.shields.io/badge/USB-04D9%3AA09F-orange)](docs/PROTOCOL.md)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

</div>

A small, self-contained Windows app (and companion CLI) that controls the RGB lighting and onboard settings of low-cost Holtek-based gaming mice — **without the manufacturer driver**. It talks directly to the mouse's hidden vendor HID interface using a reverse-engineered protocol.

> ⚠️ **Back up before you change anything.** Writes go straight into the mouse's on-board memory and there is no documented factory-reset command. Press **Backup** first.

## Contents

- [Highlights](#highlights)
- [Getting started](#getting-started)
- [Supported mice](#supported-mice)
- [Command-line interface](#command-line-interface)
- [How it works](#how-it-works)
- [Building from source](#building-from-source)
- [Troubleshooting](#troubleshooting)
- [Safety and disclaimer](#safety-and-disclaimer)
- [Credits](#credits)
- [License](#license)

## Highlights

- Set a **static colour** with a colour picker or hex value (`RRGGBB`), applied to every colour zone.
- Choose from **12 lighting effects**: off, standard, breathing, neon, wave, key-reaction, trailing, drag, slide, yo-yo, marbles and flying star. Raw `P1`/`P2` parameters are adjustable.
- Edit the **8-colour cycle palette** and the **8 DPI-stage colours**.
- Change the **polling rate** (1000/500 Hz verified; 250/125 Hz inferred).
- **Back up** and **restore** the complete on-board configuration.
- Read back and verify every write, with a log of what happened.
- No installer, no dependencies, no admin rights — just a single `.exe`.

## Getting started

1. Download **`Impact Pro Lighting.exe`** from the [latest release](https://github.com/LeoCavar/impact-pro-lighting/releases/latest) or from the repository root.
2. Put it anywhere and double-click it. It is a self-contained .NET Framework WinForms app.
3. Plug in your mouse and press **Refresh**.
4. Press **Backup** and save the generated JSON file somewhere safe.
5. Pick an effect/colour and apply it. Every write is persisted by the mouse immediately.

`color.cmd` is a double-click wrapper that prompts for a hex colour if you prefer not to type a command.

## Supported mice

These are all the **same OEM platform** from Holtek, sold under many brands. The identifying feature is USB VID `04D9`, PID `A09F`.

| Brand / model | Status |
|---|---|
| **MS Gaming Professional Impact Pro** | Tested here (bcdDevice `0x0300`) |
| Zelotes C-13 (2017) | Fully verified reference device (fw `0x0239`) |
| E-Signal LUOM G10 | Same hardware; USB name "USB Gaming Mouse" |
| Phoenix Void RGB | Protocol matches published captures |
| Fater MCR-9000B | Same VID/PID (`0x0302`); firmware differences likely |
| MSI M99 | Same controller; captures exist |
| Ardor Gaming Fury | Same controller, but **effect numbers differ** |
| Unbranded / rebadged `04D9:A09F` mice | Likely compatible |

Verify your device in PowerShell:

```powershell
Get-PnpDevice -PresentOnly |
  Where-Object { $_.InstanceId -like '*VID_04D9&PID_A09F*' } |
  Select-Object Status, FriendlyName, InstanceId
```

A `HID\VID_04D9&PID_A09F&MI_02` device with usage page `FF00` means the app will find it. Other mice that share the VID/PID but use different firmware (for example the HAVIT MS735) are **not** guaranteed to work.

> Firmware variants can map effect numbers differently — on the Ardor Fury, `08` is Standard while `01` is a breathing/ripple mode. The app reads the current effect back so you can compare it with [docs/PROTOCOL.md](docs/PROTOCOL.md).

## Command-line interface

`A09F-Mouse.ps1` exposes the same functionality for scripting:

```powershell
.\A09F-Mouse.ps1 show
.\A09F-Mouse.ps1 backup
.\A09F-Mouse.ps1 color 00ffff -Yes
.\A09F-Mouse.ps1 mode neon -Yes
.\A09F-Mouse.ps1 palette cycle ff0000 00ff00 0000ff ff8000 ffffff 000000 8000ff 00ffff -Yes
.\A09F-Mouse.ps1 polling 500 -Yes
.\A09F-Mouse.ps1 restore-lighting -File "<backup.json>" -Yes
.\A09F-Mouse.ps1 commit -Yes
```

## How it works

### 1. Finding the device

The mouse is a composite USB HID device with three interfaces:

| Interface | Purpose |
|---|---|
| `MI_00` | Boot mouse (buttons, X/Y, wheel) |
| `MI_01` | Keyboard, Consumer and System Control collections |
| `MI_02` | **Vendor-defined configuration** — usage page `0xFF00` |

The tool enumerates the HID device-interface class with `SetupDiGetClassDevs`, opens each matching collection with `CreateFile`, checks `HidD_GetAttributes` for `04D9:A09F`, and uses `HidP_GetCaps` to confirm usage page `FF00`. Two handles are opened: a synchronous one for feature reports and an overlapped one for the 32-byte input report stream.

### 2. Packets and the per-unit key

Commands are 8-byte HID **feature reports**:

```text
[cmd, d1, d2, d3, d4, d5, d6, checksum]   checksum = (0xFF - sum(bytes 0..6)) & 0xFF
```

On the wire they are scrambled with a 6-character hex key that is **different on every unit/batch**. The algorithm is a byte permutation, XOR with the key, a rotate-left-by-3 of the 64-bit value, and a fixed per-byte add. On a fresh plug-in, a feature read returns `scramble(00 × 8, key)`, which reveals the key; otherwise the tool probes up to 256 candidates. The key is cached in `%LOCALAPPDATA%\A09F-Tools\key.txt`.

Reading a group means sending `cmd | 0x80`; the answer appears in the feature buffer on the next read. Larger tables also stream 32-byte input reports. Data blocks are written with a `[cmd, page, length]` feature report followed by 32-byte output reports (sent with `WriteFile` on the interrupt OUT endpoint — `HidD_SetOutputReport` times out on this firmware).

### 3. Lighting registers

| Command | Meaning |
|---|---|
| `0x0C` | Wheel colour (3 RGB bytes) |
| `0x0D` | Lighting effect + two raw parameters |
| `0x10` page 0 | Cycle palette, 8 × RGB |
| `0x10` page 1 | DPI-stage colours, 8 × RGB |
| `0x01` | Polling-rate divider (1000 Hz / div) |
| `0x12` | Button map (read/write) |
| `0x08` | Vendor "commit/save" packet |

An important quirk on the tested firmware: the **visible LEDs are driven by the colour tables**, not only by the `0x0C` wheel register. "Apply static colour" therefore writes all three registers and sends the commit packet. Very pale colours such as `#ccffff` can still look almost white at full LED brightness — use a saturated value like `#00ffff` for an obvious cyan.

### 4. Windows implementation details

- Native P/Invoke only (`hid.dll`, `setupapi.dll`, `kernel32.dll`) — no third-party libraries, no hidapi, no kernel driver.
- A named mutex (`Local\A09F-Mouse-Control`) prevents the GUI and CLI from talking to the mouse at the same time; the HID feature buffer is shared and concurrent access corrupts replies.
- Stale handles (Win32 `1167` after a replug or USB suspend) are detected and the device is reopened automatically. Cancelled overlapped reads are allowed to finish before their `OVERLAPPED` is released.
- The GUI is a WinForms front end compiled from the same C# driver source the PowerShell CLI embeds, so both share one implementation.

See [docs/PROTOCOL.md](docs/PROTOCOL.md) for the full protocol notes.

## Building from source

Requirements: PowerShell 5+ and the .NET Framework 4.x C# compiler (shipped with Windows). Everything is generated locally.

```powershell
.\make-icon.ps1   # draw assets/app.ico (optional)
.\build.ps1       # extract driver from A09F-Mouse.ps1 and compile the GUI .exe
```

`build.ps1` extracts the C# driver from the PowerShell script, appends `AppForm.part.cs`, and invokes `csc.exe /target:winexe`. `diag.ps1` is a HID enumeration helper used during development.

## Troubleshooting

| Symptom | Fix |
|---|---|
| "Another A09F tool is using the mouse" | Close the other GUI/CLI instance and retry. |
| "Could not detect scramble key" / `Win32=1167` | Unplug and replug the mouse, press Refresh, then delete the cached key file to force re-detection. |
| Config interface stalled | A failed/interrupted data-block write can leave the mouse waiting for more data. Replug to recover; this is known behaviour of the device family. |
| Colours don't change | Make sure the effect is `standard` and the colour was applied to all tables. `show` should list your value on all three colour lines. |
| No device found | Confirm the VID/PID with the PowerShell command above and make sure no vendor RGB utility holds the device exclusively. |

## Safety and disclaimer

Writes are permanent and made at your own risk. **Keep a backup.** This project is not affiliated with Holtek or any of the mouse brands listed above; it was reverse-engineered from public captures and community research.

## Credits

Protocol research and captures come from:

- [`salahmak/holtek-a09f-config`](https://github.com/salahmak/holtek-a09f-config) — the CLI/GUI and `PROTOCOL.md` this work is based on.
- OpenRGB issues [#3721](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/3721) and [#1393](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/1393).
- [`Abnegation/Gaming-Fury-Mouse-for-Linux`](https://github.com/Abnegation/Gaming-Fury-Mouse-for-Linux) — first published the scramble algorithm.
- [`juampe/OpenRGB`](https://github.com/juampe/OpenRGB) `holtek-void-support` — packet replays for Phoenix Void / E-Signal.

## License

Released under the [MIT License](LICENSE).
