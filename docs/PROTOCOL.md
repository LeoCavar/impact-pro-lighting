# Holtek 04D9:A09F protocol notes

Reverse-engineering notes for the Holtek-based mouse sold as Zelotes C-13,
E-Signal LUOM G10, Phoenix Void RGB, Fater MCR-9000B, MSI M99, Ardor Gaming
Fury, and the "MS Gaming Professional Impact Pro". This file summarises the
parts used by this project; the original, more complete write-up is
[here](https://github.com/salahmak/holtek-a09f-config/blob/main/docs/PROTOCOL.md).

## USB layout

| Interface | Purpose | Notes |
|---|---|---|
| 0 | Boot mouse | 5 buttons, 16-bit X/Y, wheel, AC pan |
| 1 | Extra keys | Keyboard (ID 1), System Control (ID 2), Consumer (ID 3), vendor `FF01` (ID 6) |
| 2 | Configuration | Usage page `0xFF00`; 32-byte Input, 32-byte Output, 8-byte Feature (Windows reports 33/33/9 including report IDs) |

## Feature-report commands

Plain packet:

```
[cmd, d1, d2, d3, d4, d5, d6, chk]   chk = (0xFF - (cmd + d1 + ... + d6)) & 0xFF
```

Every packet on the wire is scrambled with a 6-character ASCII key (hex
characters `0-9A-F`) unique to a unit or batch:

```text
ADD = [0x25, -0x0A, -0x1C, 0x76, 0x47, 0x54, -0x1A, 0x76]

q = [ p5, p4^k0, p7^k1, p6^k2, p1^k3, p0^k4, p3^k5, p2 ]
wire[i] = ((((q[i] << 3) & 0xFF) | (q[i+1] >> 5)) + ADD[i]) & 0xFF
```

That is a byte permutation, XOR with the key, a 64-bit rotate-left by 3, and a
per-byte add. Wrong keys fail the device's checksum and are silently ignored.

### Finding the key

Right after plug-in, `GET_FEATURE` returns `scramble(00 × 8, key)`, so the key
falls out directly. Later the buffer holds a status packet
`[00, s1, s2, s3, 00, 00, 00, 00]`; characters 0, 1, 2 and 4 are still exact and
the remaining two are found by probing at most 256 candidates with a read
command. The result is cached per machine.

### Reading and writing

- Read group `cmd` with `cmd | 0x80` and zero arguments. The reply appears in
  the feature buffer on the next `GET_FEATURE`, shaped `[cmd|0x80, values…, 00]`.
- Larger groups also stream 32-byte input reports immediately after the request.
- Simple settings are a single feature report.
- Tables are a feature report `[cmd, page, length]` followed by 32-byte output
  reports. On Windows these must be written with `WriteFile` to the HID
  collection; `HidD_SetOutputReport` times out on the tested firmware and can
  leave the device waiting for data until it is replugged.
- Writes are stored in the mouse immediately and survive a replug. The vendor
  software finishes a session with `08 aa cc ee`, which looks like a commit;
  this project sends it after colour/palette changes.

## Groups

| Cmd | Meaning | Status |
|---|---|---|
| `0x01` | Polling divider, rate = 1000/div | 1000/500 verified, 250/125 inferred |
| `0x0C` | Wheel colour `R G B` | verified |
| `0x0D` | Effect `mode p1 p2` | verified for Standard/Neon |
| `0x10` page 0 | Cycle palette, 8 × RGB | verified |
| `0x10` page 1 | DPI-stage colours, 8 × RGB | verified |
| `0x11` | DPI table, 8 bytes, bit 7 disables a stage | enable verified, values unknown |
| `0x12` | Button map, 64 bytes (16 × `[type,0,code,0]`) | verified |
| `0x00` | Firmware version | read verified |
| `0x08` | Vendor commit/save (`aa cc ee`) | optional |
| `0x09` | ⚠ Reading `0x89` stalls the config interface until replug | don't send |
| `0x02`, `0x03`, `0x0B` | Unknown settings | not implemented |

### Lighting effects (C-13 / E-Signal firmware)

| Mode | Effect | Default p1 p2 |
|---|---|---|
| `00` | Off | `00 00` |
| `01` | Standard (uses `0x0C` colour) | `ff 00` |
| `02` | Breathing | `03 00` |
| `03` | Neon (built-in colours) | `03 ff` |
| `04` | Wave | `03 ff` |
| `05` | Key reaction | `ff 00` |
| `06` | Trailing | `02 00` |
| `07` | Drag | `02 00` |
| `08` | Slide | `ff 00` |
| `09` | Yo-yo | `ff 10` |
| `0A` | Marbles | `ff 01` |
| `0B` | Flying star | `ff 00` |

⚠ Other firmwares renumber these: on Ardor Gaming Fury, `08` is Standard and
`01` is a breathing/ripple effect.

### Button map

64 bytes = 16 entries of 4 bytes `[type, 00, code, 00]`.

| Type | Meaning | Codes |
|---|---|---|
| `01` | Mouse function | `f0` left, `f1` right, `f2` middle, `f3` back, `f4` forward |
| `03` | Consumer/media key | `cd` play/pause, `b5` next, `b6` previous, `e2` mute, `e9`/`ea` volume |
| `04` | Wheel (factory) | `01`, `02` |
| `07` | DPI | `01` DPI+, `02` DPI−, `03` DPI cycle |
| `00` | Disabled | — |

Slots on the reference mouse: 1 left, 2 right, 3 wheel click, 4 forward, 5
back, 6 DPI, 15–16 wheel.

## Firmware-specific finding

On the tested "Impact Pro" unit (bcdDevice `0x0300`), changing only the `0x0C`
register did **not** change the visible LEDs; the illumination followed the
`0x10` colour tables. This project therefore writes the same colour to the
wheel register, the cycle palette and the DPI-colour table for a static colour,
then sends the commit packet. This was confirmed by setting all three to
`#00ff00` and observing green LEDs.

## Credits

- [`salahmak/holtek-a09f-config`](https://github.com/salahmak/holtek-a09f-config)
  — protocol documentation and reference implementation.
- [OpenRGB issue #3721](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/3721)
  (Ardor Gaming Fury) and
  [#1393](https://gitlab.com/CalcProgrammer1/OpenRGB/-/issues/1393) (MSI M99)
  — raw USB captures.
- [`Abnegation/Gaming-Fury-Mouse-for-Linux`](https://github.com/Abnegation/Gaming-Fury-Mouse-for-Linux)
  — original scramble algorithm.
- [`juampe/OpenRGB`](https://github.com/juampe/OpenRGB) `holtek-void-support`
  branch — packet replays for Phoenix Void / E-Signal.
