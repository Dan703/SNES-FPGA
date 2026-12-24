# SNES on FPGA: Architecture

A Super Nintendo on the RealDigital Urbana board (Spartan-7 XC7S50). This document covers the whole system, with most of the detail on the **S-CPU** (`scpu.sv`), which we translated by hand from VHDL into SystemVerilog.

## Contents

1. [System overview](#1-system-overview)
2. [The S-CPU](#2-the-s-cpu)
3. [How our S-CPU differs from MiSTer's](#3-how-our-s-cpu-differs-from-misters)
4. [CPU wrapper](#4-cpu-wrapper)
5. [Memory system](#5-memory-system)
6. [Video, audio and input](#6-video-audio-and-input)
7. [Design tradeoffs and limitations](#7-design-tradeoffs-and-limitations)

---

## 1. System overview

```mermaid
flowchart LR
    FLASH[SPI flash<br/>all ROM images] -->|boot copy| LOADER[ROM loader]
    LOADER --> DDR[(DDR3)]
    DDR --> CACHE[8 KB ROM cache]
    CACHE <-->|A bus| CPU[S-CPU + 65C816]
    CPU <--> WRAM[(128 KB WRAM)]
    CPU <--> CART[SRAM / DSP-1]
    CPU <-->|B bus| PPU[S-PPU]
    CPU <-->|B bus| APU[SPC700 + S-DSP]
    PPU --> LB[3-line buffer] --> HDMI[HDMI 640x480]
    APU --> DAC[Delta-sigma DAC]
    PAD[SNES controller] --> CPU
```

| Module (file) | Role |
|---|---|
| `snes_emulator_top` | Clocks, reset, stall and frame-lock logic, interconnect |
| `SCPU` (`scpu.sv`) | Bus timing, DMA/HDMA, interrupts, math, I/O registers |
| `snes_cpu_wrapper` | WRAM, WRAM data port, read multiplexer |
| `snes_memory_wrapper` (`ddr3_cache_mem.sv`) | ROM cache, mapping, SRAM, DSP-1 |
| `snes_flash_reader`, `snes_rom_loader`, `snes_ddr3_reader` | Getting ROM data from flash into DDR3 and back out |
| `snes_ppu_wrapper`, `snes_apu_wrapper` | MiSTer PPU and audio cores plus their block RAM |
| `snes_line_buffer`, `vga_controller` | Scaling to HDMI timing |
| `urbana_audio_dac` | 1-bit stereo audio output |
| `joypad_shift_reg`, `game_table` | Controller input and game selection |

---

## 2. The S-CPU

The SNES CPU chip (Ricoh 5A22) is more than a processor. It wraps a **65C816 core** with the logic that decides *when* the core runs, *what* it talks to, and *what else* uses the bus. `scpu.sv` is that wrapper. The 65C816 itself (`P65C816`) is MiSTer's core, instantiated inside it.

```mermaid
flowchart TB
    subgraph SCPU
        TIM[Clock and speed control] --> P65[P65C816 core]
        REF[Refresh] --> TIM
        HV[H/V counters<br/>NMI and IRQ] --> P65
        DMA[DMA / HDMA engine] --> ARB{Bus mux}
        P65 --> ARB
        P65 <--> IO[I/O registers<br/>math, joypad, MDR]
    end
    ARB --> ABUS[A bus: 24-bit CA]
    ARB --> BBUS[B bus: 8-bit PA]
```

### 2.1 Clocking: one clock, many enables

Every register runs on the 21.477 MHz master clock. Slower "CPU clocks" are **clock-enable pulses**, not separate clock signals, which keeps the whole S-CPU in one clock domain.

| Signal | Meaning |
|---|---|
| `P65_CLK_CNT` | Master clocks elapsed in the current CPU cycle |
| `DMA_CLK_CNT` | Free-running count from 0 to 7 for DMA cycles |
| `INT_CLKR_CE` | Middle of a bus cycle: read and write strobes assert |
| `INT_CLKF_CE` | End of a bus cycle: data is captured, the 65C816 steps |

The 65C816 advances only on `INT_CLKF_CE`, and never during refresh. It is also held in reset for 150 master clocks after release.

### 2.2 Variable bus speed

The length of each CPU cycle depends on the address being accessed:

$$f_{CPU} = \frac{21.477\ \text{MHz}}{N}, \qquad N \in \{6, 8, 12\}$$

| Speed | $N$ | Effective rate | Used for |
|---|---|---|---|
| Fast | 6 | 3.58 MHz | Internal cycles, most I/O, ROM in banks `$80`+ when `MEMSEL` = 1 |
| Slow | 8 | 2.68 MHz | WRAM, `$6000`–`$7FFF`, other ROM |
| Extra slow | 12 | 1.79 MHz | `$4000`–`$41FF` (serial joypad ports) |

The decode is combinational, from the 65C816's address and its `VPA`/`VDA` outputs. When both are low there is no bus access, so the cycle is fast. The strobe point is always count 2; only the end of the cycle moves.

### 2.3 Bus ownership

Three masters share the buses, with priority **HDMA > DMA > CPU**.

- `DMA_ACTIVE` (DMA or HDMA running) removes `RDY` from the 65C816, so it stalls.
- DMA takes over on its own 8-clock boundary (`DMA_CLK_CNT == 7`).
- The CPU gets the bus back at the end of a CPU cycle.
- Neither handover happens during refresh.

The **A bus** carries 24-bit addresses (cartridge and WRAM). The **B bus** carries 8-bit addresses for the registers at `$2100`–`$21FF` (PPU, APU, WRAM port). A DMA transfer reads one bus and writes the other in the same cycle, so the data never passes through the 65C816. The idle B bus parks at `0xFF` with both strobes high.

### 2.4 Address decode

| CPU address | Result |
|---|---|
| Banks `$00`–`$3F`, `$80`–`$BF`: `$0000`–`$1FFF` | Remapped to `$7E:0000`, `RAMSEL_N` low |
| Same banks: `$2100`–`$21FF` | B bus access |
| Same banks: `$4000`–`$43FF` | S-CPU internal registers (`IO_SEL`) |
| Same banks: `$8000`–`$FFFF` | `ROMSEL_N` low |
| Banks `$7E`–`$7F` | WRAM |
| Banks `$40`–`$7D`, `$C0`–`$FF` | `ROMSEL_N` low |

### 2.5 General-purpose DMA

Writing a channel mask to `$420B` starts DMA. Each of the eight channels has its own registers at `$43x0`–`$43xA`.

| `DMAPx` bits | Meaning |
|---|---|
| 7 | Direction: A to B, or B to A |
| 6 | HDMA indirect addressing |
| 4:3 | A-bus address: increment, decrement or fixed |
| 2:0 | Transfer pattern |

```mermaid
stateDiagram-v2
    [*] --> DS_IDLE
    DS_IDLE --> DS_TRANSFER: MDMAEN not zero
    DS_TRANSFER --> DS_TRANSFER: one byte per cycle
    DS_TRANSFER --> DS_NEXT: byte count reaches zero
    DS_NEXT --> DS_TRANSFER: more channels
    DS_NEXT --> DS_IDLE: all done
```

**Channel priority.** `GetDMACh` is a priority encoder that picks the lowest-numbered enabled channel.

**Transfer patterns.** `DMA_TRMODE_TAB` gives the B-bus offset for each step, so one engine serves every register layout. For example, mode 1 alternates `p, p+1`, which suits the 16-bit VRAM data port, and mode 4 walks `p` through `p+3`.

**Byte count.** `DAS` is decremented before it is compared with zero, so a starting value of 0 transfers 65,536 bytes, as on hardware.

At one byte per 8 master clocks, a 37-line vertical blank fits about

$$\frac{37 \times 1364}{8} \approx 6.3\ \text{KB}$$

before refresh and setup overhead. This is why games rely on DMA to update graphics.

### 2.6 HDMA

HDMA sends a few bytes to the PPU on every visible scanline, which is how games do gradients, windows and per-line Mode 7 changes. Each channel walks a table in memory: a line-count byte, then data (or, in indirect mode, a 2-byte pointer to data).

```mermaid
stateDiagram-v2
    [*] --> HDS_IDLE
    HDS_IDLE --> HDS_INIT: start of frame
    HDS_IDLE --> HDS_TRANSFER: hblank, data due
    HDS_IDLE --> HDS_INIT: hblank, only counts to update
    HDS_TRANSFER --> HDS_INIT: last byte of last channel
    HDS_INIT --> HDS_INIT: next channel
    HDS_INIT --> HDS_INIT_IND: indirect reload
    HDS_INIT --> HDS_INIT_END: last channel done
    HDS_INIT_IND --> HDS_INIT: pointer read, more channels
    HDS_INIT_IND --> HDS_INIT_END: pointer read, last channel
    HDS_INIT_END --> HDS_IDLE
```

- **Line counter.** `NTLRx` counts down once per line. Bit 7 means "repeat": keep transferring every line. A fetched value of 0 ends the channel for the frame.
- **Waiting for DMA.** A pending HDMA takes over when general DMA finishes its current transfer *pattern* (1 to 4 bytes), flagged by `DMA_PATTERN_END`.
- **Conflicts.** HDMA on a channel cancels general DMA on that channel.

**The one-cycle pipeline.** The engine decides on one falling edge, drives strobes on the next rising edge, and captures data on the falling edge after that:

```
   INT_CLKF_CE           INT_CLKR_CE           INT_CLKF_CE
   set DMA_A, DMA_B,     assert RD/WR          data valid on DI
   FETCH_* flag          strobes               store into NTLR or DAS
```

`DMA_CH_LATCH` remembers which channel asked, because the priority encoder may already point at the next one by the time the data arrives.

### 2.7 Video timing, NMI and IRQ

The S-CPU keeps its own dot and line counters (`H_CNT`, `V_CNT`), realigned by the PPU's `HBLANK` and `VBLANK` edges.

- **NMI:** `NMI_FLAG` sets at the start of vblank and clears when `$4210` is read.
- **IRQ:** fires at a programmable H position, V position or both (`$4207`–`$420A`), and clears when `$4211` is read.

### 2.8 WRAM refresh

The real console's WRAM is DRAM, and the CPU pauses once per scanline to refresh it. Our WRAM is block RAM and needs no refresh, but games depend on the timing, so the pause is reproduced. Starting near dot 128, the CPU is held for about 40 master clocks. A short chain of delay flip-flops (`REFRESH_EN` to `REFRESHED`) aligns the pause with the clock edges.

### 2.9 Multiply and divide

Writing `$4203` starts an $8 \times 8$ multiply and writing `$4206` starts a $16 \div 8$ divide. Both are iterative, one step per bus cycle, so no hardware multiplier or divider is needed.

- **Multiply (8 cycles):** shift-and-add. `RDDIV` doubles as the multiplier's shift register while the product builds in `RDMPY`.
- **Divide (16 cycles):** restoring division. The divisor starts shifted left by 15 and moves right each step, with the quotient in `RDDIV` and the remainder in `RDMPY`.

A game that reads early sees a partial result, as on hardware. Division by zero needs no special case: the comparison always succeeds, giving a quotient of `0xFFFF` with the dividend as remainder.

### 2.10 Open bus (MDR)

`MDR` holds the last value seen on the data bus. Reads of unmapped I/O, and unused bits in status registers, return it. Some games depend on this, so returning zeros would not be equivalent.

### 2.11 Joypads

There are two access paths that share the controller pins:

- **Manual:** software drives the latch through `$4016` and each read clocks one bit.
- **Auto-read:** during vblank the hardware clocks out 16 bits per port into `$4218`–`$421B`, with a busy flag in `$4212`.

---

## 3. How our S-CPU differs from MiSTer's

`scpu.sv` is a hand translation of MiSTer's `CPU.vhd`. The architecture, state machines and timing described above are MiSTer's design. Our changes, checked against the upstream `master` branch:

**Reset coverage.** We added reset values for 19 signals that upstream leaves out of its reset branches:

| Area | Signals |
|---|---|
| Interrupt outputs | `P65_NMI_N`, `P65_IRQ_N` |
| HDMA timing | `LONG_FALLING_VBLANK_FF`, `HDMA_VBLANK_EDGE`, `HDMA_HBLANK_EDGE`, `HDMA_INIT_START`, `HDMA_START` |
| DMA/HDMA datapath | `DMA_A`, `DMA_B`, `DMA_DIR`, `DMA_TRANSFER`, `DMA_CH_LATCH`, `DMA_CH_IND`, `HDMA_CH_LAST_IND` |
| HDMA strobe flags | `FETCH_SCANLINE_COUNTER`, `FETCH_IND_ADDR`, `HDMA_TRANSFER`, `HDMA_BUS_ACTIVE` |
| Joypad | `JOY_POLL_STRB` |

This matters here because the game selector restarts the console with a button, without reconfiguring the FPGA. Anything not reset would carry over from the previous game.

**Removed features** that this board does not use: turbo mode, savestate HDMA handling, multitap (joypads 3 and 4) and the `SNI_JOY` mirror.

**One behavior difference to fix.** `$4213` (`RDIO`) returns `0x00` in our version. Upstream returns the `$4201` value, with bit 7 gated by an input pin.

**Verification.** The translation passed a lockstep comparison against MiSTer's CPU. Such a test covers the behavior it exercises, so differences on unused paths, like the one above, can remain.

---

## 4. CPU wrapper

- **WRAM:** 128 KB of block RAM, addressed by the A bus or by the data port.
- **WRAM data port (`$2180`–`$2183`):** a 17-bit auto-incrementing address for sequential access over the B bus.
- **Read multiplexer:** selects PPU, APU, cartridge or WRAM data.
- **DMA data bypass:** the S-CPU's data output is `MDR`, which updates at the *end* of a cycle. During a DMA transfer the destination needs the byte in the *same* cycle, so the wrapper routes the source data straight to `cpu_do`.

---

## 5. Memory system

### 5.1 Boot path

1. All game images sit in the on-board SPI flash.
2. `sw[5:3]` selects a game. `game_table` supplies its flash address, size mask, mapping and cartridge features.
3. `snes_flash_reader` reads 16-byte lines with the SPI fast-read command (`0x0B`).
4. `snes_rom_loader` writes each line to DDR3.
5. When `boot_done` rises, the DDR3 port switches to the cache and the console leaves reset.

### 5.2 ROM cache

Direct-mapped, 512 lines of 16 bytes (8 KB):

| Bits of ROM offset | 21:13 | 12:4 | 3:0 |
|---|---|---|---|
| Field | Tag | Index | Byte offset |

Data and tags are in **distributed (LUT) RAM**, which reads combinationally, so a hit answers within the same cycle. The ROM offset depends on the cartridge mapping:

- **LoROM:** `{ca[22:16], ca[14:0]}`
- **HiROM:** `{ca[21:16], ca[15:0]}`

### 5.3 Handling a miss

A miss raises `cache_stall`, which gates the CPU clock through a `BUFGCE`. The CPU, DMA engine and WRAM freeze mid-access. The cache keeps running on the ungated clock, fetches the line and releases the CPU.

The PPU and APU clocks keep running during a miss. The CPU therefore loses a little time relative to video and audio, and its H/V counters realign at the next blanking edge.

The request crosses from 21 MHz to the DDR3 clock with a **four-phase handshake** and two-flip-flop synchronizers. The reply carries the line address it answers, so a stale reply left over from a reset is detected and retried.

### 5.4 Cartridge hardware

- **SRAM:** 2 KB or 8 KB window in block RAM. Saves are lost at power-off.
- **DSP-1:** MiSTer's `DSPn` core with a fractional clock enable of about 7.6 MHz.

---

## 6. Video, audio and input

**Video.** A full frame buffer would not fit, so the PPU writes into a ring of three 256-pixel line buffers (15-bit color). HDMI reads the newest complete line, doubled horizontally, over two output lines.

**Frame lock.** The nominal refresh rates differ slightly:

$$f_{SNES} = \frac{21.477 \times 10^6}{1364 \times 262} \approx 60.10\ \text{Hz}, \qquad f_{HDMI} = \frac{25.175 \times 10^6}{800 \times 525} \approx 59.94\ \text{Hz}$$

With only three lines of buffering, that drift cannot be absorbed. The CPU and PPU are held at the start of each frame until the HDMI side signals it has caught up.

**Audio.** MiSTer's SPC700 and S-DSP produce 16-bit stereo PCM. A first-order delta-sigma modulator turns each channel into a 1-bit stream: an accumulator adds the sample every clock and the carry is the output.

**Controller.** A real SNES pad on Pmod A is polled 60 times a second. The top level then presents that state to the S-CPU as a serial controller, with three board buttons as backup for B, Y and Start.

---

## 7. Design tradeoffs and limitations

**Block RAM is the tightest resource.** WRAM (128 KB), VRAM (64 KB), audio RAM (64 KB) and SRAM (8 KB) total 264 KB, out of about 300 KB usable at byte width. This pushes the cache and line buffers into LUTs.

**LUTs limit the cache.** We reduced the cache from 1024 to 512 lines to make room for DSP-1.

**Known limitations**

- Cache misses slow the CPU relative to real hardware.
- The cache is direct-mapped with no prefetch, so two hot addresses that share an index evict each other.
- `$4213` returns zero (section 3).
- Joypad 2 is not connected.

---

## Credits and license

The SNES cores (65C816, PPU, SMP, DSP, DSP-1) and the CPU design we translated come from [MiSTer's SNES core](https://github.com/MiSTer-devel/SNES_MiSTer), licensed under GPL-3.0. The VGA timing module is course-provided ECE 385 code. No game ROMs are included.
