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
    # CoreDOS accepts 16..64 MiB RAM. Reject below 16 MiB and above 64 MiB.
    # BIOS E801 is preferred; AH=88 and E820 are compatibility fallbacks.
    call check_ram_limits
    cmp al, 1
    je low_ram_panic
    cmp al, 2
    je high_ram_panic
    mov ax, 0x0003
    int 0x10
    call mouse_init
    mov si, OFFSET welcome_text
    call typewriter_puts
    cmp byte ptr [mouse_enabled], 1
    jne mouse_status_missing
    mov si, OFFSET mouse_status_ok
    call puts
    jmp mouse_status_done
mouse_status_missing:
    mov si, OFFSET mouse_status_missing_text
    call puts
mouse_status_done:
    call fs_init
    call autosave_init
    # Startup previously fell through into the RAM-check routine here.
    # Enter the shell explicitly so the ~ # prompt is drawn and input begins.
    jmp main_loop

# Return AL=0 when RAM is acceptable/unknown, AL=1 below 16 MiB,
# or AL=2 above 64 MiB. BIOS E801 returns AX/CX in KiB from 1..16 MiB
# and BX/DX in 64 KiB blocks above 16 MiB. 48 MiB / 64 KiB = 768 blocks.
check_ram_limits:
    mov ax, 0xe801
    int 0x15
    jc check_ram_ah88
    test cx, cx
    jnz check_ram_use_cx
    test ax, ax
    jz check_ram_ah88
    jmp check_ram_low_compare
check_ram_use_cx:
    mov ax, cx
check_ram_low_compare:
    cmp ax, 15360
    jb check_ram_return_low
    # Prefer BX for extended blocks, falling back to DX when BX is zero.
    mov ax, bx
    test ax, ax
    jnz check_ram_high_compare
    mov ax, dx
check_ram_high_compare:
    cmp ax, 768
    ja check_ram_return_high
    xor al, al
    ret
check_ram_ah88:
    mov ah, 0x88
    int 0x15
    jc check_ram_e820
    cmp ax, 15360
    jb check_ram_return_low
    # AH=88 cannot reliably report RAM above 64 MiB. Ask E820 if available.
    call check_ram_e820_high
    jc check_ram_return_high
    xor al, al
    ret
check_ram_e820:
    # Unknown BIOS memory-query result: use E820 for the upper limit when possible.
    call check_ram_e820_high
    jc check_ram_return_high
    xor al, al
    ret
check_ram_return_low:
    mov al, 1
    ret
check_ram_return_high:
    mov al, 2
    ret

# Scan the BIOS E820 map for usable RAM whose end address is > 64 MiB.
# CF is set only when a type-1 usable range extends above 0x04000000.
check_ram_e820_high:
    push eax
    push ebx
    push ecx
    push edx
    push di
    push es
    xor ebx, ebx
    xor ax, ax
    mov es, ax
check_ram_e820_next:
    mov eax, 0xe820
    mov edx, 0x534d4150
    mov ecx, 24
    mov di, OFFSET e820_buffer
    int 0x15
    jc check_ram_e820_no_high
    cmp eax, 0x534d4150
    jne check_ram_e820_no_high
    cmp ecx, 20
    jb check_ram_e820_continue
    cmp dword ptr [e820_buffer+16], 1
    jne check_ram_e820_continue
    # Compute base + length as a 64-bit end address.
    mov eax, dword ptr [e820_buffer+0]
    mov edx, dword ptr [e820_buffer+8]
    add eax, edx
    mov edx, dword ptr [e820_buffer+4]
    adc edx, dword ptr [e820_buffer+12]
    test edx, edx
    jnz check_ram_e820_found_high
    cmp eax, 0x04000000
    ja check_ram_e820_found_high
check_ram_e820_continue:
    test ebx, ebx
    jnz check_ram_e820_next
check_ram_e820_no_high:
    clc
    jmp check_ram_e820_exit
check_ram_e820_found_high:
    stc
check_ram_e820_exit:
    pop es
    pop di
    pop edx
    pop ecx
    pop ebx
    pop eax
    ret

low_ram_panic:
    mov ax, 0x0003
    int 0x10
    mov byte ptr [panic_mode], 1
    mov byte ptr [panic_flash_count], 0
    mov byte ptr [panic_phase], 1
    call panic_flash          # Start with white text on a blue screen.
    mov si, OFFSET low_ram_text
    call typewriter_puts      # Show the exact binary warning first.
    mov si, OFFSET low_ram_english_text
    call typewriter_puts      # Keep the English translation as requested.
low_ram_hold:
    # Keep alternating blue/white after the message so the failure is obvious.
    mov ah, 0
    int 0x1a
    mov bx, dx
    add bx, 8                 # About 0.44 seconds.
low_ram_flash_wait:
    mov ah, 0
    int 0x1a
    cmp dx, bx
    jne low_ram_flash_wait
    call panic_flash
    jmp low_ram_hold

high_ram_panic:
    mov ax, 0x0003
    int 0x10
    mov byte ptr [panic_mode], 1
    mov byte ptr [panic_flash_count], 0
    mov byte ptr [panic_phase], 1
    call panic_flash
    mov si, OFFSET high_ram_text
    call typewriter_puts
high_ram_hold:
    mov ah, 0
    int 0x1a
    mov bx, dx
    add bx, 8
high_ram_flash_wait:
    mov ah, 0
    int 0x1a
    cmp dx, bx
    jne high_ram_flash_wait
    call panic_flash
    jmp high_ram_hold

main_loop:
    mov si, OFFSET prompt_buf
    call puts_fast
    mov di, OFFSET cmd_buf
    mov cx, 120
read_line:
    call mouse_poll
    mov ah, 1
    int 0x16
    jz read_line_idle
    xor ah, ah
    int 0x16
    cmp al, 13
    je line_done
    cmp al, 8
    je backspace
    cmp al, 0
    je read_line
    cmp al, 32
    jb read_line
    cmp cx, 0
    je read_line
    stosb
    dec cx
    call putc
    jmp read_line
read_line_idle:
    call autosave_tick
    hlt                         # Sleep until the BIOS timer or keyboard IRQ.
    jmp read_line
backspace:
    cmp di, OFFSET cmd_buf
    je read_line
    dec di
    inc cx
    mov al, 8
    call putc
    mov al, ' '
    call putc
    mov al, 8
    call putc
    jmp read_line
line_done:
    mov byte ptr [di], 0
    call newline
    call autosave_tick
    mov si, OFFSET cmd_buf
    call skip_spaces
    cmp byte ptr [si], 0
    je main_loop
    mov di, si
parse_token:
    mov al, byte ptr [di]
    cmp al, 0
    je token_end
    cmp al, ' '
    je token_end
    cmp al, 'a'
    jb token_next
    cmp al, 'z'
    ja token_next
    sub byte ptr [di], 32
token_next:
    inc di
    jmp parse_token
token_end:
    cmp byte ptr [di], 0
    je no_args
    mov byte ptr [di], 0
    inc di
    mov si, di
    call skip_spaces
    mov word ptr [arg_ptr], si
    jmp lookup_command
no_args:
    mov word ptr [arg_ptr], di
lookup_command:
    mov bx, OFFSET command_table
lookup_next:
    mov si, word ptr [bx]
    cmp si, 0
    je bad_command
    mov di, OFFSET cmd_buf
    call strcmp
    jnc found_command
    add bx, 3
    jmp lookup_next
found_command:
    call mouse_restore
    mov al, byte ptr [bx+2]
    call dispatch
    call mouse_draw
    jmp main_loop
bad_command:
    mov si, OFFSET bad_cmd_msg
    call puts
    jmp main_loop


# ------------------------ command dispatcher ------------------------
dispatch:
    xor ah, ah
    dec ax
    shl ax, 1
    mov bx, ax
    jmp word ptr [handler_table+bx]

cmd_help:
    mov si, word ptr [arg_ptr]
    call skip_spaces
    cmp byte ptr [si], 0
    je help_show_overview
    mov word ptr [help_arg], si
help_upper_loop:
    mov al, byte ptr [si]
    test al, al
    jz help_lookup_start
    cmp al, 'a'
    jb help_upper_next
    cmp al, 'z'
    ja help_upper_next
    sub byte ptr [si], 32
help_upper_next:
    inc si
    jmp help_upper_loop
help_lookup_start:
    mov bx, OFFSET help_detail_table
help_lookup_loop:
    mov si, word ptr [bx]
    cmp si, 0
    je help_unknown
    mov di, word ptr [help_arg]
    call strcmp
    jnc help_found
    add bx, 4
    jmp help_lookup_loop
help_found:
    mov si, word ptr [bx+2]
    call puts
    ret
help_unknown:
    mov si, OFFSET help_not_found_prefix
    call puts
    mov si, word ptr [help_arg]
    call puts
    mov si, OFFSET help_not_found_suffix
    call puts
    ret
help_show_overview:
    mov si, OFFSET help_page1
    call puts
    call help_next_page
    jc help_overview_done
    mov si, OFFSET help_page2
    call puts
    call help_next_page
    jc help_overview_done
    mov si, OFFSET help_page3
    call puts
    mov si, OFFSET help_return_prompt
    call puts
    call get_key
help_overview_done:
    ret

# Wait between help pages. Q or q exits; any other key clears the screen.
# Carry is set when the user chooses to quit.
help_next_page:
    mov si, OFFSET help_more_prompt
    call puts
    call get_key
    cmp al, 'q'
    je help_next_quit
    cmp al, 'Q'
    je help_next_quit
    mov ah, 0x06
    mov al, 0
    mov bh, byte ptr [text_attr]
    xor cx, cx
    mov dx, 0x184f
    int 0x10
    mov ah, 0x02
    xor bx, bx
    xor dx, dx
    int 0x10
    clc
    ret
help_next_quit:
    stc
    ret
cmd_ver:
    mov si, OFFSET version_text
    call puts
    ret
cmd_cls:
    mov ah, 0x06
    mov al, 0
    mov bh, byte ptr [text_attr]
    xor cx, cx
    mov dx, 0x184f
    int 0x10
    mov ah, 0x02
    xor bx, bx
    xor dx, dx
    int 0x10
    ret
cmd_echo:
    mov si, word ptr [arg_ptr]
    call puts
    call newline
    ret
cmd_prompt:
    mov si, word ptr [arg_ptr]
    cmp byte ptr [si], 0
    je prompt_show
    mov di, OFFSET prompt_buf
    mov cx, 30
prompt_copy:
    lodsb
    stosb
    cmp al, 0
    je prompt_done
    loop prompt_copy
    mov byte ptr [di], 0
prompt_done:
    ret
prompt_show:
    mov si, OFFSET prompt_info
    call puts
    mov si, OFFSET prompt_buf
    call puts
    call newline
    ret
cmd_pause:
    mov si, OFFSET pause_text
    call puts
    call get_key
    ret
cmd_wait:
    mov si, OFFSET wait_text
    call puts
    mov ah, 0
    int 0x1a
    mov ax, dx
    add ax, 18
    mov word ptr [wait_target], ax
wait_loop:
    mov ah, 0
    int 0x1a
    cmp dx, word ptr [wait_target]
    jne wait_loop
    mov si, OFFSET done_text
    call puts
    ret
cmd_reboot:
    call fs_save_work
    jc reboot_save_failed
    int 0x19
    ret
reboot_save_failed:
    mov si, OFFSET autosave_error_text
    call puts
    ret
cmd_halt:
    call fs_save_work
    jc reboot_save_failed
    mov si, OFFSET halt_text
    call puts
halt_loop:
    cli
    hlt
    jmp halt_loop
cmd_mode:
    mov ax, 3
    int 0x10
    mov si, OFFSET mode_text
    call puts
    ret
cmd_beep:
    # Program PIT channel 2 for an approximately 1 kHz tone. Keep the
    # speaker enabled for one BIOS clock tick (~55 ms); the previous
    # tight-loop delay was too short to be reliably audible in a VM.
    push ax
    push bx
    push dx
    in al, 0x61
    mov byte ptr [speaker_saved_port61], al
    mov al, 0xb6
    out 0x43, al
    mov ax, 1193
    out 0x42, al
    mov al, ah
    out 0x42, al
    in al, 0x61
    or al, 3
    out 0x61, al
    mov ah, 0
    int 0x1a
    mov bx, dx
beep_wait_tick:
    mov ah, 0
    int 0x1a
    cmp dx, bx
    je beep_wait_tick
    mov al, byte ptr [speaker_saved_port61]
    out 0x61, al
    pop dx
    pop bx
    pop ax
    ret
cmd_date:
    mov ah, 4
    int 0x1a
    jc bios_error
    mov al, dl
    call print_bcd
    mov al, '-'
    call putc
    mov al, dh
    call print_bcd
    mov al, '-'
    call putc
    mov al, cl
    call print_bcd
    call newline
    ret
cmd_time:
    mov ah, 2
    int 0x1a
    jc bios_error
    mov al, ch
    call print_bcd
    mov al, ':'
    call putc
    mov al, cl
    call print_bcd
    mov al, ':'
    call putc
    mov al, dh
    call print_bcd
    call newline
    ret
cmd_ticks:
    mov ah, 0
    int 0x1a
    mov ax, cx
    call print_u16
    mov al, ':'
    call putc
    mov ax, dx
    call print_u16
    call newline
    ret
