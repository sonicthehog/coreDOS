from pathlib import Path
import struct, re, hashlib
W=Path(__file__).resolve().parent
OUT=W.parent
img=(OUT/'CoreDOS-2.10-600MB-FAT16.img').read_bytes()
iso=(OUT/'CoreDOS-2.10-600MB-FAT16.iso').read_bytes()
SECTOR=512; BLK=2048
# MBR checks
assert img[510:512]==b'\x55\xaa'
pe=img[446:462]
assert pe[0]==0x80 and pe[4]==0x06
start=struct.unpack_from('<I',pe,8)[0]
length=struct.unpack_from('<I',pe,12)[0]
assert (start,length)==(2048,1169827)
# BPB checks
vbr=img[start*SECTOR:(start+1)*SECTOR]
assert vbr[510:512]==b'\x55\xaa'
bps=struct.unpack_from('<H',vbr,11)[0]
spc=vbr[13]
reserved=struct.unpack_from('<H',vbr,14)[0]
nfats=vbr[16]
rootentries=struct.unpack_from('<H',vbr,17)[0]
spf=struct.unpack_from('<H',vbr,22)[0]
hidden=struct.unpack_from('<I',vbr,28)[0]
total=struct.unpack_from('<I',vbr,32)[0]
assert (bps,spc,reserved,nfats,rootentries,spf,hidden,total)==(512,32,56,2,512,143,2048,1169827)
rootsecs=rootentries*32//bps
fat1=start+reserved
fat2=fat1+spf
root=fat2+spf
data=root+rootsecs
clusters=(total-reserved-nfats*spf-rootsecs)//spc
assert 4085<=clusters<=65524
# FAT chain and duplicate tables
f1=img[fat1*SECTOR:(fat1+spf)*SECTOR]
f2=img[fat2*SECTOR:(fat2+spf)*SECTOR]
assert f1==f2
vals=[struct.unpack_from('<H',f1,n*2)[0] for n in range(7)]
assert vals[:7]==[0xfff8,0xffff,3,4,5,0xffff,0xffff], vals
# Root entries
rootbuf=img[root*SECTOR:(root+rootsecs)*SECTOR]
assert rootbuf[:11]==b'COREDOS    '
assert rootbuf[32:43]==b'WORK    TXT'
assert rootbuf[43]==0x20 and struct.unpack_from('<H',rootbuf,32+26)[0]==2
assert rootbuf[64:75]==b'README  TXT'
# Kernel and SETUP locations
kernel=(W/'minidos2-fat16.bin').read_bytes()
setup=(W/'SETUP.COM').read_bytes()
assert len(kernel)<=48*SECTOR
assert img[start*SECTOR+SECTOR:start*SECTOR+SECTOR+len(kernel)]==kernel
assert img[start*SECTOR+52*SECTOR:start*SECTOR+52*SECTOR+len(setup)]==setup
# ISO volume descriptors and boot catalog
assert iso[16*BLK+1:16*BLK+6]==b'CD001' and iso[16*BLK]==1
assert iso[17*BLK+1:17*BLK+6]==b'CD001' and iso[17*BLK]==0
assert iso[18*BLK]==255
cat=iso[19*BLK:20*BLK]
assert sum(struct.unpack('<16H',cat[:32]))%65536==0
entry=cat[32:64]
assert entry[0]==0x88 and entry[1]==4 and entry[4]==6
image_lba=struct.unpack_from('<I',entry,8)[0]
assert image_lba==23
assert iso[image_lba*BLK:image_lba*BLK+len(img)]==img
# Registered command / help table count
src=(W/'minidos2-fat16.S').read_text()
ct=src.split('command_table:',1)[1].split('\ns_HELP:',1)[0]
commands=re.findall(r'\.word\s+s_([A-Z0-9_]+);\s*\.byte\s+(\d+)',ct)
assert len(commands)==106
assert sorted(set(int(n) for _,n in commands))==list(range(1,106)) and len(commands)==106
hd=src.split('help_detail_table:',1)[1].split('\nprompt_buf:',1)[0]
details=re.findall(r'\.word s_([A-Z0-9_]+), hd_',hd)
assert len(details)==106 and set(details)=={name for name,_ in commands}
assert 'cmp ax, 2184' in src and 'mov ah, 0x43' in src
# Startup behavior: typewriter welcome, instant BIOS-string prompt, Linux-like prompt text.
assert 'mov si, OFFSET welcome_text\n    call typewriter_puts' in src
assert 'mov si, OFFSET prompt_buf\n    call puts_fast' in src
assert 'welcome_text: .asciz "Welcome to CoreDOS!\\r\\n"' in src
assert 'default_prompt: .asciz "~ # "' in src and 'prompt_buf: .asciz "~ # "' in src
assert 'add bx, 1' in src and 'mov ah, 0x13' in src
typewriter=src.split('typewriter_puts:',1)[1].split('typewriter_done:',1)[0]
assert 'call cmd_beep' in typewriter and 'typewriter_no_beep:' in typewriter
beep=src.split('cmd_beep:',1)[1].split('cmd_date:',1)[0]
assert 'out 0x43, al' in beep and 'out 0x42, al' in beep
assert 'beep_wait_tick:' in beep and 'int 0x1a' in beep
assert 'speaker_saved_port61' in src
# Low-memory startup check and slow flashing panic screen.
assert 'call check_ram_limits' in src and 'je high_ram_panic' in src
assert 'mov ax, 0xe801' in src and 'mov ah, 0x88' in src
assert 'cmp ax, 15360' in src and 'cmp ax, 768' in src
assert 'check_ram_e820_high:' in src and 'mov eax, 0xe820' in src
assert 'cmp eax, 0x04000000' in src and 'high_ram_panic:' in src
assert 'low_ram_text: .asciz' in src and 'low_ram_english_text: .asciz \"Your pc does not have enough ram you need 16 MB or up to run CoreDOS\\r\\n\"' in src
assert 'high_ram_text: .asciz \"0000x1000' in src
assert 'you have too much ram you should have under 64 MB and over 16 MB' in src
assert '000000000000000000000000000\\r\\n' in src
binary_warning = ' '.join(f'{b:08b}' for b in b'Your pc does not have enough ram you need 16 MB or up to run CoreDOS')
assert f'low_ram_text: .asciz \"{binary_warning}\\r\\n\"' in src
assert bytes(int(group, 2) for group in binary_warning.split()).decode() == 'Your pc does not have enough ram you need 16 MB or up to run CoreDOS'
assert 'call typewriter_puts      # Show the exact binary warning first.' in src
assert 'call typewriter_puts      # Keep the English translation as requested.' in src
assert 'call panic_flash' in src
assert 'mov byte ptr [text_attr], 0x1f' in src
assert 'mov byte ptr [text_attr], 0x71' in src
assert 'add bx, 8' in src
assert 'panic_flash_loop:' in src and 'mov cx, 2000' in src
assert 'mouse_irq_handler:' in src and 'mov al, 0xf4' in src
assert 'mouse_poll:' in src and 'mouse_draw:' in src and 'mouse_restore:' in src
assert 'mouse_status_ok:' in src and 'mouse_status_missing_text:' in src
print('STATIC VALIDATION PASSED')
print(f'Raw disk: {len(img)} bytes (600 MB decimal); ISO: {len(iso)} bytes')
print(f'FAT16: {clusters} clusters; 16 KiB clusters; partition type 0x06; WORK.TXT chain 2->3->4->5')
print(f'Kernel: {len(kernel)} bytes, {((len(kernel)+511)//512)} sectors loaded within 48-sector window')
print(f'Autosave: 2184 BIOS ticks (~2 min), 4 KiB workspace, reboot/halt save hooks')
print(f'Commands/help: {len(commands)} registered and {len(details)} individually documented')
print('ISO El Torito: hard-disk emulation, system type 0x06, image RBA', image_lba)
print('Runtime BIOS test: NOT PERFORMED (no BIOS emulator available)')

# Fixed VHD footer and embedded raw image.
vhd=(OUT/'CoreDOS-2.10-600MB-FAT16.vhd').read_bytes()
assert len(vhd)==len(img)+512 and vhd[:len(img)]==img
vf=vhd[-512:]
assert len(img)==600_000_000
assert len(iso)>len(img) and len(iso)<len(img)+100_000
assert vf[:8]==b'conectix' and struct.unpack_from('>I',vf,60)[0]==2
assert struct.unpack_from('>Q',vf,48)[0]==len(img)
assert struct.unpack_from('>I',vf,64)[0]==((~sum(vf[:64]+vf[68:]))&0xffffffff)
