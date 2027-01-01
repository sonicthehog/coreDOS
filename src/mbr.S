.intel_syntax noprefix
.code16
.section .text
.global _start
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7c00
    sti
    mov byte ptr [boot_drive], dl

    # Find the FAT16 partition (type 0x06) in the MBR table.
    mov si, 0x7dbe
    mov cx, 4
find_partition:
    cmp byte ptr [si+4], 0x06
    je partition_found
    add si, 16
    loop find_partition
    mov si, OFFSET no_partition
    call puts
    int 0x18

partition_found:
    mov eax, dword ptr [si+8]
    mov dword ptr [dap+8], eax
    mov si, OFFSET dap
    mov dl, byte ptr [boot_drive]
    mov ah, 0x42
    int 0x13
    jc read_error
    mov dl, byte ptr [boot_drive]
    ljmp 0x0000:0x7e00

read_error:
    mov si, OFFSET read_error_msg
    call puts
    int 0x18

puts:
    lodsb
    test al, al
    jz puts_done
    mov ah, 0x0e
    mov bx, 0x0007
    int 0x10
    jmp puts
puts_done:
    ret

boot_drive: .byte 0
dap:
    .byte 0x10, 0
    .word 1
    .word 0x7e00
    .word 0
    .long 0
    .long 0
no_partition: .asciz "CoreDOS: FAT16 partition not found.\r\n"
read_error_msg: .asciz "CoreDOS: disk read error.\r\n"
