from pathlib import Path
import struct, math

W = Path(__file__).resolve().parent
OUT = W.parent
img_path = OUT/'CoreDOS-2.10-600MB-FAT16.img'
img = img_path.read_bytes()
BLK = 2048
BOOT_CAT_LBA = 19
PATH_LBA = 20
ROOT_LBA = 22
IMG_LBA = 23
readme = b'''CoreDOS 2.10 - legacy BIOS edition\r\n\r\nBoot target: legacy BIOS via El Torito hard-disk emulation. Not UEFI bootable.\r\nThe ISO boots its embedded disk image; it does not install to another disk.\r\nDisk image capacity: exactly 600,000,000 bytes (600 MB decimal).\r\nThe embedded disk contains an MBR and one active FAT16 partition.\r\nFAT16 cluster size: 16 KiB (32 sectors per cluster).\r\n\r\nRAM policy: detected 16 MiB through 64 MiB is accepted; 32 MiB recommended.\r\nBelow 16 MiB: blue/white flashing panic types the binary warning and English\r\ntranslation slowly, with a PC-speaker beep on visible characters.\r\nAbove 64 MiB: blue/white flashing panic types the upper-RAM warning beginning\r\n0000x1000 and ending with the zero string. E801 is checked first; E820 is\r\nused as an upper-limit fallback if E801 is unavailable.\r\n\r\nBoot animation: | / - \\ for approximately five seconds, then key prompt.\r\nWelcome to CoreDOS! types at about 110 ms per character with a PC-speaker\r\nbeep per printable character. The ~ # prompt appears immediately.\r\n\r\nWORK <text> replaces WORK.TXT; APPEND adds text; WORK displays it; SAVE saves\r\nimmediately; AUTOSAVE controls periodic saves. Autosave is approximately every\r\ntwo minutes while the shell is idle. Workspace capacity is 4095 bytes.\r\nGeneral-purpose FAT16 file creation/deletion and subdirectory writes are not\r\nimplemented. The OS is an experimental 16-bit BIOS text shell, not a modern\r\ngraphical OS. Runtime boot and disk-write testing in VirtualBox is outstanding.\r\n'''

# Ensure the file extent starts exactly at a sector boundary and the ISO contains it contiguously.
img_blocks = math.ceil(len(img)/BLK)  # ISO extents are 2048-byte blocks; image file may end mid-block
readme_lba = IMG_LBA + img_blocks
iso_blocks = readme_lba + math.ceil(len(readme)/BLK)
iso = bytearray(iso_blocks*BLK)

def both16(n):
    return struct.pack('<H',n)+struct.pack('>H',n)
def both32(n):
    return struct.pack('<I',n)+struct.pack('>I',n)

def dir_record(extent, size, flags, ident):
    ident = bytes(ident)
    pad = 1 if len(ident) % 2 == 0 else 0
    length = 33 + len(ident) + pad
    r = bytearray(length)
    r[0] = length
    r[1] = 0
    r[2:10] = both32(extent)
    r[10:18] = both32(size)
    r[18:25] = bytes([126,12,24,12,0,0,0])  # 2026-12-24 12:00 UTC
    r[25] = flags
    r[26] = 0
    r[27] = 0
    r[28:32] = both16(1)
    r[32] = len(ident)
    r[33:33+len(ident)] = ident
    return r

# ISO9660 Primary Volume Descriptor at LBA 16.
pvd = bytearray(BLK)
pvd[0] = 1
pvd[1:6] = b'CD001'
pvd[6] = 1
pvd[8:40] = b'OPENAI'.ljust(32,b' ')
pvd[40:72] = b'COREDOS_FAT16_AUTOSAVE'.ljust(32,b' ')
pvd[80:88] = both32(iso_blocks)
pvd[120:124] = both16(1)
pvd[124:128] = both16(1)
pvd[128:132] = both16(BLK)
pvd[132:140] = both32(9)  # path table bytes
struct.pack_into('<I', pvd, 140, PATH_LBA)
struct.pack_into('<I', pvd, 144, 0)
pvd[148:152] = struct.pack('>I', PATH_LBA+1)
pvd[152:156] = struct.pack('>I', 0)
pvd[156:190] = dir_record(ROOT_LBA, BLK, 2, b'\x00')
pvd[881] = 1  # file structure version
iso[16*BLK:17*BLK] = pvd

