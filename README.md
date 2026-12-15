# c64-chameleon64

The MiST C64 core (mist-devel/c64, itself derived from the MiSTer C64 core and Peter Wendrich's FPGA-64)
ported to the **Turbo Chameleon 64 V1** (Cyclone III EP3C25) with [DeMiSTify](https://github.com/robinsonb5/DeMiSTify),
plus Ultimate 64-style extras. A **V2** build (Cyclone 10 LP) is included as a beta: it has not been tested on V2
hardware yet, and reports are welcome.

## Features added for the Chameleon

- **Chameleon V1 board support** via DeMiSTify (832 controller CPU, OSD, SD card), standalone with the
  joystick adapter/docking station, or on a real C64's cartridge port using its keyboard and joysticks.
- **Chameleon V2 board support (beta, untested on hardware)** in `chameleon64v2/`: the V1 top-level with
  pwsoft's V2 I/O blocks (`chameleon2_io`, `chameleon2_io_ps2iec`, `chameleon2_io_shiftreg`) in place of the
  V1 CPLD mux, a 50 to 27 MHz PLL and non-inverted sync, as in the CP/M core's V2 build.
- **1541 DOS ROM in SDRAM** (frees 16 M9K blocks), with dedicated SDRAM slots and a sector splitter for the
  DeMiSTify SD protocol.
- **Turbo 2x** (System menu): `Off` / `Software ($D030/31)` / `On`.
  - extra CPU cycle in the free CPU4-7 SDRAM slot (whole screen, not just the border)
  - I/O accesses (VIC-II, SID, CIAs, colour RAM, cartridge I/O) always get a full 1 MHz cycle
  - 1 MHz while the drive motor runs and on serial-bus activity (fastloaders stay exact)
  - C128 `$D030` bit and U64-style `$D031` register in Software mode
- **Ultimate UCI** (`$DF1C-$DF1F`, System menu) with ID `$C9`; local palette commands (target `$F0`).
- **UCI DOS** (target `$01`) served by the 832 firmware from the SD card: IDENTIFY, OPEN/CLOSE (read only),
  READ_DATA, FILE_INFO, CHANGE_DIR, GET_PATH, OPEN_DIR/READ_DIR and LOAD_REU. The virtual root holds
  `/SD`, `/Usb0` (both the SD card) and `/Flash` (the SD folder `Flash`), so software written for the
  Ultimate finds its usual paths. LOAD_REU streams through a 512-byte FIFO that the firmware paces, so
  loads stay intact while a program keeps the REU busy (Dragon's Lair FMV plays all scenes).
- **SID wave tables compressed** (deduplicated 16-byte blocks + index ROM, bit-exact) to free block RAM
  for the larger firmware.
- **Palette RAM** with a custom slot and **.vpl** (VICE palette) loading from the menu.
- **Freezer cartridges**: Action Replay, Super Snapshot V5, Final Cartridge III, Retro Replay, Epyx FastLoad
  (fixes: cartridge SDRAM requests limited to C64 slots, Ultimax write protection from upstream MiSTer,
  SID bus-latch decay so `$D600` reads `$00` on a C64).
- **Empty drive** behaves like a real 1541 (no SYNC) - `74, DRIVE NOT READY`.
- **CIA interrupt timing** passes VICE `dd0dtest` in both CIA modes - see below.
- **CPU writes to `$00`/`$01`** go to the 6510's port, and RAM at `$0000`/`$0001` gets the VIC-II's phi1 byte
  as on a real C64, where the 6510 leaves the data bus floating for these writes (since v0.2.2, issue #1).
- **USB disk** (since v0.4.0): a PC can put a D64 or G64 image into the internal 1541 over USB, with no
  SD card involved, and save the changed image back. [ChamGUI](https://github.com/omnicron-c64/open-source-chameleon-tools) has a disk row for it (Mount, Eject,
  Save, `LOAD"$"`, read-only); `chaco.py disk mount|eject|status|save` does the same from the command line.
  The image stays mounted across resets and cartridge changes; a mount from the OSD takes the drive back.
- **G64 images behave like a real disk** (since v0.4.0): each track turns at its own length and bit
  density, and the drive's read clock restarts on every flux transition, as the 1541's own read
  electronics do; long runs of zero bits read back as random weak bits. Tested with copy-protected
  originals: Defender of the Crown (V-MAX, both sides) and a half-track protected KryoFlux dump load and
  run, and Edge of Disgrace notices its disk swap over USB. Written G64 data goes back into the track at
  the drive's own rate.
- **Disk writes** no longer depend on how many sync bytes the drive ROM writes before a block (since v0.4.0).
  Formatting (`HEADER`/`N:`) still does not work: the drive model cannot write whole tracks.
- **Buttons**: left = menu, middle = cartridge freeze, right = C64 reset (keeps settings and mounted disk),
  middle + right held = back to the Chameleon menu (slot 0).
- **USB debugging** with `chacocmd` while the core runs (pwsoft `chameleon_usb.vhd`):
  - `--addr 0x0000 --len N --dumpmem|--readmem|--writemem` - C64 RAM
  - `--addr 0x40000000 --len 0x100 --dumpmem` - debug window: byte 2 = CPU `$01`, 3 = cart/EXROM/GAME,
    4-5 = turbo cycles per frame, 6 = IEC hold/turbo state, other even/odd pairs = live CPU address samples
  - write `0x40000010`: turbo override (0 menu, 1 off, 2 on, 3 software)
  - `$80-$9F` (ChamGUI uses `$880`): USB monitor - breakpoints, read/write watches, break/run/step,
    registers; `$A0-$AF` (`$8A0`): USB download port - cartridges, PRG and REU images through the
    core's own loader, detach, and the cartridge bank in use; file bytes at `$1000-$1FFF`.
    `$B0-$BF`: USB disk - mount, eject, state and the last block served; the image itself is in SDRAM
    at `0x800000` (1 MB). Don't read C64 memory over USB while a fast loader runs: the reads can upset
    its timing.
    [ChamGUI](https://github.com/omnicron-c64/open-source-chameleon-tools) uses both; the registers
    are in its README.
  - **flash only after `chacocmd --start 0`**, with the SD card removed

## CIA accuracy: dd0dtest passes

The CIA model this core inherits from MiST/MiSTer (`rtl/mos6526.v`) has long carried the note
"passes all CIA tests from VICE, except dd0dtest". Wilfred Bos's
[dd0dtest](https://github.com/libsidplayfp/VICE-testprogs/tree/master/CIA/dd0dtest) checks, cycle by
cycle, what `$DD0D` (the interrupt control register) returns and when the NMI fires while instructions
read and write it - including read-modify-write instructions such as `INC $DD0D,X`.

As of v0.2.1 it **passes completely in both CIA modes** on a Chameleon V1 (verified on hardware):

| Mode | Fixed cases | Change |
|------|-------------|--------|
| New (8521) | `$17`, `$18`, `$19` | A `$DD0D` read keeps its clear active through the next cycle: an interrupt arriving then sets ICR bit 7 but asserts /IRQ one cycle later (never, if a further read acknowledges it). ICR bit 7 is its own latch, and flags cleared by a read stay visible on the next read. |
| Old (6526) | `$11` | When `$DD0D` is written in two consecutive cycles (read-modify-write), the second write changes the interrupt mask immediately, before the CPU samples the interrupt line. |

Each change is gated to its own CIA mode. The behaviour follows Dag Lem's
[reDIP-CIA](https://github.com/daglem/reDIP-CIA) (`cia_interrupt.sv`); every case was compared with
reDIP in bus-level simulation (Icarus Verilog against reDIP's Verilator model) and then run on hardware,
where a CPU cycle trace captured over USB showed the failing cycles. The fixes are plain RTL in
`rtl/mos6526.v`, so they should carry over to other cores that use this CIA model.

## Building

Requires Quartus II 13.1 (Cyclone III, V1), Quartus Prime 18.1 Lite (Cyclone 10 LP, V2) and the DeMiSTify
toolchain (vbcc / EightThirtyTwo).

```
git clone https://github.com/robinsonb5/DeMiSTify.git ../DeMiSTify
cd ../DeMiSTify && git checkout 4a073448b16446d642b887b9276852259f5efddf && git submodule update --init --recursive
git apply ../c64-chameleon64/patches/demistify-chameleon-c64.patch
cd ../c64-chameleon64 && ln -s ../DeMiSTify DeMiSTify
git submodule update --init --recursive
git -C rtl/mist/mist-modules apply ../../../patches/mist-modules-uci.patch
make BOARDS=chameleon64 firmware init compile
make BOARDS=chameleon64v2 BOARD=chameleon64v2 init compile   # V2 (beta)
```

Output: `chameleon64/output_files/c64_chameleon64.rbf` (V1) or
`chameleon64v2/output_files/c64_chameleon64v2.rbf` (V2) - flash with
`chacocmd --flashrbf <slot> <file>.rbf`. The SD card needs `C64.ROM` (32 KB: BASIC + KERNAL + 1541 DOS).

## C64.ROM

No ROMs are included. Use the [Chameleon ROM Tool](https://github.com/omnicron-c64/chameleon-romtool) (Windows `.exe`; on Linux `sh build_linux.sh`) to make it:

1. Pick **C64.ROM**, then **Commodore** or **JiffyDOS**.
2. **Download stock ROMs** fetches the Commodore ROMs from zimmers.net. For JiffyDOS, buy the ROM
   images from go4retro (**Buy JiffyDOS...** lists which ones), then **Import ROM files...**.
   Every image is checked against known-good checksums.
3. **Build set...** and save it to the root of the SD card as `C64.ROM`.

You can keep more sets next to it, such as `C64JD.ROM` for JiffyDOS (up to 8 letters,
then `.ROM`). Load one with **F3** ("Load C64/1541 ROM"); the core restarts with it. To make it the
default, rename it to `C64.ROM`.

| Offset | Size | Contents |
|---|---|---|
| `$00000` | 8 KB | C64 BASIC 901226-01 |
| `$02000` | 8 KB | C64 KERNAL (901227-03, or JiffyDOS) |
| `$04000` | 16 KB | 1541 DOS, `$C000-$FFFF` (251968-03, or JiffyDOS) |

## License

GPL, as the original C64 core and DeMiSTify. `chameleon64/chameleon_usb.vhd` is LGPL (Peter Wendrich, fpga_examples).
