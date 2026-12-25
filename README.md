# SNES on FPGA

A Super Nintendo on the RealDigital Urbana board (Spartan-7 XC7S50), built as a two-person final project for ECE 385 at UIUC and presented at the course's final project showcase.

It builds on the [MiSTer SNES core](https://github.com/MiSTer-devel/SNES_MiSTer), with a hand-written and marginally improved SystemVerilog S-CPU, alongside a cutom memory system for this board.

![ECE 385 Showcase Project](ECE_385_showcase/ShowcasePhoto-%234.png)

![](ECE_385_showcase/ShowcasePhoto-%233.png)


## Highlights

- **S-CPU in SystemVerilog:** bus timing, DMA and HDMA engines, interrupts, math unit and joypad logic, translated by hand from MiSTer's VHDL, with fuller reset coverage
- **ROM memory system:** SPI flash to DDR3 boot loader, plus a direct-mapped 8 KB cache that stalls the CPU on a miss
- **HDMI output** from a three-line buffer with frame locking, so no frame buffer is needed
- **DSP-1 support** for Super Mario Kart, switch-based game selection and a real SNES controller

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full design.

## Team

- **Daniel Farahmand:** S-CPU, SPI Flash Reader, PPU Submodule Rewriting (Intel Altera), Game Selection, Line-Buffer, Audio DAC, Top-Level Organization <!-- TODO: add your other work -->
- **Ryan Xia:** DDR3 ROM path and Boot Loader, CPU Implementation and Wrapping, Top-Level Organization <!-- TODO: add their other work -->

## Credits and license

The 65C816, PPU, audio and DSP-1 cores, and the CPU design we translated, come from MiSTer's SNES core (GPL-3.0). <!-- TODO: add the GPL-3.0 LICENSE file and an attribution header in scpu.sv -->
