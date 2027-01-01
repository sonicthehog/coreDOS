.intel_syntax noprefix
.code16
.section .text
.global _start

# FAT16 BIOS Parameter Block (superfloppy-style volume boot record).
    .byte 0xeb, 0x3c, 0x90
    .ascii "COREDOS "
    .word 512                 # bytes per sector
    .byte 32                  # sectors per cluster (16 KiB clusters)
    .word 56                  # reserved sectors (boot + shell + SETUP)
    .byte 2                   # FAT copies
    .word 512                 # root directory entries
    .word 0                   # total sectors (use 32-bit field)
    .byte 0xf8                # media descriptor
    .word 143                 # sectors per FAT
    .word 63                  # sectors per track
    .word 255                 # heads
hidden_sectors: .long 2048
    .long 1169827             # total sectors in partition (600 MB disk - 1 MiB offset)
    .byte 0x80                # BIOS drive number
    .byte 0
    .byte 0x29                # extended boot signature
    .long 0x20261224          # volume serial
    .ascii "COREDOS    "
    .ascii "FAT16   "

.org 62
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7c00
    sti
    mov byte ptr [boot_drive], dl
    mov ax, 0x0003
    int 0x10
    mov si, OFFSET boot_msg
    call puts

    mov bx, 0
    mov byte ptr [spin_count], 5
spin_loop:
    mov si, OFFSET spinner
    add si, bx
    lodsb
    call putc
    mov ah, 0
    int 0x1a
    add dx, 18
    mov word ptr [tick_target], dx
wait_tick:
    mov ah, 0
    int 0x1a
    cmp dx, word ptr [tick_target]
    jne wait_tick
    mov al, 8
    call putc
    inc bx
    and bx, 3
    dec byte ptr [spin_count]
    jnz spin_loop

    mov si, OFFSET boot_prompt
    call puts
    xor ah, ah
    int 0x16

    # Read 48 sectors following the FAT16 VBR into 0000:8000.
    mov eax, dword ptr [hidden_sectors]
    add eax, 1
    mov dword ptr [dap+8], eax
    mov word ptr [dap+2], 48
    mov word ptr [dap+4], 0x8000
    mov word ptr [dap+6], 0
    mov si, OFFSET dap
    mov dl, byte ptr [boot_drive]
    mov ah, 0x42
    int 0x13
    jc disk_error
    mov dl, byte ptr [boot_drive]
    ljmp 0x0000:0x8000

disk_error:
    mov si, OFFSET error_msg
    call puts
halt:
    cli
    hlt
    jmp halt

puts:
    lodsb
    test al, al
    jz puts_done
    call putc
    jmp puts
puts_done:
    ret
putc:
    push bx
    push si
    mov ah, 0x0e
    mov bx, 0x0007
    int 0x10
    pop si
    pop bx
    ret

boot_drive: .byte 0
spin_count: .byte 0
tick_target: .word 0
boot_msg: .asciz "CoreDOS booting "
spinner: .ascii "|/-\\"
boot_prompt: .asciz "\r\nPress any key to boot...\r\n"
error_msg: .asciz "Boot read error. Check the FAT16 disk.\r\n"
dap:
    .byte 0x10, 0
    .word 48
    .word 0x8000
    .word 0
    .long 0
    .long 0
.org 510
.word 0xaa55