cmd_mem:
    int 0x12
    mov si, OFFSET mem_text
    call puts
    call print_u16
    mov si, OFFSET kb_text
    call puts
    ret
cmd_info:
    mov si, OFFSET info_text
    call puts
    ret
cmd_part:
    mov si, OFFSET part_text
    call puts
    ret
cmd_drives:
    mov si, OFFSET drives_text
    call puts
    mov dl, 0x80
    mov ah, 8
    int 0x13
    jc no_hdd
    mov si, OFFSET hdd_found_text
    call puts
    ret
no_hdd:
    mov si, OFFSET no_hdd_text
    call puts
    ret
cmd_bios:
    mov si, OFFSET bios_text
    call puts
    ret
cmd_video:
    mov ah, 0x0f
    int 0x10
    mov si, OFFSET video_text
    call puts
    xor ah, ah
    mov al, al
    call print_u16
    call newline
    ret
cmd_cpu:
    mov si, OFFSET cpu_text
    call puts
    ret
cmd_keyboard:
    mov si, OFFSET keyboard_text
    call puts
    ret

# Numeric commands: one or two unsigned decimal arguments.
cmd_add:
    call parse_two
    add ax, dx
    jmp print_result
cmd_sub:
    call parse_two
    sub ax, dx
    jmp print_result
cmd_mul:
    call parse_two
    mul dx
    jmp print_result
cmd_div:
    call parse_two
    cmp dx, 0
    je divide_zero
    xor dx, dx
    div word ptr [num2]
    jmp print_result
cmd_mod:
    call parse_two
    cmp dx, 0
    je divide_zero
    xor dx, dx
    div word ptr [num2]
    mov ax, dx
    jmp print_result
cmd_inc:
    mov si, word ptr [arg_ptr]
    call parse_u16
    inc ax
    jmp print_result
cmd_decnum:
    mov si, word ptr [arg_ptr]
    call parse_u16
    dec ax
    jmp print_result
cmd_neg:
    mov si, word ptr [arg_ptr]
    call parse_u16
    neg ax
    jmp print_result
cmd_abs:
    mov si, word ptr [arg_ptr]
    call parse_u16
    test ax, 0x8000
    jz print_result
    neg ax
    jmp print_result
cmd_square:
    mov si, word ptr [arg_ptr]
    call parse_u16
    mul ax
    jmp print_result
cmd_double:
    mov si, word ptr [arg_ptr]
    call parse_u16
    shl ax, 1
    jmp print_result
cmd_half:
    mov si, word ptr [arg_ptr]
    call parse_u16
    shr ax, 1
    jmp print_result
cmd_max:
    call parse_two
    cmp ax, dx
    jae print_result
    mov ax, dx
    jmp print_result
cmd_min:
    call parse_two
    cmp ax, dx
    jbe print_result
    mov ax, dx
    jmp print_result
cmd_avg:
    call parse_two
    add ax, dx
    shr ax, 1
    jmp print_result
cmd_and:
    call parse_two
    and ax, dx
    jmp print_result
cmd_or:
    call parse_two
    or ax, dx
    jmp print_result
cmd_xor:
    call parse_two
    xor ax, dx
    jmp print_result
cmd_not:
    mov si, word ptr [arg_ptr]
    call parse_u16
    not ax
    jmp print_result
cmd_shl:
    call parse_two
    and dx, 15
    mov cx, dx
    shl ax, cl
    jmp print_result
cmd_shr:
    call parse_two
    and dx, 15
    mov cx, dx
    shr ax, cl
    jmp print_result
cmd_hex:
    mov si, word ptr [arg_ptr]
    call parse_u16
    call print_hex
    call newline
    ret
cmd_dec:
    mov si, word ptr [arg_ptr]
    call parse_u16
    jmp print_result
cmd_bin:
    mov si, word ptr [arg_ptr]
    call parse_u16
    call print_bin
    call newline
    ret
cmd_oct:
    mov si, word ptr [arg_ptr]
    call parse_u16
    call print_oct
    call newline
    ret
cmd_random:
    mov ah, 0
    int 0x1a
    mov ax, dx
    xor dx, dx
    mov bx, 32767
    div bx
    mov ax, dx
    jmp print_result
cmd_root:
    mov si, word ptr [arg_ptr]
    call parse_u16
    mov bx, ax
    xor cx, cx
root_loop:
    inc cx
    mov ax, cx
    mul cx
    cmp dx, 0
    jne root_done
    cmp ax, bx
    ja root_done
    jmp root_loop
root_done:
    dec cx
    mov ax, cx
    jmp print_result

cmd_len:
cmd_count:
    mov si, word ptr [arg_ptr]
    xor cx, cx
len_loop:
    lodsb
    cmp al, 0
    je len_done
    inc cx
    jmp len_loop
len_done:
    mov ax, cx
    jmp print_result
cmd_upper:
    mov si, word ptr [arg_ptr]
upper_loop:
    lodsb
    cmp al, 0
    je string_done
    cmp al, 'a'
    jb upper_out
    cmp al, 'z'
    ja upper_out
    sub al, 32
upper_out:
    call putc
    jmp upper_loop
cmd_lower:
    mov si, word ptr [arg_ptr]
lower_loop:
    lodsb
    cmp al, 0
    je string_done
    cmp al, 'A'
    jb lower_out
    cmp al, 'Z'
    ja lower_out
    add al, 32
lower_out:
    call putc
    jmp lower_loop
cmd_reverse:
    mov si, word ptr [arg_ptr]
    mov di, OFFSET work_buf
reverse_copy:
    lodsb
    stosb
    cmp al, 0
    jne reverse_copy
    dec di
    mov si, OFFSET work_buf
reverse_print:
    cmp di, si
    jbe string_nl
    dec di
    mov al, byte ptr [di]
    call putc
    jmp reverse_print
cmd_rot13:
    mov si, word ptr [arg_ptr]
rot_loop:
    lodsb
    cmp al, 0
    je string_done
    cmp al, 'A'
    jb rot_out
    cmp al, 'Z'
    jbe rot_upper
    cmp al, 'a'
    jb rot_out
    cmp al, 'z'
    ja rot_out
    add al, 13
    cmp al, 'z'
    jbe rot_out
    sub al, 26
    jmp rot_out
rot_upper:
    add al, 13
    cmp al, 'Z'
    jbe rot_out
    sub al, 26
rot_out:
    call putc
    jmp rot_loop
cmd_first:
cmd_prefix:
    mov si, word ptr [arg_ptr]
    lodsb
    cmp al, 0
    je string_done
    call putc
    jmp string_nl
cmd_last:
cmd_suffix:
    mov si, word ptr [arg_ptr]
    mov byte ptr [last_char], 0
last_loop:
    lodsb
    cmp al, 0
    je last_done
    mov byte ptr [last_char], al
    jmp last_loop
last_done:
    mov al, byte ptr [last_char]
    cmp al, 0
    je string_done
    call putc
    jmp string_nl
cmd_repeat:
    mov si, word ptr [arg_ptr]
    call puts
    jmp string_nl
cmd_char:
    mov si, word ptr [arg_ptr]
    call parse_u16
    cmp ax, 255
    jbe char_ok
    mov ax, 63
char_ok:
    call putc
    jmp string_nl
cmd_space:
    mov si, word ptr [arg_ptr]
    call parse_u16
    cmp ax, 80
    jbe spaces_ok
    mov ax, 80
spaces_ok:
    mov cx, ax
space_loop:
    cmp cx, 0
    jne 1f
    jmp string_nl
1:
    mov al, ' '
    call putc
    loop space_loop
    jmp string_nl
cmd_tab:
    mov al, 9
    call putc
    ret
cmd_nl:
    call newline
    ret
cmd_trim:
    mov si, word ptr [arg_ptr]
trim_lead:
    cmp byte ptr [si], ' '
    jne trim_print
    inc si
    jmp trim_lead
trim_print:
    call puts
    jmp string_nl
cmd_compare:
    mov si, word ptr [arg_ptr]
    mov di, si
compare_find:
    cmp byte ptr [di], ' '
    je compare_split
    cmp byte ptr [di], 0
    je compare_single
    inc di
    jmp compare_find
compare_split:
    mov byte ptr [di], 0
    inc di
    mov si, word ptr [arg_ptr]
    call strcmp
    jc compare_different
    mov si, OFFSET equal_text
    call puts
    ret
compare_different:
    mov si, OFFSET different_text
    call puts
    ret
compare_single:
    mov si, OFFSET compare_usage
    call puts
    ret
cmd_hash:
    mov si, word ptr [arg_ptr]
    xor dx, dx
    xor ax, ax
hash_loop:
    lodsb
    cmp al, 0
    je hash_done
    add dx, ax
    jmp hash_loop
hash_done:
    mov ax, dx
    jmp print_result
cmd_ascii:
    mov cx, 95
    mov al, 32
ascii_loop:
    call putc
    inc al
    loop ascii_loop
    jmp string_nl
cmd_substr:
    mov si, word ptr [arg_ptr]
    call parse_u16
    mov bx, ax
    call parse_u16
    mov cx, ax
    call skip_spaces
    add si, bx
substr_loop:
    cmp cx, 0
    jne 1f
    jmp string_nl
1:
    lodsb
    cmp al, 0
    je string_nl
    call putc
    loop substr_loop
    jmp string_nl

cmd_config:
    mov si, OFFSET config_text
    call puts
    ret
cmd_set:
    mov si, OFFSET set_text
    call puts
    ret
cmd_vars:
    mov si, OFFSET vars_text
    call puts
    mov si, OFFSET prompt_buf
    call puts
    call newline
    ret
cmd_unset:
    mov si, OFFSET unset_text
    call puts
    ret
cmd_alias:
    mov si, OFFSET alias_text
    call puts
    ret
cmd_aliases:
    mov si, OFFSET aliases_text
    call puts
    ret
cmd_unalias:
    mov si, OFFSET unalias_text
    call puts
    ret
cmd_path:
    mov si, OFFSET path_text
    call puts
    ret
cmd_history:
    mov si, OFFSET history_text
    call puts
    ret
cmd_theme:
    mov si, OFFSET theme_text
    call puts
    ret
cmd_color:
cmd_fg:
cmd_bg:
    mov si, OFFSET color_text
    call puts
    ret
cmd_banner:
    mov si, OFFSET banner
    call puts
    ret
cmd_box:
    mov si, OFFSET box_text
    call puts
    ret
cmd_fill:
    mov si, word ptr [arg_ptr]
    call parse_u16
    cmp ax, 80
    jbe fill_ok
    mov ax, 80
fill_ok:
    mov cx, ax
fill_loop:
    cmp cx, 0
    jne 1f
    jmp string_nl
1:
    mov al, '#'
    call putc
    loop fill_loop
    jmp string_nl
cmd_progress:
    mov si, OFFSET progress_text
    call puts
    ret
cmd_spinner:
    mov si, OFFSET spinner_text
    call puts
    ret
cmd_test:
    mov si, OFFSET test_text
    call puts
    ret
# ------------------------ FAT16 read-only filesystem ------------------------
# The boot volume is a real FAT16 partition. The initial driver intentionally
# supports safe reads only: DIR, FILES, TYPE, VOL, and CHKDSK.
fs_init:
    mov byte ptr [fs_valid], 0
    mov eax, dword ptr [0x7e1c]      # BPB hidden-sector field from loaded VBR
    mov dword ptr [fs_volume_start], eax
    cmp word ptr [0x7e0b], 512
    jne fs_init_failed
    cmp byte ptr [0x7e0d], 0
    je fs_init_failed
    cmp dword ptr [0x7e36], 0x31544146  # "FAT1"
    jne fs_init_failed
    cmp word ptr [0x7e3a], 0x2036       # "6 "
    jne fs_init_failed

    movzx eax, word ptr [0x7e0e]        # reserved sectors
    add eax, dword ptr [fs_volume_start]
    mov dword ptr [fs_fat_start], eax

    movzx eax, byte ptr [0x7e10]        # number of FATs
    movzx ecx, word ptr [0x7e16]        # sectors per FAT
    imul eax, ecx
    add eax, dword ptr [fs_fat_start]
    mov dword ptr [fs_root_start], eax

    movzx eax, word ptr [0x7e11]        # root entries / 16 entries per sector
    add eax, 15
    shr eax, 4
    mov word ptr [fs_root_sectors], ax
    add eax, dword ptr [fs_root_start]
    mov dword ptr [fs_data_start], eax
    mov al, byte ptr [0x7e0d]
    mov byte ptr [fs_spc], al
    mov byte ptr [fs_valid], 1
    mov si, OFFSET fs_mounted_text
    call puts
    call fs_load_work
    ret
fs_init_failed:
    mov si, OFFSET fs_mount_error_text
    call puts
    ret

# Read one sector from the BIOS boot drive. EAX=LBA, destination=0000:5000.
# Carry is returned from BIOS INT 13h AH=42h.
fs_read_sector:
    push eax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    mov dword ptr [fs_dap+8], eax
    mov word ptr [fs_dap+2], 1
    mov word ptr [fs_dap+4], 0x5000
    mov word ptr [fs_dap+6], 0
    mov si, OFFSET fs_dap
    mov dl, byte ptr [boot_drive]
    mov ah, 0x42
    int 0x13
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop eax
    ret

