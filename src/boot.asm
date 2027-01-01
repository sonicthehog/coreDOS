; CoreDOS BIOS boot sector
; (c) sonicthehog
; All rights reserved.

[BITS 16]
[ORG 0x7C00]

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    mov si, banner
    call print_string

    mov si, message
    call print_string

halt:
    cli
    hlt
    jmp halt

print_string:
.next:
    lodsb
    test al, al
    jz .done
    mov ah, 0x0E
    mov bh, 0
    int 0x10
    jmp .next
.done:
    ret

banner db 'CoreDOS', 13, 10, 0
message db 'BIOS boot sector started successfully.', 13, 10
        db 'Kernel development is the next step.', 13, 10, 0

times 510-($-$$) db 0
dw 0xAA55
