# CoreDOS v2.10 — 600 MB FAT16 edition

This build keeps the CoreDOS BIOS boot sequence and grows its hard-disk image
from 64 MiB to exactly 600,000,000 bytes (600 MB decimal). The VHD and raw IMG
are writable virtual hard disks; the ISO contains the same raw disk as an El
Torito hard-disk-emulation boot image.

## Build

On Linux with GNU binutils and Python 3:

```sh
./build_all.sh
```

The build writes these files into `/mnt/data` (the parent of this source tree):

- `CoreDOS-v2-600MB-FAT16-MOUSE.img` — raw 600 MB disk image.
- `CoreDOS-v2-600MB-FAT16-MOUSE.iso` — bootable ISO containing the 600 MB disk image.
- `CoreDOS-v2-600MB-FAT16-MOUSE.vhd` — fixed VHD for VirtualBox.

## Disk layout

- Total image: 600,000,000 bytes (600 MB decimal; 1,171,875 sectors).
- Partition start: LBA 2048 (1 MiB alignment).
- FAT16 partition: 1,169,827 sectors (598,951,424 bytes, about 598.95 MB).
- MBR partition type: `0x06` (FAT16).
- Bytes/sector: 512.
- Sectors/cluster: 32 (16 KiB clusters).
- Reserved sectors: 56.
- FAT copies: 2.
- Sectors/FAT: 143.
- Root entries: 512.
- Computed data clusters: 36,545 (within FAT16's valid cluster-count range).

The 16 KiB cluster size keeps the 600 MB volume within the FAT16 cluster-count
(c)sonicthehog

limit. `WORK.TXT` is preallocated and follows clusters 2→3→4→5; the workspace
size limit remains 4,095 bytes. The increase in disk capacity does not increase
the workspace limit.

## Boot and shell

- The VBR displays the `| / - \\` animation for about five seconds.
- It then displays `Press any key to boot...`.
- `Welcome to CoreDOS!` uses the typewriter effect and plays a short PC-speaker beep for each visible character. Carriage returns/newlines are silent.
- The `~ #` command prompt is printed immediately after filesystem initialization and the welcome/status messages. Startup explicitly jumps into the shell loop so the prompt is displayed and keyboard input is accepted.
- The shell reads 48 sectors from the reserved FAT16 area, so its code must
  remain within 24 KiB.

## Mouse pointer

The shell now has a polled-from-IRQ PS/2 mouse driver. It draws a high-contrast
CP437 pointer over the 80x25 text screen, restores the character under it, and
continues to track the mouse while waiting for keyboard input. This is a text
console pointer, not a graphical desktop or window manager. The VM must expose
a PS/2 mouse; in VirtualBox select Settings -> System -> Motherboard ->
Pointing Device -> PS/2 Mouse. If no device is detected, CoreDOS prints a
warning and continues to boot without a pointer.

## Filesystem and autosave scope

The build includes a FAT16 volume with two FAT copies and a root directory.
`DIR`, `FILES`, `TYPE`, `VOL`, and basic `CHKDSK` use FAT16 metadata. The
`WORK`/`APPEND`/`SAVE` workspace commands use the preallocated `WORK.TXT` file;
the autosave timer attempts to save dirty workspace data about every two
minutes, and `REBOOT`/`HALT` attempt a save before leaving the shell.

This does **not** mean general-purpose FAT16 writes are complete. Arbitrary
file creation, deletion, copying, renaming, formatting, and subdirectory writes
are not implemented. Some registered commands remain informational or
placeholders. Static validation cannot prove runtime boot or disk-write
behavior; test in a disposable VirtualBox VM before relying on saved data.


## Low-memory protection

At startup, CoreDOS checks extended memory using BIOS INT 15h E801 and falls
back to INT 15h AH=88h. If the reported amount is below 15,360 KiB above the
first MiB (the threshold corresponding to less than 16 MiB total RAM), it
stops before mouse, filesystem, or shell initialization. The text-mode screen
alternates between white-on-blue and blue-on-light-gray while the warning is
typed slowly, one character at a time, using the same typewriter beep as the
welcome message. The panic screen continues flashing until reset. If neither
BIOS query is supported, CoreDOS continues rather than assuming low memory.

The low-memory panic prints the binary message first and then the English translation, both with the slow typewriter effect and beep. The low-memory path is statically verified; no live BIOS/VirtualBox boot test was available during this build.


## Low-memory panic text (displayed literally)

```text
01011001 01101111 01110101 01110010 00100000 01110000 01100011 00100000 01100100 01101111 01100101 01110011 00100000 01101110 01101111 01110100 00100000 01101000 01100001 01110110 01100101 00100000 01100101 01101110 01101111 01110101 01100111 01101000 00100000 01110010 01100001 01101101 00100000 01111001 01101111 01110101 00100000 01101110 01100101 01100101 01100100 00100000 00110001 00110110 00100000 01001101 01000010 00100000 01101111 01110010 00100000 01110101 01110000 00100000 01110100 01101111 00100000 01110010 01110101 01101110 00100000 01001101 01001001 01001110 01001001 00100000 01000100 01001111 01010011
```


## RAM limits

CoreDOS accepts a detected RAM range of 16 MiB through 64 MiB inclusive; 32 MiB is recommended. Below 16 MiB, the existing blue/white panic shows the binary warning followed by its English translation. Above 64 MiB, the blue/white panic types the configured upper-limit message beginning `0000x1000` and ending in the zero string. BIOS E801 is used first; the E820 map is used to detect usable RAM beyond 64 MiB when E801 is unavailable. If neither upper-memory query is supported, the upper limit cannot be confirmed and the boot continues rather than falsely rejecting the machine.

The ISO uses legacy BIOS El Torito hard-disk emulation. It is not UEFI bootable. It boots its embedded disk image; it does not automatically install to a separate physical or virtual disk. Static checks are not a substitute for live BIOS/VirtualBox boot and disk-write testing.