# Write one sector from 0000:5000 to LBA EAX using BIOS EDD.
fs_write_sector:
    push eax
    push bx
    push cx
    push dx
    push si
    push di
    push es
    mov dword ptr [fs_dap+8], eax
    mov word ptr [fs_dap+2], 1
    mov word ptr [fs_dap+4], 0x5000
    mov word ptr [fs_dap+6], 0
    mov si, OFFSET fs_dap
    mov dl, byte ptr [boot_drive]
    mov ah, 0x43
    xor al, al
    int 0x13
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop eax
    ret

cmd_dir:
cmd_files:
    cmp byte ptr [fs_valid], 1
    jne fs_not_mounted
    mov si, OFFSET fs_dir_header
    call puts
    mov eax, dword ptr [fs_root_start]
    mov dword ptr [fs_scan_lba], eax
    mov cx, word ptr [fs_root_sectors]
fs_dir_sector:
    push cx
    mov eax, dword ptr [fs_scan_lba]
    call fs_read_sector
    jc fs_dir_read_error
    mov si, 0x5000
    mov bp, 16
fs_dir_entry:
    cmp byte ptr [si], 0
    je fs_dir_end
    cmp byte ptr [si], 0xe5
    je fs_dir_skip
    mov al, byte ptr [si+11]
    cmp al, 0x0f
    je fs_dir_skip
    test al, 0x08
    jnz fs_dir_skip
    call fs_print_name
    mov al, ' '
    call putc
    test byte ptr [si+11], 0x10
    jz fs_dir_file_tag
    push si
    mov si, OFFSET fs_dir_tag
    call puts
    pop si
    jmp fs_dir_newline
fs_dir_file_tag:
    push si
    mov si, OFFSET fs_file_tag
    call puts
    pop si
fs_dir_newline:
    call newline
fs_dir_skip:
    add si, 32
    dec bp
    jnz fs_dir_entry
    pop cx
    inc dword ptr [fs_scan_lba]
    loop fs_dir_sector
    ret
fs_dir_end:
    pop cx
    ret
fs_dir_read_error:
    pop cx
    mov si, OFFSET fs_io_error_text
    call puts
    ret

# Convert the first argument from an 8.3 filename to an eleven-byte name.
fs_make_83:
    mov di, OFFSET fs_target_name
    mov al, ' '
    mov cx, 11
    rep stosb
    mov si, word ptr [arg_ptr]
    call skip_spaces
    mov di, OFFSET fs_target_name
    mov cx, 8
fs_make_base:
    lodsb
    test al, al
    jz fs_make_done
    cmp al, ' '
    je fs_make_done
    cmp al, '.'
    je fs_make_ext
    cmp al, 'a'
    jb fs_make_base_store
    cmp al, 'z'
    ja fs_make_base_store
    sub al, 32
fs_make_base_store:
    stosb
    loop fs_make_base
    cmp byte ptr [si], '.'
    jne fs_make_done
    inc si
    jmp fs_make_ext_loop
fs_make_ext:
fs_make_ext_loop:
    mov di, OFFSET fs_target_name+8
    mov cx, 3
fs_make_ext_next:
    lodsb
    test al, al
    jz fs_make_done
    cmp al, ' '
    je fs_make_done
    cmp al, 'a'
    jb fs_make_ext_store
    cmp al, 'z'
    ja fs_make_ext_store
    sub al, 32
fs_make_ext_store:
    stosb
    loop fs_make_ext_next
fs_make_done:
    ret

# Search the root directory for fs_target_name. CF clear and fs_found_ptr set
# on success; CF set when missing or a disk read fails.
fs_find_root:
    mov eax, dword ptr [fs_root_start]
    mov dword ptr [fs_scan_lba], eax
    mov cx, word ptr [fs_root_sectors]
fs_find_sector:
    push cx
    mov eax, dword ptr [fs_scan_lba]
    call fs_read_sector
    jc fs_find_error
    mov si, 0x5000
    mov bp, 16
fs_find_entry:
    cmp byte ptr [si], 0
    je fs_find_missing
    cmp byte ptr [si], 0xe5
    je fs_find_skip
    mov al, byte ptr [si+11]
    cmp al, 0x0f
    je fs_find_skip
    test al, 0x08
    jnz fs_find_skip
    push si
    mov di, OFFSET fs_target_name
    mov cx, 11
    repe cmpsb
    pop si
    jcxz fs_find_found
fs_find_skip:
    add si, 32
    dec bp
    jnz fs_find_entry
    pop cx
    inc dword ptr [fs_scan_lba]
    loop fs_find_sector
    stc
    ret
fs_find_found:
    mov word ptr [fs_found_ptr], si
    pop cx
    clc
    ret
fs_find_missing:
    pop cx
    stc
    ret
fs_find_error:
    pop cx
    stc
    ret

# Print an 8.3 name from DS:SI without changing SI.
fs_print_name:
    push ax
    push cx
    push di
    push si
    mov di, si
    mov cx, 8
fs_name_base:
    mov al, byte ptr [di]
    cmp al, ' '
    je fs_name_ext_check
    call putc
    inc di
    loop fs_name_base
fs_name_ext_check:
    cmp byte ptr [si+8], ' '
    je fs_name_done
    mov al, '.'
    call putc
    lea di, [si+8]
    mov cx, 3
fs_name_ext:
    mov al, byte ptr [di]
    cmp al, ' '
    je fs_name_done
    call putc
    inc di
    loop fs_name_ext
fs_name_done:
    pop si
    pop di
    pop cx
    pop ax
    ret

cmd_type:
    cmp byte ptr [fs_valid], 1
    jne fs_not_mounted
    mov si, word ptr [arg_ptr]
    call skip_spaces
    cmp byte ptr [si], 0
    je fs_type_usage
    call fs_make_83
    call fs_find_root
    jc fs_file_missing
    mov bx, word ptr [fs_found_ptr]
    mov ax, word ptr [bx+26]
    mov word ptr [fs_current_cluster], ax
    mov eax, dword ptr [bx+28]
    mov dword ptr [fs_bytes_left], eax
    test eax, eax
    jz fs_type_done
fs_type_cluster:
    mov ax, word ptr [fs_current_cluster]
    cmp ax, 2
    jb fs_type_bad_cluster
    cmp ax, 0xfff8
    jae fs_type_done
    movzx eax, word ptr [fs_current_cluster]
    sub eax, 2
    movzx ecx, byte ptr [fs_spc]
    imul eax, ecx
    add eax, dword ptr [fs_data_start]
    mov dword ptr [fs_scan_lba], eax
    mov al, byte ptr [fs_spc]
    mov byte ptr [fs_cluster_secs_left], al
fs_type_sector:
    cmp dword ptr [fs_bytes_left], 0
    je fs_type_done
    mov eax, dword ptr [fs_scan_lba]
    call fs_read_sector
    jc fs_type_io_error
    mov si, 0x5000
    mov cx, 512
fs_type_char:
    cmp dword ptr [fs_bytes_left], 0
    je fs_type_done
    mov al, byte ptr [si]
    inc si
    dec dword ptr [fs_bytes_left]
    cmp al, 32
    jae fs_type_emit
    cmp al, 13
    je fs_type_emit
    cmp al, 10
    je fs_type_emit
    cmp al, 9
    jne fs_type_skip_char
fs_type_emit:
    call putc
fs_type_skip_char:
    loop fs_type_char
    inc dword ptr [fs_scan_lba]
    dec byte ptr [fs_cluster_secs_left]
    jnz fs_type_sector
    call fs_next_cluster
    mov word ptr [fs_current_cluster], ax
    cmp ax, 0xfff8
    jae fs_type_done
    cmp ax, 0xfff7
    je fs_type_bad_cluster
    jmp fs_type_cluster
fs_type_done:
    call newline
    ret
fs_type_bad_cluster:
    mov si, OFFSET fs_bad_cluster_text
    call puts
    ret
fs_type_io_error:
    mov si, OFFSET fs_io_error_text
    call puts
    ret
fs_file_missing:
    mov si, OFFSET fs_file_missing_text
    call puts
    ret
fs_type_usage:
    mov si, OFFSET fs_type_usage_text
    call puts
    ret

# Return FAT16 next-cluster value for fs_current_cluster in AX.
fs_next_cluster:
    mov ax, word ptr [fs_current_cluster]
    mov dx, ax
    shr ax, 8
    movzx eax, ax
    add eax, dword ptr [fs_fat_start]
    mov dword ptr [fs_tmp_lba], eax
    mov ax, dx
    and ax, 0x00ff
    shl ax, 1
    mov word ptr [fs_fat_offset], ax
    mov eax, dword ptr [fs_tmp_lba]
    call fs_read_sector
    jc fs_next_error
    mov bx, 0x5000
    add bx, word ptr [fs_fat_offset]
    mov ax, word ptr [bx]
    ret
fs_next_error:
    mov ax, 0xffff
    ret

# ---------------- persistent workspace and periodic autosave ----------------
# WORK.TXT is preallocated as FAT16 clusters 2->3->4->5 (4 KiB maximum).
# The ordinary FAT16 directory entry and FAT chain are real on-disk metadata.
fs_load_work:
    mov byte ptr [work_valid], 0
    mov byte ptr [work_dirty], 0
    mov byte ptr [autosave_enabled], 1
    mov si, OFFSET work_filename
    mov di, OFFSET fs_target_name
    mov cx, 11
    rep movsb
    call fs_find_root
    jc fs_work_missing
    mov bx, word ptr [fs_found_ptr]
    cmp word ptr [bx+26], 2
    jne fs_work_invalid
    mov eax, dword ptr [bx+28]
    cmp eax, 4095
    ja fs_work_invalid
    mov word ptr [work_len], ax
    mov word ptr [work_remaining], ax
    mov eax, dword ptr [fs_data_start]
    mov dword ptr [work_io_lba], eax
    mov di, OFFSET work_buf
fs_load_work_loop:
    cmp word ptr [work_remaining], 0
    je fs_load_work_done
    mov eax, dword ptr [work_io_lba]
    call fs_read_sector
    jc fs_work_io_error
    mov ax, word ptr [work_remaining]
    cmp ax, 512
    jae fs_load_work_full
    mov cx, ax
    jmp fs_load_work_copy
fs_load_work_full:
    mov cx, 512
fs_load_work_copy:
    mov word ptr [work_chunk], cx
    mov si, 0x5000
    rep movsb
    mov ax, word ptr [work_remaining]
    sub ax, word ptr [work_chunk]
    mov word ptr [work_remaining], ax
    inc dword ptr [work_io_lba]
    jmp fs_load_work_loop
fs_load_work_done:
    mov byte ptr [di], 0
    mov byte ptr [work_valid], 1
    mov si, OFFSET work_restored_text
    call puts
    ret
fs_work_missing:
    mov si, OFFSET work_missing_text
    call puts
    ret
fs_work_invalid:
    mov si, OFFSET work_invalid_text
    call puts
    ret
fs_work_io_error:
    mov si, OFFSET fs_io_error_text
    call puts
    ret

# Save all 8 sectors of WORK.TXT, then update the root directory file size.
# CF clear means success; CF set means the save failed.
fs_save_work:
    cmp byte ptr [fs_valid], 1
    jne fs_save_failed
    cmp byte ptr [work_valid], 1
    jne fs_save_failed
    mov word ptr [work_offset], 0
    mov eax, dword ptr [fs_data_start]
    mov dword ptr [work_io_lba], eax
    mov byte ptr [work_sector_count], 8
fs_save_data_loop:
    mov si, OFFSET work_buf
    add si, word ptr [work_offset]
    mov di, 0x5000
    mov cx, 512
    rep movsb
    mov eax, dword ptr [work_io_lba]
    call fs_write_sector
    jc fs_save_failed
    add dword ptr [work_io_lba], 1
    add word ptr [work_offset], 512
    dec byte ptr [work_sector_count]
    jnz fs_save_data_loop

    mov si, OFFSET work_filename
    mov di, OFFSET fs_target_name
    mov cx, 11
    rep movsb
    call fs_find_root
    jc fs_save_failed
    mov bx, word ptr [fs_found_ptr]
    movzx eax, word ptr [work_len]
    mov dword ptr [bx+28], eax
    mov eax, dword ptr [fs_scan_lba]
    call fs_write_sector
    jc fs_save_failed
    mov byte ptr [work_dirty], 0
    mov byte ptr [autosave_last_ok], 1
    clc
    ret
fs_save_failed:
    mov byte ptr [autosave_last_ok], 0
    stc
    ret

# Start/reset the two-minute timer (2184 BIOS ticks at ~18.2 Hz).
autosave_init:
    push ax
    push cx
    push dx
    mov ah, 0
    int 0x1a
    mov word ptr [autosave_last_lo], dx
    mov word ptr [autosave_last_hi], cx
    pop dx
    pop cx
    pop ax
    ret

autosave_tick:
    cmp byte ptr [autosave_enabled], 1
    jne autosave_tick_done
    cmp byte ptr [work_valid], 1
    jne autosave_tick_done
    cmp byte ptr [work_dirty], 1
    jne autosave_tick_done
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    mov ah, 0
    int 0x1a
    cmp cx, word ptr [autosave_last_hi]
    jb autosave_clock_reset
    ja autosave_due
    cmp dx, word ptr [autosave_last_lo]
    jb autosave_clock_reset
    mov ax, dx
    sub ax, word ptr [autosave_last_lo]
    cmp ax, 2184
    jb autosave_tick_restore
