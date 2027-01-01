# CoreDOS source

A small starting point for the CoreDOS BIOS/MBR operating-system project.

## Contents

- `boot.asm` — a 16-bit BIOS boot sector that prints a startup message and halts.
- `Makefile` — builds the boot-sector image with NASM.

## Build

Install NASM, then run:

```sh
make
```

Or build directly:

```sh
nasm -f bin boot.asm -o coredos.img
```

The output is a 512-byte boot-sector image. It is only a boot-sector
prototype, not a complete operating system. It does not yet include a
kernel, disk/filesystem drivers, installation logic, or a command shell.

## Test safely

Use an emulator such as QEMU with a disposable virtual machine. Do not
write this image to a real disk or USB drive: it is a boot-sector prototype
and is not an installer.

(c) sonicthehog  
All rights reserved.
