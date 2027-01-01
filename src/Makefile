NASM ?= nasm

.PHONY: all clean
all: coredos.img

coredos.img: boot.asm
	$(NASM) -f bin boot.asm -o coredos.img

clean:
	rm -f coredos.img