autosave_due:
    mov word ptr [autosave_last_lo], dx
    mov word ptr [autosave_last_hi], cx
    call fs_save_work
    jmp autosave_tick_restore
autosave_clock_reset:
    mov word ptr [autosave_last_lo], dx
    mov word ptr [autosave_last_hi], cx
autosave_tick_restore:
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
autosave_tick_done:
    ret

cmd_work:
    mov si, word ptr [arg_ptr]
    call skip_spaces
    cmp byte ptr [si], 0
    jne work_replace
    cmp byte ptr [work_buf], 0
    jne work_show
    mov si, OFFSET work_empty_text
    call puts
    ret
work_show:
    mov si, OFFSET work_buf
    call puts
    call newline
    ret
work_replace:
    mov di, OFFSET work_buf
    mov cx, 4095
work_replace_loop:
    lodsb
    test al, al
    jz work_replace_done
    stosb
    loop work_replace_loop
work_replace_done:
    mov byte ptr [di], 0
    mov ax, di
    sub ax, OFFSET work_buf
    mov word ptr [work_len], ax
    mov byte ptr [work_dirty], 1
    mov si, OFFSET work_changed_text
    call puts
    ret

cmd_append:
    mov si, word ptr [arg_ptr]
    call skip_spaces
    cmp byte ptr [si], 0
    je append_usage
    mov di, OFFSET work_buf
    add di, word ptr [work_len]
    cmp word ptr [work_len], 0
    je append_copy_start
    cmp word ptr [work_len], 4093
    ja append_full
    mov byte ptr [di], 13
    inc di
    mov byte ptr [di], 10
    inc di
append_copy_start:
    mov ax, di
    sub ax, OFFSET work_buf
    mov word ptr [work_len], ax
    mov cx, 4095
    sub cx, ax
append_copy_loop:
    jcxz append_copy_done
    lodsb
    test al, al
    jz append_copy_done
    stosb
    inc word ptr [work_len]
    loop append_copy_loop
append_copy_done:
    mov byte ptr [di], 0
    mov byte ptr [work_dirty], 1
    mov si, OFFSET work_changed_text
    call puts
    ret
append_usage:
    mov si, OFFSET append_usage_text
    call puts
    ret
append_full:
    mov si, OFFSET work_full_text
    call puts
    ret

cmd_save:
    call fs_save_work
    jc save_failed
    mov si, OFFSET work_saved_text
    call puts
    ret
save_failed:
    mov si, OFFSET autosave_error_text
    call puts
    ret

cmd_autosave:
    mov si, word ptr [arg_ptr]
    call skip_spaces
    cmp byte ptr [si], 0
    je autosave_status
    mov di, OFFSET autosave_on_arg
    call strcmp
    jnc autosave_turn_on
    mov si, word ptr [arg_ptr]
    call skip_spaces
    mov di, OFFSET autosave_off_arg
    call strcmp
    jnc autosave_turn_off
    mov si, OFFSET autosave_usage_text
    call puts
    ret
autosave_turn_on:
    mov byte ptr [autosave_enabled], 1
    call autosave_init
    mov si, OFFSET autosave_on_text
    call puts
    ret
autosave_turn_off:
    mov byte ptr [autosave_enabled], 0
    mov si, OFFSET autosave_off_text
    call puts
    ret
autosave_status:
    cmp byte ptr [autosave_enabled], 1
    jne autosave_status_off
    mov si, OFFSET autosave_status_on_text
    call puts
    jmp autosave_status_result
autosave_status_off:
    mov si, OFFSET autosave_status_off_text
    call puts
autosave_status_result:
    cmp byte ptr [autosave_last_ok], 1
    jne autosave_status_failed
    mov si, OFFSET autosave_status_ok_text
    call puts
    ret
autosave_status_failed:
    mov si, OFFSET autosave_status_error_text
    call puts
    ret

cmd_vol:
    cmp byte ptr [fs_valid], 1
    jne fs_not_mounted
    mov si, OFFSET fs_vol_prefix
    call puts
    mov si, 0x7e2b
    mov cx, 11
fs_vol_loop:
    lodsb
    cmp al, ' '
    je fs_vol_done
    call putc
    loop fs_vol_loop
fs_vol_done:
    call newline
    ret

cmd_chkdsk:
    cmp byte ptr [fs_valid], 1
    jne fs_not_mounted
    mov eax, dword ptr [fs_fat_start]
    call fs_read_sector
    jc fs_chkdsk_error
    cmp word ptr [0x5000], 0xfff8
    jne fs_chkdsk_error
    cmp word ptr [0x5002], 0xffff
    jne fs_chkdsk_error
    mov si, OFFSET fs_check_ok_text
    call puts
    ret
fs_chkdsk_error:
    mov si, OFFSET fs_check_error_text
    call puts
    ret

cmd_copy:
cmd_del:
cmd_mkdir:
cmd_rmdir:
cmd_rename:
cmd_format:
    mov si, OFFSET fs_readonly_text
    call puts
    ret

fs_not_mounted:
    mov si, OFFSET fs_mount_error_text
    call puts
    ret
cmd_setup:
    mov si, OFFSET setup_loading_text
    call puts
    # Pass the current prompt and text attribute in a small shared low-memory block.
    mov si, OFFSET prompt_buf
    mov di, 0x0700
    mov cx, 31
    rep movsb
    mov al, byte ptr [text_attr]
    mov byte ptr [0x0720], al

    # SETUP.COM is stored in FAT16 reserved sectors 52-55.
    mov eax, dword ptr [fs_volume_start]
    add eax, 52
    mov dword ptr [setup_dap+8], eax
    mov word ptr [setup_dap+2], 4
    mov word ptr [setup_dap+4], 0x0100
    mov word ptr [setup_dap+6], 0x1000
    mov si, OFFSET setup_dap
    mov dl, byte ptr [boot_drive]
    mov ah, 0x42
    int 0x13
    jc setup_load_error

    # Switch to a private stack and far-jump to the COM entry point.
    mov word ptr [saved_sp], sp
    cli
    mov ax, 0x1000
    mov ss, ax
    mov sp, 0xff00
    push 0
    push OFFSET setup_return
    sti
    ljmp 0x1000:0x0100

setup_return:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, word ptr [saved_sp]
    mov ds, ax
    mov es, ax
    # Apply the setup program's shared result block to the running shell.
    mov si, 0x0700
    mov di, OFFSET prompt_buf
    mov cx, 31
    rep movsb
    mov al, byte ptr [0x0720]
    mov byte ptr [text_attr], al
    sti
    mov si, OFFSET setup_done_text
    call puts
    ret

setup_load_error:
    mov si, OFFSET setup_error_text
    call puts
    ret

cmd_resetcfg:
    mov si, OFFSET default_prompt
    mov di, OFFSET prompt_buf
    mov cx, 31
reset_prompt:
    lodsb
    stosb
    cmp al, 0
    je reset_done
    loop reset_prompt
    mov byte ptr [di], 0
reset_done:
    mov si, OFFSET reset_text
    call puts
    ret

divide_zero:
    mov si, OFFSET divzero_text
    call puts
    ret
bios_error:
    mov si, OFFSET bios_error_text
    call puts
    ret
print_result:
    call print_u16
    call newline
    ret
string_done:
string_nl:
    call newline
    ret

# Parse two numbers: AX=first, DX=second, SI advances through args.
parse_two:
    mov si, word ptr [arg_ptr]
    call parse_u16
    mov word ptr [num1], ax
    call parse_u16
    mov word ptr [num2], ax
    mov dx, ax
    mov ax, word ptr [num1]
    ret

# Parse unsigned decimal integer at DS:SI, advancing SI.
parse_u16:
    push bx
    push cx
    push dx
    xor ax, ax
    mov bx, 10
parse_skip:
    cmp byte ptr [si], ' '
    jne parse_digits
    inc si
    jmp parse_skip
parse_digits:
    mov cl, byte ptr [si]
    cmp cl, '0'
    jb parse_done
    cmp cl, '9'
    ja parse_done
    sub cl, '0'
    xor ch, ch
    mul bx
    add ax, cx
    inc si
    jmp parse_digits
parse_done:
    pop dx
    pop cx
    pop bx
    ret

# Compare NUL-terminated DS:SI and DS:DI. Carry clear if equal.
strcmp:
    push ax
strcmp_loop:
    mov al, byte ptr [si]
    cmp al, byte ptr [di]
    jne strcmp_no
    test al, al
    jz strcmp_yes
    inc si
    inc di
    jmp strcmp_loop
strcmp_yes:
    clc
    pop ax
    ret
strcmp_no:
    stc
    pop ax
    ret
skip_spaces:
    cmp byte ptr [si], ' '
    jne skip_done
    inc si
    jmp skip_spaces
skip_done:
    ret
# ------------------------ PS/2 mouse support ------------------------
# PS/2 auxiliary-device driver. A small IRQ12 handler queues device bytes;
# the shell assembles motion packets and draws the pointer during key waits.
# A visible CP437 arrowhead is drawn over one text cell and the original cell
# is restored before shell output. This is a text-mode pointer, not a GUI.
mouse_init:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push bp
    # Keep IRQ12 masked while the controller and ISR are configured.
    in al, 0xa1
    or al, 0x10
    out 0xa1, al
    call mouse_wait_input
    jc mouse_init_done
    mov dx, 0x64
    mov al, 0xa8               # Enable the auxiliary PS/2 port.
    out dx, al

    # Read the controller command byte, enable IRQ12, and enable the clock.
    call mouse_wait_input
    jc mouse_init_done
    mov dx, 0x64
    mov al, 0x20
    out dx, al
    call mouse_wait_controller
    jc mouse_init_done
    mov dx, 0x60
    in al, dx
    or al, 0x02
    and al, 0xdf               # Clear bit 5: do not disable the mouse clock.
    mov byte ptr [mouse_controller_byte], al
    call mouse_wait_input
    jc mouse_init_done
    mov dx, 0x64
    mov al, 0x60
    out dx, al
    call mouse_wait_input
    jc mouse_init_done
    mov dx, 0x60
    mov al, byte ptr [mouse_controller_byte]
    out dx, al

    # Install our own IRQ12 handler at INT 74h (real-mode vector 0x1D0).
    xor ax, ax
    mov es, ax
    mov word ptr es:[0x01d0], OFFSET mouse_irq_handler
    mov word ptr es:[0x01d2], 0

    # Clear the queue/parser, then unmask IRQ12 and the master cascade.
    mov byte ptr [mouse_queue_head], 0
    mov byte ptr [mouse_queue_tail], 0
    mov byte ptr [mouse_packet_index], 0
    in al, 0xa1
    and al, 0xef
    out 0xa1, al
    in al, 0x21
    and al, 0xfb
    out 0x21, al

    # Start reporting only after our ISR is installed and unmasked. The ACK
    # arrives through IRQ12 and is removed from the queue before normal input.
    call mouse_wait_input
    jc mouse_init_fail
    mov dx, 0x64
    mov al, 0xd4
    out dx, al
    call mouse_wait_input
    jc mouse_init_fail
    mov dx, 0x60
    mov al, 0xf4
    out dx, al
    call mouse_wait_ack_irq
    jc mouse_init_fail
    mov byte ptr [mouse_enabled], 1
    mov word ptr [mouse_x], 40
    mov word ptr [mouse_y], 12
    call mouse_draw
    jmp mouse_init_done
mouse_init_fail:
    # Do not leave a non-working mouse interrupt enabled.
    in al, 0xa1
    or al, 0x10
    out 0xa1, al
mouse_init_done:
    pop bp
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Return CF=0 when the controller input buffer is empty, CF=1 on timeout.
mouse_wait_input:
    push cx
    mov cx, 0xffff
mouse_wait_input_loop:
    mov dx, 0x64
    in al, dx
    test al, 0x02
    jz mouse_wait_input_ok
    loop mouse_wait_input_loop
    stc
    pop cx
    ret
mouse_wait_input_ok:
    clc
    pop cx
    ret

# Wait specifically for an auxiliary-device byte (status bit 5), not a key.
mouse_wait_aux:
    push cx
    mov cx, 0xffff
mouse_wait_aux_loop:
    mov dx, 0x64
    in al, dx
    test al, 0x01
    jz mouse_wait_aux_more
    test al, 0x20
    jnz mouse_wait_aux_ok
mouse_wait_aux_more:
    loop mouse_wait_aux_loop
    stc
    pop cx
    ret
mouse_wait_aux_ok:
    clc
    pop cx
    ret

# Wait briefly for the first IRQ12 byte and require the device ACK (0xFA).
mouse_wait_ack_irq:
    push cx
    mov cx, 0xffff
mouse_wait_ack_loop:
    mov bl, byte ptr [mouse_queue_tail]
    cmp bl, byte ptr [mouse_queue_head]
    jne mouse_wait_ack_found
    loop mouse_wait_ack_loop
    stc
    pop cx
    ret
