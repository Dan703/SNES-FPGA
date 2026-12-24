# SNES on FPGA

A Super Nintendo on the RealDigital Urbana board (Spartan-7 XC7S50), built as a two-person final project for ECE 385 at UIUC and presented at the course's final project showcase.

It builds on the [MiSTer SNES core](https://github.com/MiSTer-devel/SNES_MiSTer), with a hand-translated SystemVerilog S-CPU and a memory system for this board.

<!-- TODO: add a photo or GIF of a game running -->

## Highlights

- **S-CPU in SystemVerilog:** bus timing, DMA and HDMA engines, interrupts, math unit and joypad logic, translated by hand from MiSTer's VHDL, with fuller reset coverage
- **ROM memory system:** SPI flash to DDR3 boot loader, plus a direct-mapped 8 KB cache that stalls the CPU on a miss
- **HDMI output** from a three-line buffer with frame locking, so no frame buffer is needed
- **DSP-1 support** for Super Mario Kart, switch-based game selection and a real SNES controller

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full design.

## Build

- Tools: Vivado <!-- TODO: version -->
- TODO: IP settings (clock wizards, MIG, HDMI TX, AXI Quad SPI, block RAMs)
- TODO: how to build and flash the combined ROM image at the offsets in `game_table`

No game ROMs are included. Supply your own legally obtained dumps.

## Team

- **Daniel Farahmand:** SystemVerilog S-CPU <!-- TODO: add your other work -->
- **TODO partner name:** DDR3 ROM path <!-- TODO: add their other work -->

## Credits and license

The 65C816, PPU, audio and DSP-1 cores, and the CPU design we translated, come from MiSTer's SNES core (GPL-3.0). <!-- TODO: add the GPL-3.0 LICENSE file and an attribution header in scpu.sv -->
