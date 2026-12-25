<div align="center">

<img src="assets/goosenes-mascot.png" alt="GooseNES mascot, a smiling white goose holding a retro game controller" width="280" />

# GooseNES

**A little goose. A lot of 8-bit emulation.**

![Version](https://img.shields.io/badge/release-v0.1-orange?style=flat-square)
![Platform](https://img.shields.io/badge/platform-Ubuntu%20x86--64-7857b0?style=flat-square)
![Language](https://img.shields.io/badge/language-Goose%20v2026.4-397f72?style=flat-square)
![Status](https://img.shields.io/badge/status-experimental-777?style=flat-square)

An experimental Nintendo Entertainment System emulator written primarily in **[Goose](https://github.com/aardappel/goose) v2026.4**, with a small C/SDL3 bridge for desktop integration.

**HodgkinsStudios · Version 0.1**

</div>

---

## Overview

**Project status: Technical demo / showcase.** This repository is retained as a technical showcase. For the actively maintained NES and Famicom emulator from HodgkinsStudios, see [CipherNES](https://github.com/HodgkinsStudios/CipherNES).

GooseNES is a native Linux NES emulator built around a Goose CPU, PPU, APU, cartridge bus and emulation scheduler. The project focuses on a usable desktop experience and improving hardware compatibility through independently verified test ROMs. This source tree includes development improvements beyond the v0.1 release; no new release is implied.

### Features

- **NES hardware:** 6502-compatible CPU emulation, graphics rendering, NES sound generation and cartridge memory mapping.
- **Cartridges:** iNES and NES 2.0 support for mapper IDs 0, 1, 2, 3, 4, 5, 7, 9, 10, 11, 13, 21, 22, 23, 25, 28, 34, 66, 69, 70, 71 and 78. This includes NROM, MMC1, MMC3, partial MMC5, Action 53 and several other boards; individual revisions and modes may be incomplete.
- **Famicom Disk System (experimental):** `.fds` disk images, disk-side switching, preliminary IRQ behavior and expansion sound, with a separate user-supplied 8 KiB BIOS.
- **NES Sound Format (experimental):** `.nsf` loading, track switching and CPU/APU-based INIT/PLAY execution.
- **Audio:** Emulated APU mixing sent to a 48 kHz SDL3 output stream.
- **Desktop interface:** Native media picker, reset and quit controls, FDS BIOS loading, disk-side and NSF track selection.
- **Input:** Keyboard and SDL3 gamepad support, automatic device selection, hot-plug detection and customizable bindings saved under `~/.local/share/HodgkinsStudios/GooseNES/`.
- **Display:** Original 256×240 video output with nearest-neighbor scaling and aspect ratio preserved. Windowed and fullscreen modes are available.

## AccuracyCoin results

The **complete 147-test AccuracyCoin ROM** was rerun on the current development source on December 13, 2026. The emulated game reached its final results screen, showing **147 tests passed out of 147**, with **0 failed tests**. The image below was captured directly from GooseNES's emulated NES framebuffer after the run completed, then enlarged by nearest-neighbor scaling for readability. Two independent cold-start runs produced identical final framebuffer hashes.

<div align="center">

<img src="screenshots/accuracycoin_final.png" alt="AccuracyCoin NES test ROM final results screen displaying Tests Passed: 147 / 147" width="768" />

**AccuracyCoin: 147 / 147 tests passing (100%)**

</div>

This number is a *test-suite score*, **not** a measure of total NES compatibility or hardware accuracy. It describes this particular AccuracyCoin run on the current development core; other games or tests may expose additional issues. The original ROM and source are available from the [AccuracyCoin project](https://github.com/100thCoin/AccuracyCoin). No test ROMs, private test tools or additional result files are included here.

## Install and run

### Ubuntu x86-64 release build

For published versions, download the compiled Ubuntu archive from the GitHub release assets, extract it, and launch with the included `run.sh` if supplied. A compatible graphics driver and SDL3 runtime environment are needed. ROMs are **not included**. The score above was obtained from the current development source, not from an earlier published binary.

### Build from source

You'll need Ubuntu x86-64 and the **Goose v2026.4** compiler in your `PATH`. A working C toolchain (such as GCC), Goose's native graphics support and its SDL3 dependencies must also be available. From the repository root:

```bash
chmod +x build.sh
./build.sh -o ./GooseNES
./GooseNES
```

Use **File → Load NES / FDS / NSF** to select a legally obtained supported file. For FDS, load your own 8 KiB BIOS using **File → Load FDS BIOS** first. Alternatively:

```bash
./GooseNES --rom /path/to/your-game.nes
./GooseNES --fds-bios /path/to/disksys.rom --rom /path/to/disk.fds
./GooseNES --rom /path/to/music.nsf
```

When specifically needed for an MMC3A cartridge, the optional `--mmc3-revision a` argument selects that MMC3 hardware revision. NES 2.0 submapper metadata can identify certain revisions automatically. The native build helper (`build.sh`) and compiler manifest (`main.build`) are source build instructions, not compiled outputs. Launch from the repository root so the runtime icon can be found.

## Controls

Open **Config → Input** to customize keyboard or gamepad bindings. Gameplay pauses while the input configuration window is open. GooseNES saves input settings to the current user's local configuration directory; gamepad input takes priority while a gamepad is attached, returning to keyboard input when it disconnects.

Use **System → Fullscreen** or **Escape** during gameplay to toggle fullscreen without stretching the original image. Use **File → Next FDS Disk Side** or **File → Next NSF Track** when applicable.

## Project layout

```text
assets/       Mascot and app/window icons
core/         CPU, PPU, APU, cartridge, FDS, NSF and timing implementation (Goose)
input/        Key and gamepad mapping (Goose)
platform/     Small SDL3 system interface (C and Goose declarations)
packaging/    Optional Linux desktop launcher template
screenshots/  Verified AccuracyCoin final-results screenshot
main.goose    Desktop frontend and program entry point
main.build    Goose compiler manifest for native C bridge
build.sh      Source build helper
README.md     Project and build information
```

## Current limitations

GooseNES is **experimental**, not a full-compatibility emulator. Supported mapper IDs do not guarantee compatibility with every board revision or ROM. MMC5 RAM/ExRAM and scanline IRQ behavior, sprite overflow, CPU/PPU timing edge cases, APU channel balance, FDS disk/IRQ operation, NSF expansion audio and PAL region timing are incomplete or not fully validated. NES 2.0 exponent/multiplier ROM sizes are not supported. Game compatibility and real-device audio/gamepad behavior are not fully validated on every Linux configuration.

## Attribution

GooseNES is a **HodgkinsStudios** project. The GooseNES goose mascot and its program icons were created for this emulator. AccuracyCoin is an independent NES test suite by Chris Siebert (100thCoin). Nintendo and Nintendo Entertainment System are trademarks of Nintendo; this project is independent and is not affiliated with Nintendo. No copyrighted game ROMs, BIOS images or commercial game assets are distributed in this source repository.

**License:** A repository-wide source license has not yet been selected. Until a license is added, do not assume permission to redistribute or modify this project beyond applicable law. Third-party Goose and SDL3 components are governed by their own licenses.