mouse_wait_ack_found:
    xor bh, bh
    mov al, byte ptr [mouse_queue+bx]
    inc bl
    and bl, 31
    mov byte ptr [mouse_queue_tail], bl
    cmp al, 0xfa
    jne mouse_wait_ack_failed
    clc
    pop cx
    ret
mouse_wait_ack_failed:
    stc
    pop cx
    ret

# Wait for a controller response (OBF set, AUX bit clear).
mouse_wait_controller:
    push cx
    mov cx, 0xffff
mouse_wait_controller_loop:
    mov dx, 0x64
    in al, dx
    test al, 0x01
    jz mouse_wait_controller_more
    test al, 0x20
    jz mouse_wait_controller_ok
mouse_wait_controller_more:
    loop mouse_wait_controller_loop
    stc
    pop cx
    ret
mouse_wait_controller_ok:
    clc
    pop cx
    ret

# IRQ12 reads each auxiliary byte into a small ring buffer and wakes HLT.
# It runs with CS=0 (the vector's segment is zero) and preserves all registers.
mouse_irq_handler:
    push ax
    push bx
    push cx
    push dx
    push ds
    xor ax, ax
    mov ds, ax
    mov dx, 0x60
    in al, dx
    mov bl, byte ptr [mouse_queue_head]
    xor bh, bh
    mov cl, bl
    inc cl
    and cl, 31
    cmp cl, byte ptr [mouse_queue_tail]
    je mouse_irq_queue_full
    mov byte ptr [mouse_queue+bx], al
    mov byte ptr [mouse_queue_head], cl
mouse_irq_queue_full:
    mov al, 0x20
    out 0xa0, al              # EOI to slave PIC.
    out 0x20, al              # EOI to master PIC.
    pop ds
    pop dx
    pop cx
    pop bx
    pop ax
    iret

# Drain queued PS/2 bytes and assemble three-byte motion packets.
mouse_poll:
    cmp byte ptr [mouse_enabled], 1
    jne mouse_poll_done
    push ax
    push bx
    push cx
    push dx
    push bp
    mov bp, 12                 # Bound work per pass.
mouse_poll_next:
    mov bl, byte ptr [mouse_queue_tail]
    cmp bl, byte ptr [mouse_queue_head]
    je mouse_poll_exit
    xor bh, bh
    mov al, byte ptr [mouse_queue+bx]
    inc bl
    and bl, 31
    mov byte ptr [mouse_queue_tail], bl
    mov bl, byte ptr [mouse_packet_index]
    cmp bl, 0
    jne mouse_poll_nonheader
    test al, 0x08              # Packet header must have bit 3 set.
    jz mouse_poll_next_byte
    mov byte ptr [mouse_packet], al
    mov byte ptr [mouse_packet_index], 1
    jmp mouse_poll_next_byte
mouse_poll_nonheader:
    cmp bl, 1
    jne mouse_poll_ybyte
    mov byte ptr [mouse_packet+1], al
    mov byte ptr [mouse_packet_index], 2
    jmp mouse_poll_next_byte
mouse_poll_ybyte:
    mov byte ptr [mouse_packet+2], al
    mov byte ptr [mouse_packet_index], 0
    test byte ptr [mouse_packet], 0xc0  # Ignore overflowed motion packets.
    jnz mouse_poll_next_byte
    call mouse_apply_packet
mouse_poll_next_byte:
    dec bp
    jnz mouse_poll_next
mouse_poll_exit:
    pop bp
    pop dx
    pop cx
    pop bx
    pop ax
mouse_poll_done:
    ret

mouse_apply_packet:
    push ax
    push bx
    push dx
    call mouse_restore
    xor ax, ax
    mov al, byte ptr [mouse_packet+1]
    cbw
    sar ax, 1                  # Two device counts per text column.
    add word ptr [mouse_x], ax
    xor ax, ax
    mov al, byte ptr [mouse_packet+2]
    cbw
    neg ax                     # PS/2 positive Y means upward movement.
    sar ax, 1
    add word ptr [mouse_y], ax
    cmp word ptr [mouse_x], 79
    jle mouse_x_low_check
    mov word ptr [mouse_x], 79
mouse_x_low_check:
    cmp word ptr [mouse_x], 0
    jge mouse_y_high_check
    mov word ptr [mouse_x], 0
mouse_y_high_check:
    cmp word ptr [mouse_y], 24
    jle mouse_y_low_check
    mov word ptr [mouse_y], 24
mouse_y_low_check:
    cmp word ptr [mouse_y], 0
    jge mouse_apply_draw
    mov word ptr [mouse_y], 0
mouse_apply_draw:
    call mouse_draw
    pop dx
    pop bx
    pop ax
    ret

# Restore the character and attribute under the previous pointer location.
mouse_restore:
    cmp byte ptr [mouse_drawn], 1
    jne mouse_restore_done
    push ax
    push bx
    push dx
    push di
    push es
    mov ax, 0xb800
    mov es, ax
    mov ax, word ptr [mouse_y]
    mov bx, 160
    mul bx
    mov di, ax
    xor ax, ax
    mov al, byte ptr [mouse_x]
    shl ax, 1
    add di, ax
    mov al, byte ptr [mouse_saved_char]
    mov byte ptr es:[di], al
    mov al, byte ptr [mouse_saved_attr]
    mov byte ptr es:[di+1], al
    mov byte ptr [mouse_drawn], 0
    pop es
    pop di
    pop dx
    pop bx
    pop ax
mouse_restore_done:
    ret

# Draw a movable, high-contrast arrowhead in the current text cell.
mouse_draw:
    cmp byte ptr [mouse_enabled], 1
    jne mouse_draw_done
    cmp byte ptr [mouse_drawn], 1
    je mouse_draw_done
    push ax
    push bx
    push dx
    push di
    push es
    mov ax, 0xb800
    mov es, ax
    mov ax, word ptr [mouse_y]
    mov bx, 160
    mul bx
    mov di, ax
    xor ax, ax
    mov al, byte ptr [mouse_x]
    shl ax, 1
    add di, ax
    mov al, byte ptr es:[di]
    mov byte ptr [mouse_saved_char], al
    mov al, byte ptr es:[di+1]
    mov byte ptr [mouse_saved_attr], al
    mov byte ptr es:[di], 0x10  # CP437 right-pointing triangle.
    mov byte ptr es:[di+1], 0x1f
    mov byte ptr [mouse_drawn], 1
    pop es
    pop di
    pop dx
    pop bx
    pop ax
mouse_draw_done:
    ret

# Wait for a keyboard key while continuing to poll the mouse.
get_key:
get_key_poll:
    mov ah, 1
    int 0x16
    jnz get_key_read
    call mouse_poll
    hlt
    jmp get_key_poll
get_key_read:
    xor ah, ah
    int 0x16
    ret

puts:
    push ax
    push bx
puts_loop:
    lodsb
    test al, al
    jz puts_done
    call putc
    jmp puts_loop
puts_done:
    pop bx
    pop ax
    ret

# Typewriter output used only for the startup welcome line.
# Two BIOS timer ticks (~110 ms) between characters.
typewriter_puts:
    push ax
    push bx
    push cx
    push dx
typewriter_next:
    lodsb
    test al, al
    jz typewriter_done
    call putc
    # Beep once for each visible character. CR/LF remain silent so line
    # breaks do not produce extra tones. cmd_beep uses the PC speaker/PIT.
    cmp al, 32
    jb typewriter_no_beep
    call cmd_beep
 typewriter_no_beep:
    cmp byte ptr [panic_mode], 1
    jne typewriter_no_flash
    inc byte ptr [panic_flash_count]
    cmp byte ptr [panic_flash_count], 4
    jb typewriter_no_flash
    mov byte ptr [panic_flash_count], 0
    call panic_flash
 typewriter_no_flash:
    mov ah, 0
    int 0x1a
    mov bx, dx
    add bx, 1
typewriter_wait:
    mov ah, 0
    int 0x1a
    cmp dx, bx
    jne typewriter_wait
    jmp typewriter_next
typewriter_done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Toggle the full text screen between white-on-blue and blue-on-white.
# Only attribute bytes in VGA text memory are changed, so existing text stays.
panic_flash:
    push ax
    push cx
    push di
    push es
    xor byte ptr [panic_phase], 1
    cmp byte ptr [panic_phase], 0
    jne panic_flash_white
    mov byte ptr [text_attr], 0x1f  # bright white on blue
    jmp panic_flash_apply
panic_flash_white:
    mov byte ptr [text_attr], 0x71  # blue on light gray/white
panic_flash_apply:
    mov ax, 0xb800
    mov es, ax
    mov di, 1
    mov al, byte ptr [text_attr]
    mov cx, 2000
panic_flash_loop:
    mov byte ptr es:[di], al
    add di, 2
    loop panic_flash_loop
    pop es
    pop di
    pop cx
    pop ax
    ret

# Write a short prompt in one BIOS string operation instead of one
# BIOS call per character, so the command prompt appears immediately.
# SI points to a NUL-terminated prompt of at most 31 characters.
puts_fast:
    push ax
    push bx
    push cx
    push dx
    push bp
    push di
    push es
    call mouse_restore
    mov di, si
    xor cx, cx
puts_fast_count:
    cmp byte ptr [di], 0
    je puts_fast_counted
    inc di
    inc cx
    cmp cx, 31
    jb puts_fast_count
puts_fast_counted:
    test cx, cx
    jz puts_fast_done
    push cx
    mov ah, 0x03
    xor bh, bh
    int 0x10
    pop cx
    mov bp, si
    push ds
    pop es
    mov ah, 0x13
    mov al, 0x01
    xor bh, bh
    mov bl, byte ptr [text_attr]
    int 0x10
puts_fast_done:
    call mouse_draw
    pop es
    pop di
    pop bp
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Attribute-aware text output. Uses BIOS cursor and write-character services
# so SETUP's foreground/background choices affect the actual text cells.
putc:
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    call mouse_restore
    cmp al, 13
    je putc_cr
    cmp al, 10
    je putc_lf
    cmp al, 8
    je putc_bs
    cmp al, 9
    jne putc_print
    mov al, ' '
putc_print:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    mov ah, 0x09
    xor bh, bh
    mov bl, byte ptr [text_attr]
    mov cx, 1
    int 0x10
    inc dl
    cmp dl, 80
    jb putc_set_cursor
    xor dl, dl
    inc dh
    jmp putc_check_scroll
putc_cr:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    xor dl, dl
    jmp putc_set_cursor
putc_lf:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    inc dh
    jmp putc_check_scroll
putc_bs:
    mov ah, 0x03
    xor bh, bh
    int 0x10
    cmp dl, 0
    jne putc_bs_left
    cmp dh, 0
    je putc_set_cursor
    dec dh
    mov dl, 79
    jmp putc_set_cursor
putc_bs_left:
    dec dl
    jmp putc_set_cursor
putc_check_scroll:
    cmp dh, 25
    jb putc_set_cursor
    mov ah, 0x06
    mov al, 1
    mov bh, byte ptr [text_attr]
    xor cx, cx
    mov dx, 0x184f
    int 0x10
    mov dh, 24
    xor dl, dl
putc_set_cursor:
    mov ah, 0x02
    xor bh, bh
    int 0x10
    call mouse_draw
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret
newline:
    mov al, 13
    call putc
    mov al, 10
    call putc
    ret
print_u16:
    push ax
    push bx
    push cx
    push dx
    xor cx, cx
    mov bx, 10
    cmp ax, 0
    jne pu_loop
    mov al, '0'
    call putc
    jmp pu_done
pu_loop:
    xor dx, dx
    div bx
    push dx
    inc cx
    test ax, ax
    jnz pu_loop
pu_out:
    pop dx
    mov al, dl
    add al, '0'
    call putc
    loop pu_out
pu_done:
    pop dx
    pop cx
    pop bx
    pop ax
    ret
print_hex:
    push ax
    push bx
    push cx
    mov bx, ax
    mov cx, 4
ph_loop:
    rol bx, 4
    mov al, bl
    and al, 0x0f
    cmp al, 9
    jbe ph_digit
    add al, 7
ph_digit:
    add al, '0'
    call putc
    loop ph_loop
    pop cx
    pop bx
    pop ax
    ret
print_bin:
    push ax
    push bx
    push cx
    mov bx, ax
    mov cx, 16
pb_loop:
    shl bx, 1
    jc pb_one
    mov al, '0'
    jmp pb_out
pb_one:
    mov al, '1'
pb_out:
    call putc
    loop pb_loop
    pop cx
    pop bx
    pop ax
    ret
print_oct:
    push ax
    push bx
    push cx
    mov bx, ax
    mov cx, 6
po_loop:
    rol bx, 3
    mov al, bl
    and al, 7
    add al, '0'
    call putc
    loop po_loop
    pop cx
    pop bx
    pop ax
    ret
print_bcd:
    push ax
    mov ah, al
    shr al, 4
    and al, 0x0f
    add al, '0'
    call putc
    mov al, ah
    and al, 0x0f
    add al, '0'
    call putc
    pop ax
    ret


