#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
as --32 -o mbr.o mbr.S
ld -m elf_i386 -Ttext 0x7c00 --oformat binary -e _start -o mbr.bin mbr.o
as --32 -o vbr.o vbr.S
ld -m elf_i386 -Ttext 0x7e00 --oformat binary -e _start -o vbr.bin vbr.o
as --32 -o minidos2-fat16.o minidos2-fat16.S
ld -m elf_i386 -Ttext 0x8000 --oformat binary -e _start -o minidos2-fat16.bin minidos2-fat16.o
as --32 -o setup.o setup.S
ld -m elf_i386 -Ttext 0x100 --oformat binary -e _start -o SETUP.COM setup.o
python3 build_disk.py
python3 build_iso.py
python3 build_vhd.py
python3 verify_build.py
