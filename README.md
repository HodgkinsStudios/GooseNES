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

GooseNES is a native Linux NES emulator built around a Goose CPU, PPU, APU, cartridge bus and emulation scheduler. Version 0.1 is an early release focused on building a usable foundation and improving hardware compatibility through independently verified test ROMs.

### Features

- **NES hardware:** 6502-compatible CPU emulation, graphics rendering, NES sound generation and cartridge memory mapping.
- **Cartridges:** NROM (mapper 0) and MMC3 (mapper 4), with banking and scanline IRQ support. Other mappers are not yet supported.
- **Audio:** Emulated APU mixing sent to a 48 kHz SDL3 output stream.
- **Desktop interface:** Native ROM picker, reset and quit controls.
- **Input:** Keyboard and SDL3 gamepad support, automatic device selection, hot-plug detection and customizable bindings saved under `~/.local/share/HodgkinsStudios/GooseNES/`.
- **Display:** Original 256×240 video output, presented with its aspect ratio preserved.

## AccuracyCoin results

The **complete 147-test AccuracyCoin ROM** was rerun on the v0.1 source. The emulated game reached its final results screen, showing **111 tests passed out of 147**, with **36 failed tests**. The image below was captured directly from GooseNES's emulated NES framebuffer after the run completed, then enlarged by nearest-neighbor scaling for readability.

<div align="center">

<img src="screenshots/accuracycoin_final.png" alt="AccuracyCoin NES test ROM final results screen displaying Tests Passed: 111 / 147" width="768" />

**AccuracyCoin: 111 / 147 tests passing (75.5%)**

</div>

This number is a *test-suite score*, **not** a measure of total NES compatibility or hardware accuracy. It describes this particular AccuracyCoin run; other games or tests may expose additional issues. In separate dedicated verification, all 18 targeted MMC3 ROMs passed. Some APU, DMA, PPU and interrupt edge cases remain incomplete.

## Install and run

### Ubuntu x86-64 release build

Download the compiled Ubuntu archive from the GitHub release assets, extract it, and launch with the included `run.sh`. A compatible graphics driver and SDL3 runtime environment are needed. ROMs are **not included**.

### Build from source

You'll need Ubuntu x86-64 and the **Goose v2026.4** compiler in your `PATH`. Goose's native graphics support and its SDL3 dependencies must also be available. From the repository root:

```bash
chmod +x build.sh
./build.sh -o ./GooseNES
./GooseNES
```

Use **File → Load NES Rom** to select a legally obtained supported `.nes` file. Alternatively:

```bash
./GooseNES --rom /path/to/your-game.nes
```

When specifically needed for an MMC3A cartridge, the optional `--mmc3-revision a` argument selects that MMC3 hardware revision. The native build helper (`build.sh`) and compiler manifest (`main.build`) are source build instructions, not compiled outputs.

## Controls

Open **Config → Input** to customize keyboard or gamepad bindings. GooseNES saves input settings to the current user's local configuration directory; gamepad input takes priority while a gamepad is attached, returning to keyboard input when it disconnects.

## Project layout

```text
assets/       Mascot and app/window icons
core/         CPU, PPU, APU, cartridge and timing implementation (Goose)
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

This is an **experimental v0.1 release**, not a full-compatibility emulator. Only mappers 0 and 4 are supported. Some CPU/PPU cycle-level behaviors, DMC/OAM DMA overlap cases, APU timing details, MMC6 RAM behavior and other hardware edge cases are still inaccurate. Game compatibility and real-device audio/gamepad behavior are not fully validated on every Linux configuration.

## Attribution

GooseNES is a **HodgkinsStudios** project. The GooseNES goose mascot and its program icons were created for this emulator. Nintendo and Nintendo Entertainment System are trademarks of Nintendo; this project is independent and is not affiliated with Nintendo. No copyrighted game ROMs, BIOS images or commercial game assets are distributed in this source repository.

**License:** A repository-wide source license has not yet been selected. Until a license is added, do not assume permission to redistribute or modify this project beyond applicable law.