# ------------------------ data ------------------------
welcome_text: .asciz "Welcome to CoreDOS!\r\n"
low_ram_text: .asciz "01011001 01101111 01110101 01110010 00100000 01110000 01100011 00100000 01100100 01101111 01100101 01110011 00100000 01101110 01101111 01110100 00100000 01101000 01100001 01110110 01100101 00100000 01100101 01101110 01101111 01110101 01100111 01101000 00100000 01110010 01100001 01101101 00100000 01111001 01101111 01110101 00100000 01101110 01100101 01100101 01100100 00100000 00110001 00110110 00100000 01001101 01000010 00100000 01101111 01110010 00100000 01110101 01110000 00100000 01110100 01101111 00100000 01110010 01110101 01101110 00100000 01000011 01101111 01110010 01100101 01000100 01001111 01010011\r\n"
low_ram_english_text: .asciz "Your pc does not have enough ram you need 16 MB or up to run CoreDOS\r\n"
high_ram_text: .asciz "0000x1000\r\nyou have too much ram you should have under 64 MB and over 16 MB please reinsert the floppy disk or install 32 MB of ram is the recommend option for CoreDOS\r\n000000000000000000000000000\r\n"
mouse_status_ok: .asciz "[ OK ] PS/2 mouse enabled; pointer active.\r\n"
mouse_status_missing_text: .asciz "[ WARN ] No PS/2 mouse detected; select PS/2 Mouse in VM settings.\r\n"
banner: .asciz "CoreDOS 2.10 - FAT16 workspace edition\r\nType HELP for the command guide.\r\n"
version_text: .asciz "CoreDOS Version 2.10\r\n"
prompt_info: .asciz "Prompt: "
default_prompt: .asciz "~ # "
bad_cmd_msg: .asciz "Bad command. Type HELP.\r\n"
pause_text: .asciz "Press any key...\r\n"
wait_text: .asciz "Waiting 1 second... "
done_text: .asciz "done\r\n"
halt_text: .asciz "System halted. Reset the VM to restart.\r\n"
mode_text: .asciz "Text mode 80x25 selected.\r\n"
mem_text: .asciz "Conventional memory: "
kb_text: .asciz " KB\r\n"
info_text: .asciz "CoreDOS 2.10\r\nBIOS real-mode shell\r\nCommand table: 101 commands\r\nSETUP customizes the prompt and text attribute for this session.\r\n"
part_text: .asciz "Disk layout: MBR type 0x06; FAT16 mounted; WORK.TXT autosaves.\r\n"
drives_text: .asciz "BIOS hard disk 0x80: "
hdd_found_text: .asciz "present\r\n"
no_hdd_text: .asciz "not detected\r\n"
bios_text: .asciz "BIOS services: INT 10h video, INT 13h disk, INT 16h keyboard, INT 1Ah clock.\r\n"
bios_ok_text: .asciz "INT 15h service responded.\r\n"
bios_unknown_text: .asciz "INT 15h test unavailable.\r\n"
video_text: .asciz "BIOS video mode: "
cpu_text: .asciz "CPU: x86 real mode (CPUID not assumed).\r\n"
keyboard_text: .asciz "Keyboard input: BIOS INT 16h, uppercase command matching.\r\n"
config_text: .asciz "CONFIG: PROMPT, THEME, COLOR, FG, BG. Use PROMPT <text>; settings reset at reboot.\r\n"
set_text: .asciz "SET is reserved for the next config module. Current build keeps PROMPT in RAM.\r\n"
vars_text: .asciz "RAM prompt variable: "
#unset_dummy: .asciz ""
unset_text: .asciz "UNSET: no named variables are stored in this build.\r\n"
alias_text: .asciz "ALIAS syntax is reserved; aliases are not persisted in this build.\r\n"
aliases_text: .asciz "No aliases configured.\r\n"
unalias_text: .asciz "No aliases to remove.\r\n"
path_text: .asciz "PATH: C:\\;A:\\ (display only; FAT16 driver pending).\r\n"
history_text: .asciz "Command history is not retained yet.\r\n"
theme_text: .asciz "Text attribute can be changed with SETUP; settings apply to this session.\r\n"
color_text: .asciz "Color controls are reserved for the VGA theme module.\r\n"
box_text: .asciz "+---------------- CoreDOS ----------------+\r\n| Customizable 16-bit command environment |\r\n+------------------------------------------+\r\n"
progress_text: .asciz "Progress: [####################] 100%\r\n"
spinner_text: .asciz "Spinner: | / - \\ | / - \\ (boot style)\r\n"
test_text: .asciz "Self-test: shell, BIOS text output, and command lookup active.\r\n"
setup_loading_text: .asciz "Loading SETUP.COM...\r\n"
setup_done_text: .asciz "Returned from SETUP.COM.\r\n"
setup_error_text: .asciz "SETUP.COM could not be loaded from boot media.\r\n"
fs_mounted_text: .asciz "FAT16 volume C: mounted; WORK.TXT is writable for autosaves.\r\n"
fs_mount_error_text: .asciz "FAT16 mount failed: invalid BPB or disk layout.\r\n"
fs_dir_header: .asciz "Directory of C:\\ (FAT16 root)\r\n"
fs_dir_tag: .asciz "<DIR>"
fs_file_tag: .asciz "<FILE>"
fs_io_error_text: .asciz "FAT16: BIOS sector read failed.\r\n"
fs_file_missing_text: .asciz "FAT16: file not found in root directory.\r\n"
fs_type_usage_text: .asciz "Usage: TYPE filename.ext\r\n"
fs_bad_cluster_text: .asciz "FAT16: invalid or damaged cluster chain.\r\n"
fs_vol_prefix: .asciz "Volume label: "
fs_check_ok_text: .asciz "CHKDSK: FAT16 boot parameters and first FAT entries are valid.\r\n"
fs_check_error_text: .asciz "CHKDSK: FAT16 metadata check failed.\r\n"
fs_readonly_text: .asciz "General FAT16 writes are not available; WORK.TXT autosave is supported.\r\n"
work_restored_text: .asciz "Workspace restored from C:\\WORK.TXT.\r\n"
work_missing_text: .asciz "WORK.TXT not found; autosave is unavailable.\r\n"
work_invalid_text: .asciz "WORK.TXT has an unsupported cluster or size.\r\n"
work_empty_text: .asciz "Workspace is empty. Use WORK <text> to start.\r\n"
work_changed_text: .asciz "Workspace changed in memory; autosave is due within two minutes.\r\n"
work_saved_text: .asciz "Workspace saved to C:\\WORK.TXT.\r\n"
work_full_text: .asciz "Workspace is full (4095 bytes).\r\n"
append_usage_text: .asciz "Usage: APPEND <text>\r\n"
autosave_error_text: .asciz "Autosave failed; command canceled to protect your work.\r\n"
autosave_usage_text: .asciz "Usage: AUTOSAVE [ON|OFF]\r\n"
autosave_on_text: .asciz "Two-minute autosave enabled.\r\n"
autosave_off_text: .asciz "Timed autosave disabled; REBOOT still saves first.\r\n"
autosave_status_on_text: .asciz "Autosave: ON (every 2 minutes). "
autosave_status_off_text: .asciz "Autosave: OFF. "
autosave_status_ok_text: .asciz "Last save succeeded.\r\n"
autosave_status_error_text: .asciz "Last save has not succeeded yet.\r\n"
autosave_on_arg: .asciz "ON"
autosave_off_arg: .asciz "OFF"
work_filename: .ascii "WORK    TXT"
reset_text: .asciz "Temporary shell settings reset.\r\n"
divzero_text: .asciz "Error: division by zero.\r\n"
bios_error_text: .asciz "BIOS clock service failed.\r\n"
equal_text: .asciz "Strings match.\r\n"
different_text: .asciz "Strings differ.\r\n"
compare_usage: .asciz "Usage: COMPARE text1 text2\r\n"

help_page1:
.ascii "CoreDOS 2.10 COMMAND REFERENCE (1/3)\r\n"
.ascii "106 commands - press a key to continue; Q returns to prompt.\r\n"
.ascii "\r\n"
.ascii "CORE\r\n"
.ascii "HELP VER INFO CLS ECHO PROMPT PAUSE WAIT REBOOT EXIT HALT MODE\r\n"
.ascii "\r\n"
.ascii "HARDWARE\r\n"
.ascii "BEEP DATE TIME TICKS MEM PART DRIVES BIOS VIDEO CPU KEYBOARD\r\n"
.ascii "\r\n"
.ascii "MATH\r\n"
.ascii "ADD SUB MUL DIV MOD INC DECR NEG ABS SQUARE DOUBLE HALF\r\n"
.ascii "MAX MIN AVG AND OR XOR NOT SHL SHR HEX DEC BIN OCT RANDOM ROOT\r\n"
.ascii "\r\n"
.ascii "Use HELP <COMMAND> for command syntax and details.\r\n"
.byte 0

help_page2:
.ascii "CoreDOS 2.10 COMMAND REFERENCE (2/3)\r\n"
.ascii "\r\n"
.ascii "TEXT\r\n"
.ascii "LEN UPPER LOWER REVERSE ROT13 FIRST LAST COUNT REPEAT CHAR\r\n"
.ascii "SPACE TAB NL PREFIX SUFFIX TRIM COMPARE HASH ASCII SUBSTR\r\n"
.ascii "\r\n"
.ascii "CONFIGURATION\r\n"
.ascii "CONFIG SET VARS UNSET ALIAS ALIASES UNALIAS PATH HISTORY THEME\r\n"
.ascii "COLOR FG BG RESETCFG\r\n"
.ascii "\r\n"
.ascii "DISPLAY\r\n"
.ascii "BANNER BOX FILL PROGRESS SPINNER TEST\r\n"
.ascii "\r\n"
.ascii "Use HELP <COMMAND> for command syntax and details.\r\n"
.byte 0

help_page3:
.ascii "CoreDOS 2.10 COMMAND REFERENCE (3/3)\r\n"
.ascii "\r\n"
.ascii "FILESYSTEM\r\n"
.ascii "DIR TYPE COPY DEL MKDIR RMDIR RENAME VOL CHKDSK FORMAT FILES\r\n"
.ascii "\r\n"
.ascii "WORKSPACE\r\n"
.ascii "WORK APPEND SAVE AUTOSAVE\r\n"
.ascii "\r\n"
.ascii "UTILITY\r\n"
.ascii "SETUP\r\n"
.ascii "\r\n"
.ascii "FAT16 is mounted. WORK.TXT is a persistent 4 KiB workspace.\r\n"
.ascii "General file creation, deletion and formatting remain unavailable.\r\n"
.ascii "\r\n"
.ascii "End of command list: all 106 registered commands are shown.\r\n"
.byte 0

help_more_prompt: .asciz "\r\nPress any key for next page, or Q to quit..."
help_return_prompt: .asciz "\r\nPress any key to return to the prompt..."
help_not_found_prefix: .asciz "No help entry for: "
help_not_found_suffix: .asciz "\r\nType HELP for the command index.\r\n"

help_detail_table:
    .word s_HELP, hd_HELP
    .word s_VER, hd_VER
    .word s_INFO, hd_INFO
    .word s_CLS, hd_CLS
    .word s_ECHO, hd_ECHO
    .word s_PROMPT, hd_PROMPT
    .word s_PAUSE, hd_PAUSE
    .word s_WAIT, hd_WAIT
    .word s_REBOOT, hd_REBOOT
    .word s_EXIT, hd_EXIT
    .word s_HALT, hd_HALT
    .word s_MODE, hd_MODE
    .word s_BEEP, hd_BEEP
    .word s_DATE, hd_DATE
    .word s_TIME, hd_TIME
    .word s_TICKS, hd_TICKS
    .word s_MEM, hd_MEM
    .word s_PART, hd_PART
    .word s_DRIVES, hd_DRIVES
    .word s_BIOS, hd_BIOS
    .word s_VIDEO, hd_VIDEO
    .word s_CPU, hd_CPU
    .word s_KEYBOARD, hd_KEYBOARD
    .word s_ADD, hd_ADD
    .word s_SUB, hd_SUB
    .word s_MUL, hd_MUL
    .word s_DIV, hd_DIV
    .word s_MOD, hd_MOD
    .word s_INC, hd_INC
    .word s_DECR, hd_DECR
    .word s_NEG, hd_NEG
    .word s_ABS, hd_ABS
    .word s_SQUARE, hd_SQUARE
    .word s_DOUBLE, hd_DOUBLE
    .word s_HALF, hd_HALF
    .word s_MAX, hd_MAX
    .word s_MIN, hd_MIN
    .word s_AVG, hd_AVG
    .word s_AND, hd_AND
    .word s_OR, hd_OR
    .word s_XOR, hd_XOR
    .word s_NOT, hd_NOT
    .word s_SHL, hd_SHL
    .word s_SHR, hd_SHR
    .word s_HEX, hd_HEX
    .word s_DEC, hd_DEC
    .word s_BIN, hd_BIN
    .word s_OCT, hd_OCT
    .word s_RANDOM, hd_RANDOM
    .word s_ROOT, hd_ROOT
    .word s_LEN, hd_LEN
    .word s_UPPER, hd_UPPER
    .word s_LOWER, hd_LOWER
    .word s_REVERSE, hd_REVERSE
    .word s_ROT13, hd_ROT13
    .word s_FIRST, hd_FIRST
    .word s_LAST, hd_LAST
    .word s_COUNT, hd_COUNT
    .word s_REPEAT, hd_REPEAT
    .word s_CHAR, hd_CHAR
    .word s_SPACE, hd_SPACE
    .word s_TAB, hd_TAB
    .word s_NL, hd_NL
    .word s_PREFIX, hd_PREFIX
    .word s_SUFFIX, hd_SUFFIX
    .word s_TRIM, hd_TRIM
    .word s_COMPARE, hd_COMPARE
    .word s_HASH, hd_HASH
    .word s_ASCII, hd_ASCII
    .word s_SUBSTR, hd_SUBSTR
    .word s_CONFIG, hd_CONFIG
    .word s_SET, hd_SET
    .word s_VARS, hd_VARS
    .word s_UNSET, hd_UNSET
    .word s_ALIAS, hd_ALIAS
    .word s_ALIASES, hd_ALIASES
    .word s_UNALIAS, hd_UNALIAS
    .word s_PATH, hd_PATH
    .word s_HISTORY, hd_HISTORY
    .word s_THEME, hd_THEME
    .word s_COLOR, hd_COLOR
    .word s_FG, hd_FG
    .word s_BG, hd_BG
    .word s_BANNER, hd_BANNER
    .word s_BOX, hd_BOX
    .word s_FILL, hd_FILL
    .word s_PROGRESS, hd_PROGRESS
    .word s_SPINNER, hd_SPINNER
    .word s_TEST, hd_TEST
    .word s_DIR, hd_DIR
    .word s_TYPE, hd_TYPE
    .word s_COPY, hd_COPY
    .word s_DEL, hd_DEL
    .word s_MKDIR, hd_MKDIR
    .word s_RMDIR, hd_RMDIR
    .word s_RENAME, hd_RENAME
    .word s_VOL, hd_VOL
    .word s_CHKDSK, hd_CHKDSK
    .word s_FORMAT, hd_FORMAT
    .word s_FILES, hd_FILES
    .word s_RESETCFG, hd_RESETCFG
    .word s_SETUP, hd_SETUP
    .word s_WORK, hd_WORK
    .word s_APPEND, hd_APPEND
    .word s_SAVE, hd_SAVE
    .word s_AUTOSAVE, hd_AUTOSAVE
    .word 0, 0

