.intel_syntax noprefix
.code16
.section .text
.global _start

# CoreDOS-native SETUP.COM
# Loaded by CoreDOS at 1000:0100. Uses BIOS keyboard/video only.
# Shared result block: physical 0000:0700..0720.
_start:
    push cs
    pop ds
    xor ax, ax
    mov es, ax
    push ds
    push es
    xor ax, ax
    mov ds, ax
    push cs
    pop es
    mov si, 0x0700
    mov di, OFFSET prompt_value
    mov cx, 31
    rep movsb
    pop es
    pop ds
    mov al, byte ptr es:[0x0720]
    mov byte ptr [attr_value], al

menu:
    mov si, OFFSET title
    call puts
    mov si, OFFSET menu_text
    call puts
    call getkey
    call putc
    call newline
    cmp al, '1'
    je change_prompt
    cmp al, '2'
    je change_fg
    cmp al, '3'
    je change_bg
    cmp al, '4'
    je show_settings
    cmp al, '5'
    je apply_exit
    cmp al, '0'
    je cancel_exit
    mov si, OFFSET invalid_text
    call puts
    jmp menu

change_prompt:
    mov si, OFFSET prompt_question
    call puts
    mov di, OFFSET input_buf
    mov cx, 30
    call read_line
    mov di, OFFSET prompt_value
    push es
    push ds
    pop es
    xor ax, ax
    mov cx, 31
    rep stosb
    pop es
    push es
    push ds
    pop es
    mov si, OFFSET input_buf
    mov di, OFFSET prompt_value
    xor cx, cx
copy_prompt:
    lodsb
    stosb
    test al, al
    jz prompt_copy_done
    inc cx
    cmp cx, 30
    jb copy_prompt
    mov byte ptr [di], 0
prompt_copy_done:
    pop es
prompt_changed:
    mov si, OFFSET updated_text
    call puts
    jmp menu

change_fg:
    mov si, OFFSET fg_question
    call puts
    call getkey
    call putc
    call newline
    call hex_value
    jc bad_color
    and al, 0x0f
    mov bl, al
    mov al, byte ptr [attr_value]
    and al, 0xf0
    or al, bl
    mov byte ptr [attr_value], al
    mov si, OFFSET updated_text
    call puts
    jmp menu

change_bg:
    mov si, OFFSET bg_question
    call puts
    call getkey
    call putc
    call newline
    sub al, '0'
    cmp al, 7
    ja bad_color
    shl al, 4
    mov bl, byte ptr [attr_value]
    and bl, 0x0f
    or al, bl
    mov byte ptr [attr_value], al
    mov si, OFFSET updated_text
    call puts
    jmp menu

bad_color:
    mov si, OFFSET color_error
    call puts
    jmp menu

show_settings:
    mov si, OFFSET settings_title
    call puts
    mov si, OFFSET prompt_label
    call puts
    mov si, OFFSET prompt_value
    call puts
    call newline
    mov si, OFFSET fg_label
    call puts
    mov al, byte ptr [attr_value]
    and al, 0x0f
    call print_hex_digit
    call newline
    mov si, OFFSET bg_label
    call puts
    mov al, byte ptr [attr_value]
    shr al, 4
    and al, 0x0f
    call print_hex_digit
    call newline
    jmp menu

apply_exit:
    xor ax, ax
    mov es, ax
    mov si, OFFSET prompt_value
    mov di, 0x0700
    mov cx, 31
    rep movsb
    mov al, byte ptr [attr_value]
    mov byte ptr es:[0x0720], al
    mov si, OFFSET applied_text
    call puts
    retf

cancel_exit:
    mov si, OFFSET cancelled_text
    call puts
    retf

# Read a line into ES:DI? Caller passes DS:DI, CX maximum chars.
read_line:
    push es
    push ds
    pop es
    xor bx, bx
read_loop:
    xor ah, ah
    int 0x16
    cmp al, 13
    je read_done
    cmp al, 8
    je read_backspace
    cmp al, 32
    jb read_loop
    cmp bx, cx
    jae read_loop
    stosb
    inc bx
    call putc
    jmp read_loop
read_backspace:
    cmp bx, 0
    je read_loop
    dec di
    dec bx
    mov al, 8
    call putc
    mov al, ' '
    call putc
    mov al, 8
    call putc
    jmp read_loop
read_done:
    mov byte ptr [di], 0
    call newline
    pop es
    ret

hex_value:
    cmp al, '0'
    jb hex_bad
    cmp al, '9'
    jbe hex_num
    cmp al, 'A'
    jb hex_lower_check
    cmp al, 'F'
    jbe hex_alpha
hex_lower_check:
    cmp al, 'a'
    jb hex_bad
    cmp al, 'f'
    ja hex_bad
    sub al, 'a' - 10
    clc
    ret
hex_num:
    sub al, '0'
    clc
    ret
hex_alpha:
    sub al, 'A' - 10
    clc
    ret
hex_bad:
    stc
    ret

print_hex_digit:
    and al, 0x0f
    cmp al, 9
    jbe print_digit
    add al, 'A' - 10
    jmp putc
print_digit:
    add al, '0'
    jmp putc

getkey:
    xor ah, ah
    int 0x16
    ret

puts:
    lodsb
    test al, al
    jz puts_done
    call putc
    jmp puts
puts_done:
    ret

putc:
    push ax
    push bx
    mov ah, 0x0e
    xor bh, bh
    mov bl, 0x07
    int 0x10
    pop bx
    pop ax
    ret

newline:
    mov al, 13
    call putc
    mov al, 10
    call putc
    ret

title:             .asciz "CoreDOS Setup Utility 2.00\r\n"
menu_text:         .asciz "1. Change prompt\r\n2. Foreground color (0-F)\r\n3. Background color (0-7)\r\n4. Show settings\r\n5. Apply and exit\r\n0. Exit without applying\r\nChoice: "
prompt_question:   .asciz "New prompt (max 30 chars): "
fg_question:       .asciz "Foreground color (hex 0-F): "
bg_question:       .asciz "Background color (0-7): "
settings_title:    .asciz "\r\nCurrent settings\r\n"
prompt_label:      .asciz "Prompt: "
fg_label:          .asciz "Foreground: "
bg_label:          .asciz "Background: "
updated_text:      .asciz "Setting changed.\r\n"
applied_text:      .asciz "Settings applied to this session.\r\n"
cancelled_text:    .asciz "Changes discarded.\r\n"
invalid_text:      .asciz "Invalid menu choice.\r\n"
color_error:       .asciz "Invalid color value.\r\n"

prompt_value:      .space 31
attr_value:        .byte 0x07
input_buf:         .space 31