# El Torito Boot Record Volume Descriptor at LBA 17.
br = bytearray(BLK)
br[0] = 0
br[1:6] = b'CD001'
br[6] = 1
br[7:39] = b'EL TORITO SPECIFICATION'.ljust(32,b' ')
br[39:71] = b'COREDOS FAT16 HARD DISK'.ljust(32,b' ')
struct.pack_into('<I', br, 71, BOOT_CAT_LBA)
iso[17*BLK:18*BLK] = br

# Volume descriptor terminator at LBA 18.
term = bytearray(BLK)
term[0] = 255
term[1:6] = b'CD001'
term[6] = 1
iso[18*BLK:19*BLK] = term

# El Torito boot catalog at LBA 19.
cat = bytearray(BLK)
validation = bytearray(32)
validation[0] = 1  # validation header ID
validation[1] = 0  # x86 platform
validation[4:28] = b'CoreDOS FAT16 boot catalog'.ljust(24,b' ')[:24]
validation[30:32] = b'\x55\xaa'
word_sum = sum(struct.unpack('<16H', validation)) & 0xffff
struct.pack_into('<H', validation, 28, (-word_sum) & 0xffff)
cat[:32] = validation
entry = bytearray(32)
entry[0] = 0x88  # bootable
entry[1] = 0x04  # hard-disk emulation
struct.pack_into('<H', entry, 2, 0)  # load segment, default
entry[4] = 0x06  # emulated disk partition system type FAT16
entry[5] = 0
struct.pack_into('<H', entry, 6, 1)
struct.pack_into('<I', entry, 8, IMG_LBA)
cat[32:64] = entry
iso[BOOT_CAT_LBA*BLK:BOOT_CAT_LBA*BLK+BLK] = cat

# Both-endian path table: one root entry, parent directory number 1.
path_l = bytes([1,0]) + struct.pack('<I',ROOT_LBA) + struct.pack('<H',1) + b'\x00'
path_m = bytes([1,0]) + struct.pack('>I',ROOT_LBA) + struct.pack('>H',1) + b'\x00'
assert len(path_l)==9 and len(path_m)==9
iso[PATH_LBA*BLK:PATH_LBA*BLK+9] = path_l
iso[(PATH_LBA+1)*BLK:(PATH_LBA+1)*BLK+9] = path_m

# Root directory, ISO9660 names with ;1 version suffix.
root = bytearray(BLK)
records = [
    dir_record(ROOT_LBA, BLK, 2, b'\x00'),
    dir_record(ROOT_LBA, BLK, 2, b'\x01'),
    dir_record(IMG_LBA, len(img), 0, b'COREDOS.IMG;1'),
    dir_record(readme_lba, len(readme), 0, b'README.TXT;1'),
]
pos=0
for r in records:
    root[pos:pos+len(r)] = r
    pos += len(r)
assert pos < BLK
iso[ROOT_LBA*BLK:(ROOT_LBA+1)*BLK] = root

# Bootable raw hard-disk image stored as one contiguous ISO file extent.
img_off=IMG_LBA*BLK
iso[img_off:img_off+len(img)] = img
readme_off=readme_lba*BLK
iso[readme_off:readme_off+len(readme)] = readme

iso_path = OUT/'CoreDOS-2.10-600MB-FAT16.iso'
iso_path.write_bytes(iso)
print(f'Created {iso_path} ({len(iso)} bytes, {iso_blocks} ISO blocks)')
print(f'El Torito catalog LBA={BOOT_CAT_LBA}; hard-disk emulation image LBA={IMG_LBA}; image={len(img)} bytes')
print(f'ISO README extent={readme_lba}, bytes={len(readme)}')