hd_HELP: .asciz "HELP [COMMAND] - Show the command index or help for one command.\r\n"
hd_VER: .asciz "VER - Display the CoreDOS version number.\r\n"
hd_INFO: .asciz "INFO - Display a short system and build summary.\r\n"
hd_CLS: .asciz "CLS - Clear the text screen and move the cursor to the top-left.\r\n"
hd_ECHO: .asciz "ECHO <TEXT> - Print the text you provide.\r\n"
hd_PROMPT: .asciz "PROMPT [TEXT] - Set the session prompt, or show it when omitted.\r\n"
hd_PAUSE: .asciz "PAUSE - Wait until a key is pressed.\r\n"
hd_WAIT: .asciz "WAIT - Pause for approximately one second.\r\n"
hd_REBOOT: .asciz "REBOOT - Restart the machine using the BIOS reboot service.\r\n"
hd_EXIT: .asciz "EXIT - Halt the CPU. Reset the VM to start again.\r\n"
hd_HALT: .asciz "HALT - Halt the CPU. Reset the VM to start again.\r\n"
hd_MODE: .asciz "MODE - Switch the display to 80-column, 25-row text mode.\r\n"
hd_BEEP: .asciz "BEEP - Play a short tone through the PC speaker.\r\n"
hd_DATE: .asciz "DATE - Read and display the date from the BIOS real-time clock.\r\n"
hd_TIME: .asciz "TIME - Read and display the time from the BIOS real-time clock.\r\n"
hd_TICKS: .asciz "TICKS - Display the BIOS timer tick counter.\r\n"
hd_MEM: .asciz "MEM - Display conventional memory reported by the BIOS, in KB.\r\n"
hd_PART: .asciz "PART - Report the current disk/filesystem support status.\r\n"
hd_DRIVES: .asciz "DRIVES - Check whether the first BIOS hard disk is present.\r\n"
hd_BIOS: .asciz "BIOS - List the BIOS services used by this CoreDOS build.\r\n"
hd_VIDEO: .asciz "VIDEO - Display the current BIOS video mode number.\r\n"
hd_CPU: .asciz "CPU - Display the CPU execution-mode information known to this build.\r\n"
hd_KEYBOARD: .asciz "KEYBOARD - Describe the BIOS keyboard input method.\r\n"
hd_ADD: .asciz "ADD <A> <B> - Add two unsigned decimal integers.\r\n"
hd_SUB: .asciz "SUB <A> <B> - Subtract B from A using 16-bit integer arithmetic.\r\n"
hd_MUL: .asciz "MUL <A> <B> - Multiply two unsigned decimal integers.\r\n"
hd_DIV: .asciz "DIV <A> <B> - Divide A by B and display the integer quotient.\r\n"
hd_MOD: .asciz "MOD <A> <B> - Divide A by B and display the remainder.\r\n"
hd_INC: .asciz "INC <N> - Increase an unsigned integer by one.\r\n"
hd_DECR: .asciz "DECR <N> - Decrease an unsigned integer by one.\r\n"
hd_NEG: .asciz "NEG <N> - Negate a 16-bit integer using two's-complement arithmetic.\r\n"
hd_ABS: .asciz "ABS <N> - Display the absolute value of a 16-bit integer.\r\n"
hd_SQUARE: .asciz "SQUARE <N> - Multiply a number by itself.\r\n"
hd_DOUBLE: .asciz "DOUBLE <N> - Multiply a number by two.\r\n"
hd_HALF: .asciz "HALF <N> - Divide a number by two, dropping any remainder.\r\n"
hd_MAX: .asciz "MAX <A> <B> - Display the larger of two unsigned integers.\r\n"
hd_MIN: .asciz "MIN <A> <B> - Display the smaller of two unsigned integers.\r\n"
hd_AVG: .asciz "AVG <A> <B> - Display the integer average of two values.\r\n"
hd_AND: .asciz "AND <A> <B> - Perform a bitwise AND operation.\r\n"
hd_OR: .asciz "OR <A> <B> - Perform a bitwise OR operation.\r\n"
hd_XOR: .asciz "XOR <A> <B> - Perform a bitwise exclusive-OR operation.\r\n"
hd_NOT: .asciz "NOT <N> - Invert all 16 bits of a number.\r\n"
hd_SHL: .asciz "SHL <N> <BITS> - Shift a 16-bit value left.\r\n"
hd_SHR: .asciz "SHR <N> <BITS> - Shift a 16-bit value right.\r\n"
hd_HEX: .asciz "HEX <N> - Display a number in four-digit hexadecimal.\r\n"
hd_DEC: .asciz "DEC <N> - Display a number in decimal.\r\n"
hd_BIN: .asciz "BIN <N> - Display a number as 16 binary digits.\r\n"
hd_OCT: .asciz "OCT <N> - Display a number in six-digit octal.\r\n"
hd_RANDOM: .asciz "RANDOM - Generate a value based on the BIOS timer counter.\r\n"
hd_ROOT: .asciz "ROOT <N> - Calculate the integer square root.\r\n"
hd_LEN: .asciz "LEN <TEXT> - Count the characters in a string.\r\n"
hd_UPPER: .asciz "UPPER <TEXT> - Convert lowercase ASCII letters to uppercase.\r\n"
hd_LOWER: .asciz "LOWER <TEXT> - Convert uppercase ASCII letters to lowercase.\r\n"
hd_REVERSE: .asciz "REVERSE <TEXT> - Print the text in reverse character order.\r\n"
hd_ROT13: .asciz "ROT13 <TEXT> - Apply the ROT13 letter substitution.\r\n"
hd_FIRST: .asciz "FIRST <TEXT> - Print the first character of the text.\r\n"
hd_LAST: .asciz "LAST <TEXT> - Print the last character of the text.\r\n"
hd_COUNT: .asciz "COUNT <TEXT> - Count the characters in a string (same as LEN).\r\n"
hd_REPEAT: .asciz "REPEAT <TEXT> - Print the supplied text once.\r\n"
hd_CHAR: .asciz "CHAR <N> - Output the character for an ASCII code from 0 to 255.\r\n"
hd_SPACE: .asciz "SPACE <N> - Print up to 80 space characters.\r\n"
hd_TAB: .asciz "TAB - Output a tab-like space.\r\n"
hd_NL: .asciz "NL - Print a new line.\r\n"
hd_PREFIX: .asciz "PREFIX <TEXT> - Print the first character of the supplied text.\r\n"
hd_SUFFIX: .asciz "SUFFIX <TEXT> - Print the final character of the text.\r\n"
hd_TRIM: .asciz "TRIM <TEXT> - Remove leading spaces and print the remaining text.\r\n"
hd_COMPARE: .asciz "COMPARE <TEXT1> <TEXT2> - Compare two strings for an exact match.\r\n"
hd_HASH: .asciz "HASH <TEXT> - Add the ASCII values of the text characters.\r\n"
hd_ASCII: .asciz "ASCII - Print the visible ASCII character range (32 through 126).\r\n"
hd_SUBSTR: .asciz "SUBSTR <START> <LENGTH> <TEXT> - Print a slice of the text.\r\n"
hd_CONFIG: .asciz "CONFIG - Show the configuration features available in this build.\r\n"
hd_SET: .asciz "SET - Reserved; named variable assignment is not implemented yet.\r\n"
hd_VARS: .asciz "VARS - Display the current prompt value; named variables are absent.\r\n"
hd_UNSET: .asciz "UNSET <NAME> - Reserved; named variables are not implemented yet.\r\n"
hd_ALIAS: .asciz "ALIAS <NAME> <COMMAND> - Reserved; command aliases are not implemented.\r\n"
hd_ALIASES: .asciz "ALIASES - List configured aliases; alias storage is not implemented.\r\n"
hd_UNALIAS: .asciz "UNALIAS <NAME> - Reserved; alias removal is not implemented yet.\r\n"
hd_PATH: .asciz "PATH - Display the illustrative command search path (not a file searcher).\r\n"
hd_HISTORY: .asciz "HISTORY - Command history storage is not implemented in this build.\r\n"
hd_THEME: .asciz "THEME - Describe the current text theme and SETUP customization.\r\n"
hd_COLOR: .asciz "COLOR - Reserved; direct color configuration is not implemented here.\r\n"
hd_FG: .asciz "FG <COLOR> - Reserved; use SETUP to change the session foreground color.\r\n"
hd_BG: .asciz "BG <COLOR> - Reserved; use SETUP to change the session background color.\r\n"
hd_BANNER: .asciz "BANNER - Print the CoreDOS startup banner.\r\n"
hd_BOX: .asciz "BOX - Print a sample text box.\r\n"
hd_FILL: .asciz "FILL <N> - Print up to 80 hash (#) characters.\r\n"
hd_PROGRESS: .asciz "PROGRESS - Display a sample completed progress bar.\r\n"
hd_SPINNER: .asciz "SPINNER - Print the boot-style spinner characters once.\r\n"
hd_TEST: .asciz "TEST - Display the basic shell/BIOS self-test status message.\r\n"
hd_DIR: .asciz "DIR - List files and folders in the FAT16 root directory.\r\n"
hd_TYPE: .asciz "TYPE <FILE> - Display a text file from the FAT16 root directory.\r\n"
hd_COPY: .asciz "COPY <SOURCE> <DEST> - Not available yet: FAT16 file copying is not implemented.\r\n"
hd_DEL: .asciz "DEL <FILE> - Not available yet: FAT16 file deletion is not implemented.\r\n"
hd_MKDIR: .asciz "MKDIR <NAME> - Not available yet: FAT16 directory creation is not implemented.\r\n"
hd_RMDIR: .asciz "RMDIR <NAME> - Not available yet: FAT16 directory removal is not implemented.\r\n"
hd_RENAME: .asciz "RENAME <OLD> <NEW> - Not available yet: FAT16 renaming is not implemented.\r\n"
hd_VOL: .asciz "VOL - Display the mounted FAT16 volume label.\r\n"
hd_CHKDSK: .asciz "CHKDSK - Check basic FAT16 boot and allocation-table metadata.\r\n"
hd_FORMAT: .asciz "FORMAT <DRIVE> - Not available yet: FAT16 formatting is not implemented.\r\n"
hd_FILES: .asciz "FILES - Not available yet: FAT16 file enumeration is not implemented.\r\n"
hd_RESETCFG: .asciz "RESETCFG - Restore the default prompt for the current session.\r\n"
hd_SETUP: .asciz "SETUP - Open the CoreDOS Setup Utility for prompt and text colors.\r\n"
hd_WORK: .asciz "WORK [TEXT] - View or replace the persistent WORK.TXT workspace.\r\n"
hd_APPEND: .asciz "APPEND <TEXT> - Add text to the end of WORK.TXT.\r\n"
hd_SAVE: .asciz "SAVE - Immediately write WORK.TXT to the FAT16 volume.\r\n"
hd_AUTOSAVE: .asciz "AUTOSAVE [ON|OFF] - Save changed work every two minutes.\r\n"

