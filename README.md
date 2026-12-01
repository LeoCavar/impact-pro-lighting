# Impact Pro Lighting

A small Windows app (plus a CLI) that controls the RGB lighting and other
settings of cheap Holtek-based gaming mice — no manufacturer driver required.
It talks directly to the mouse's hidden vendor HID interface using a
reverse-engineered protocol.

![Status](https://img.shields.io/badge/platform-Windows-blue)
![Hardware](https://img.shields.io/badge/VID%2FPID-04D9%3AA09F-orange)
![License](https://img.shields.io/badge/license-MIT-green)

## Download and run

Download **`Impact Pro Lighting.exe`** from the
[latest release](https://github.com/LeoCavar/impact-pro-lighting/releases/latest)
(or from the repository root), put it anywhere, and double-click it. It is a
self-contained .NET Framework WinForms app — no installer, no dependencies, no
administrator rights needed.

> The first thing to do is press **Backup**. Writes go straight into the mouse's
> on-board memory and there is no factory-reset command.

## What it can do

- Set a **static colour** with a colour picker or hex value (`RRGGBB`), applied
  to every colour zone on the mouse.
- Choose between 12 lighting effects: off, standard, breathing, neon, wave,
  key-reaction, trailing, drag, slide, yo-yo, marbles, flying star. Raw `P1`/`P2`
  effect parameters can be tweaked.
- Edit the **8-colour cycle palette** and the **8 DPI-stage colours**.
- Change the **polling rate** (1000/500 Hz verified; 250/125 inferred).
- **Back up** and **restore** the full on-board configuration.
- Read back and verify every write; a log shows what happened.

The command-line tool (`A09F-Mouse.ps1`) exposes the same functionality for
scripting:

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

`color.cmd` is a double-click wrapper that prompts for a hex colour.

## Supported mice

These are all the **same OEM hardware/platform** from Holtek, sold under many
brands. The identifying feature is USB VID `04D9`, PID `A09F`.

| Brand / model | Status |
|---|---|
| **MS Gaming Professional Impact Pro** | Tested here (bcdDevice `0x0300`) |
| Zelotes C-13 (2017) | Fully verified reference device (fw `0x0239`) |
| E-Signal LUOM G10 | Same hardware; USB name "USB Gaming Mouse" |
| Phoenix Void RGB | Protocol matches published captures |
| Fater MCR-9000B | Same VID/PID (bcdDevice `0x0302`); firmware differences likely |
| MSI M99 | Same controller; captures exist |
| Ardor Gaming Fury | Same controller, but **effect numbers differ** |
| Unbranded / rebadged `04D9:A09F` mice | Likely compatible |

Check your mouse in PowerShell:

```powershell
Get-PnpDevice -PresentOnly |
  Where-Object { $_.InstanceId -like '*VID_04D9&PID_A09F*' } |
  Select-Object Status, FriendlyName, InstanceId
```

If you see a `HID\VID_04D9&PID_A09F&MI_02` device with usage page `FF00`, the
app will find it. Other mice (including the HAVIT MS735, which shares the VID/PID
but uses a different firmware) are **not** guaranteed to work.

⚠️ Firmware variants can map effect numbers differently. On Ardor Fury, for
example, `08` is Standard and `01` is a breathing/ripple mode. The app reads
the current effect back so you can compare with the values in
[docs/PROTOCOL.md](docs/PROTOCOL.md).

## How it works

### 1. Finding the device

The mouse is a composite USB HID device with three interfaces:

| Interface | Purpose |
|---|---|
| `MI_00` | Boot mouse (buttons, X/Y, wheel) |
| `MI_01` | Keyboard, Consumer and System Control collections |
| `MI_02` | **Vendor-defined configuration** — usage page `0xFF00` |

The tool enumerates the HID device-interface class with `SetupDiGetClassDevs`,
opens each matching collection with `CreateFile`, checks `HidD_GetAttributes`
for `04D9:A09F`, and uses `HidP_GetCaps` to confirm usage page `FF00`. Two
handles are opened: a synchronous one for feature reports and an overlapped one
for the 32-byte input report stream.

### 2. Packets and the per-unit key

Commands are 8-byte HID **feature reports**:

```
[cmd, d1, d2, d3, d4, d5, d6, checksum]   checksum = (0xFF - sum(bytes 0..6)) & 0xFF
```

On the wire they are scrambled with a 6-character hex key that is **different
on every unit/batch**. The algorithm is a byte permutation, XOR with the key, a
rotate-left-by-3 of the 64-bit value, and a fixed per-byte add. On a fresh
plug-in, a feature read returns `scramble(00 × 8, key)`, which reveals the key;
otherwise the tool probes up to 256 candidates. The key is cached in
`%LOCALAPPDATA%\A09F-Tools\key.txt`.

Reading a group means sending `cmd | 0x80`; the answer appears in the feature
buffer on the next read. Larger tables also stream 32-byte input reports.
Data blocks are written with a `[cmd, page, length]` feature report followed by
32-byte output reports (sent with `WriteFile` on the interrupt OUT endpoint —
`HidD_SetOutputReport` times out on this firmware).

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

An important quirk found on the tested firmware: the **visible LEDs are driven
by the colour tables**, not just by the `0x0C` wheel register. So the app's
"Apply static colour" writes all three registers and sends the commit packet.
Very pale colours such as `#ccffff` can still look almost white at full LED
brightness — use a saturated value like `#00ffff` for an obvious cyan.

Every write is persisted immediately by the mouse and read back for
verification. There is no documented factory reset, so the backup is the way
back.

### 4. Windows implementation details

- Native P/Invoke only (`hid.dll`, `setupapi.dll`, `kernel32.dll`) — no third-party
  libraries, no hidapi, no kernel driver.
- A named mutex (`Local\A09F-Mouse-Control`) prevents the GUI and CLI from
  talking to the mouse at the same time; the HID feature buffer is shared and
  concurrent access corrupts replies.
- Stale handles (Win32 `1167` after a replug or USB suspend) are detected and
  the device is reopened automatically. Cancelled overlapped reads are allowed
  to complete before their `OVERLAPPED` is released.
- The GUI is a WinForms front end compiled from the same C# driver source that
  the PowerShell CLI embeds, so both share one implementation.

## Building

You need PowerShell 5+ and the .NET Framework 4.x C# compiler (shipped with
Windows). Everything is generated locally:

```powershell
.\make-icon.ps1   # draw assets/app.ico (optional)
.\build.ps1       # extract driver from A09F-Mouse.ps1, compile the GUI .exe
```

`build.ps1` pulls the C# driver out of the PowerShell script, appends
`AppForm.part.cs`, and invokes `csc.exe /target:winexe`. `diag.ps1` is a HID
enumeration helper used during development.

## Troubleshooting

- **"Another A09F tool is using the mouse"** — close the other instance (GUI or
  CLI) and retry.
- **"Could not detect scramble key" / "Win32=1167"** — unplug and replug the
  mouse, then press Refresh. Delete the cached key file to force re-detection.
- **Config interface stalled** — a failed/interrupted data-block write can
  leave the mouse waiting for more data. Replug recovers it. This is a known
  behaviour of this device family (reading group `0x09` does the same thing).
- **Colours don't change** — make sure the effect is `standard` and that the
  colour was applied to all tables. Check with `show`; all three colour lines
  should show your value.
- **No device found** — confirm the VID/PID with the PowerShell command above,
  and make sure no vendor RGB utility is holding the device exclusively.

## Safety and disclaimer

Writes are permanent and made at your own risk. Keep a backup. This project is
not affiliated with Holtek or any of the mouse brands listed above. It was
reverse-engineered from public captures and community research.

See [docs/PROTOCOL.md](docs/PROTOCOL.md) for the detailed protocol notes and
credits.

## Credits

Protocol research and captures come from:

- [`salahmak/holtek-a09f-config`](https://github.com/salahmak/holtek-a09f-config)
  — CLI/GUI and the full `PROTOCOL.md` this work is based on.
- OpenRGB issues [#3721](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/3721)
  and [#1393](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/1393).
- [`Abnegation/Gaming-Fury-Mouse-for-Linux`](https://github.com/Abnegation/Gaming-Fury-Mouse-for-Linux)
  — first published the scramble algorithm.
- [`juampe/OpenRGB`](https://github.com/juampe/OpenRGB) `holtek-void-support` —
  packet replays for Phoenix Void / E-Signal.

Licensed under the MIT License.