prompt_buf: .asciz "~ # "
.space 26
cmd_buf: .space 128
work_buf: .space 4096
work_len: .word 0
work_remaining: .word 0
work_chunk: .word 0
work_offset: .word 0
work_io_lba: .long 0
work_sector_count: .byte 0
work_valid: .byte 0
work_dirty: .byte 0
autosave_enabled: .byte 1
autosave_last_ok: .byte 1
autosave_last_lo: .word 0
autosave_last_hi: .word 0
arg_ptr: .word 0
help_arg: .word 0
num1: .word 0
num2: .word 0
wait_target: .word 0
last_char: .byte 0
boot_drive: .byte 0
text_attr: .byte 0x07
panic_mode: .byte 0
panic_flash_count: .byte 0
panic_phase: .byte 0
e820_buffer: .space 24
speaker_saved_port61: .byte 0
mouse_enabled: .byte 0
mouse_drawn: .byte 0
mouse_packet_index: .byte 0
mouse_packet: .space 3
mouse_controller_byte: .byte 0
mouse_queue_head: .byte 0
mouse_queue_tail: .byte 0
mouse_queue: .space 32
mouse_x: .word 40
mouse_y: .word 12
mouse_saved_char: .byte 0
mouse_saved_attr: .byte 0
saved_sp: .word 0
fs_valid: .byte 0
fs_spc: .byte 0
fs_cluster_secs_left: .byte 0
fs_volume_start: .long 0
fs_fat_start: .long 0
fs_root_start: .long 0
fs_data_start: .long 0
fs_scan_lba: .long 0
fs_tmp_lba: .long 0
fs_root_sectors: .word 0
fs_found_ptr: .word 0
fs_current_cluster: .word 0
fs_fat_offset: .word 0
fs_bytes_left: .long 0
fs_target_name: .space 11
fs_dap:
    .byte 0x10, 0
    .word 1
    .word 0x5000
    .word 0
    .long 0
    .long 0
setup_dap:
    .byte 0x10, 0
    .word 4
    .word 0x0100
    .word 0x1000
    .long 0
    .long 0

# 106 command names; each entry = string pointer, handler ID.
handler_table:
    .word cmd_help, cmd_ver, cmd_cls, cmd_echo, cmd_prompt
    .word cmd_pause, cmd_wait, cmd_reboot, cmd_halt, cmd_mode
    .word cmd_beep, cmd_date, cmd_time, cmd_ticks, cmd_mem
    .word cmd_info, cmd_part, cmd_drives, cmd_bios, cmd_video
    .word cmd_cpu, cmd_keyboard, cmd_add, cmd_sub, cmd_mul
    .word cmd_div, cmd_mod, cmd_inc, cmd_decnum, cmd_neg
    .word cmd_abs, cmd_square, cmd_double, cmd_half, cmd_max
    .word cmd_min, cmd_avg, cmd_and, cmd_or, cmd_xor
    .word cmd_not, cmd_shl, cmd_shr, cmd_hex, cmd_dec
    .word cmd_bin, cmd_oct, cmd_random, cmd_root, cmd_len
    .word cmd_upper, cmd_lower, cmd_reverse, cmd_rot13, cmd_first
    .word cmd_last, cmd_count, cmd_repeat, cmd_char, cmd_space
    .word cmd_tab, cmd_nl, cmd_prefix, cmd_suffix, cmd_trim
    .word cmd_compare, cmd_hash, cmd_ascii, cmd_substr, cmd_config
    .word cmd_set, cmd_vars, cmd_unset, cmd_alias, cmd_aliases
    .word cmd_unalias, cmd_path, cmd_history, cmd_theme, cmd_color
    .word cmd_fg, cmd_bg, cmd_banner, cmd_box, cmd_fill
    .word cmd_progress, cmd_spinner, cmd_test, cmd_dir, cmd_type
    .word cmd_copy, cmd_del, cmd_mkdir, cmd_rmdir, cmd_rename
    .word cmd_vol, cmd_chkdsk, cmd_format, cmd_files, cmd_resetcfg
    .word cmd_setup, cmd_work, cmd_append, cmd_save, cmd_autosave

command_table:
    .word s_HELP; .byte 1
    .word s_VER; .byte 2
    .word s_INFO; .byte 16
    .word s_CLS; .byte 3
    .word s_ECHO; .byte 4
    .word s_PROMPT; .byte 5
    .word s_PAUSE; .byte 6
    .word s_WAIT; .byte 7
    .word s_REBOOT; .byte 8
    .word s_EXIT; .byte 9
    .word s_HALT; .byte 9
    .word s_MODE; .byte 10
    .word s_BEEP; .byte 11
    .word s_DATE; .byte 12
    .word s_TIME; .byte 13
    .word s_TICKS; .byte 14
    .word s_MEM; .byte 15
    .word s_PART; .byte 17
    .word s_DRIVES; .byte 18
    .word s_BIOS; .byte 19
    .word s_VIDEO; .byte 20
    .word s_CPU; .byte 21
    .word s_KEYBOARD; .byte 22
    .word s_ADD; .byte 23
    .word s_SUB; .byte 24
    .word s_MUL; .byte 25
    .word s_DIV; .byte 26
    .word s_MOD; .byte 27
    .word s_INC; .byte 28
    .word s_DECR; .byte 29
    .word s_NEG; .byte 30
    .word s_ABS; .byte 31
    .word s_SQUARE; .byte 32
    .word s_DOUBLE; .byte 33
    .word s_HALF; .byte 34
    .word s_MAX; .byte 35
    .word s_MIN; .byte 36
    .word s_AVG; .byte 37
    .word s_AND; .byte 38
    .word s_OR; .byte 39
    .word s_XOR; .byte 40
    .word s_NOT; .byte 41
    .word s_SHL; .byte 42
    .word s_SHR; .byte 43
    .word s_HEX; .byte 44
    .word s_DEC; .byte 45
    .word s_BIN; .byte 46
    .word s_OCT; .byte 47
    .word s_RANDOM; .byte 48
    .word s_ROOT; .byte 49
    .word s_LEN; .byte 50
    .word s_UPPER; .byte 51
    .word s_LOWER; .byte 52
    .word s_REVERSE; .byte 53
    .word s_ROT13; .byte 54
    .word s_FIRST; .byte 55
    .word s_LAST; .byte 56
    .word s_COUNT; .byte 57
    .word s_REPEAT; .byte 58
    .word s_CHAR; .byte 59
    .word s_SPACE; .byte 60
    .word s_TAB; .byte 61
    .word s_NL; .byte 62
    .word s_PREFIX; .byte 63
    .word s_SUFFIX; .byte 64
    .word s_TRIM; .byte 65
    .word s_COMPARE; .byte 66
    .word s_HASH; .byte 67
    .word s_ASCII; .byte 68
    .word s_SUBSTR; .byte 69
    .word s_CONFIG; .byte 70
    .word s_SET; .byte 71
    .word s_VARS; .byte 72
    .word s_UNSET; .byte 73
    .word s_ALIAS; .byte 74
    .word s_ALIASES; .byte 75
    .word s_UNALIAS; .byte 76
    .word s_PATH; .byte 77
    .word s_HISTORY; .byte 78
    .word s_THEME; .byte 79
    .word s_COLOR; .byte 80
    .word s_FG; .byte 81
    .word s_BG; .byte 82
    .word s_BANNER; .byte 83
    .word s_BOX; .byte 84
    .word s_FILL; .byte 85
    .word s_PROGRESS; .byte 86
    .word s_SPINNER; .byte 87
    .word s_TEST; .byte 88
    .word s_DIR; .byte 89
    .word s_TYPE; .byte 90
    .word s_COPY; .byte 91
    .word s_DEL; .byte 92
    .word s_MKDIR; .byte 93
    .word s_RMDIR; .byte 94
    .word s_RENAME; .byte 95
    .word s_VOL; .byte 96
    .word s_CHKDSK; .byte 97
    .word s_FORMAT; .byte 98
    .word s_FILES; .byte 99
    .word s_RESETCFG; .byte 100
    .word s_SETUP; .byte 101
    .word s_WORK; .byte 102
    .word s_APPEND; .byte 103
    .word s_SAVE; .byte 104
    .word s_AUTOSAVE; .byte 105
    .word 0

s_HELP: .asciz "HELP"
s_COMMANDS: .asciz "COMMANDS"
s_VER: .asciz "VER"
s_VERSION: .asciz "VERSION"
s_ABOUT: .asciz "ABOUT"
s_INFO: .asciz "INFO"
s_SYSINFO: .asciz "SYSINFO"
s_STATUS: .asciz "STATUS"
s_CLS: .asciz "CLS"
s_CLEAR: .asciz "CLEAR"
s_ECHO: .asciz "ECHO"
s_PROMPT: .asciz "PROMPT"
s_PAUSE: .asciz "PAUSE"
s_KEY: .asciz "KEY"
s_WAIT: .asciz "WAIT"
s_REBOOT: .asciz "REBOOT"
s_EXIT: .asciz "EXIT"
s_HALT: .asciz "HALT"
s_MODE: .asciz "MODE"
s_BEEP: .asciz "BEEP"
s_SOUND: .asciz "SOUND"
s_DATE: .asciz "DATE"
s_TIME: .asciz "TIME"
s_CLOCK: .asciz "CLOCK"
s_TICKS: .asciz "TICKS"
s_UPTIME: .asciz "UPTIME"
s_MEM: .asciz "MEM"
s_MEMORY: .asciz "MEMORY"
s_PART: .asciz "PART"
s_DISK: .asciz "DISK"
s_DRIVES: .asciz "DRIVES"
s_DRIVE: .asciz "DRIVE"
s_BIOS: .asciz "BIOS"
s_VIDEO: .asciz "VIDEO"
s_CPU: .asciz "CPU"
s_KEYBOARD: .asciz "KEYBOARD"
s_ADD: .asciz "ADD"
s_CALC: .asciz "CALC"
s_SUB: .asciz "SUB"
s_MUL: .asciz "MUL"
s_DIV: .asciz "DIV"
s_MOD: .asciz "MOD"
s_INC: .asciz "INC"
s_DECR: .asciz "DECR"
s_NEG: .asciz "NEG"
s_ABS: .asciz "ABS"
s_SQUARE: .asciz "SQUARE"
s_DOUBLE: .asciz "DOUBLE"
s_HALF: .asciz "HALF"
s_MAX: .asciz "MAX"
s_MIN: .asciz "MIN"
s_AVG: .asciz "AVG"
s_AND: .asciz "AND"
s_OR: .asciz "OR"
s_XOR: .asciz "XOR"
s_NOT: .asciz "NOT"
s_SHL: .asciz "SHL"
s_SHR: .asciz "SHR"
s_HEX: .asciz "HEX"
s_DEC: .asciz "DEC"
s_BIN: .asciz "BIN"
s_OCT: .asciz "OCT"
s_RANDOM: .asciz "RANDOM"
s_ROOT: .asciz "ROOT"
s_LEN: .asciz "LEN"
s_UPPER: .asciz "UPPER"
s_LOWER: .asciz "LOWER"
s_REVERSE: .asciz "REVERSE"
s_ROT13: .asciz "ROT13"
s_FIRST: .asciz "FIRST"
s_LAST: .asciz "LAST"
s_COUNT: .asciz "COUNT"
s_REPEAT: .asciz "REPEAT"
s_CHAR: .asciz "CHAR"
s_SPACE: .asciz "SPACE"
s_TAB: .asciz "TAB"
s_NL: .asciz "NL"
s_PREFIX: .asciz "PREFIX"
s_SUFFIX: .asciz "SUFFIX"
s_TRIM: .asciz "TRIM"
s_COMPARE: .asciz "COMPARE"
s_HASH: .asciz "HASH"
s_ASCII: .asciz "ASCII"
s_SUBSTR: .asciz "SUBSTR"
s_CONFIG: .asciz "CONFIG"
s_SET: .asciz "SET"
s_VARS: .asciz "VARS"
s_UNSET: .asciz "UNSET"
s_ALIAS: .asciz "ALIAS"
s_ALIASES: .asciz "ALIASES"
s_UNALIAS: .asciz "UNALIAS"
s_PATH: .asciz "PATH"
s_HISTORY: .asciz "HISTORY"
s_THEME: .asciz "THEME"
s_COLOR: .asciz "COLOR"
s_FG: .asciz "FG"
s_BG: .asciz "BG"
s_BANNER: .asciz "BANNER"
s_BOX: .asciz "BOX"
s_FILL: .asciz "FILL"
s_PROGRESS: .asciz "PROGRESS"
s_SPINNER: .asciz "SPINNER"
s_TEST: .asciz "TEST"
s_DIR: .asciz "DIR"
s_TYPE: .asciz "TYPE"
s_COPY: .asciz "COPY"
s_DEL: .asciz "DEL"
s_MKDIR: .asciz "MKDIR"
s_RMDIR: .asciz "RMDIR"
s_RENAME: .asciz "RENAME"
s_VOL: .asciz "VOL"
s_CHKDSK: .asciz "CHKDSK"
s_FORMAT: .asciz "FORMAT"
s_FILES: .asciz "FILES"
s_RESETCFG: .asciz "RESETCFG"
s_SETUP: .asciz "SETUP"
s_WORK: .asciz "WORK"
s_APPEND: .asciz "APPEND"
s_SAVE: .asciz "SAVE"
s_AUTOSAVE: .asciz "AUTOSAVE"
