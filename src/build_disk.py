from pathlib import Path
import struct, datetime, math

W = Path(__file__).resolve().parent
OUT = W.parent
SECTOR = 512
DISK_SECTORS = 1171875           # 600,000,000 bytes (600 MB decimal)
PART_START = 2048               # 1 MiB alignment
PART_SECTORS = 1169827          # remainder after 1 MiB alignment gap
RESERVED = 56
FATS = 2
SECTORS_PER_FAT = 143
ROOT_ENTRIES = 512
SPC = 32                          # 16 KiB FAT16 clusters
ROOT_SECTORS = ROOT_ENTRIES * 32 // SECTOR
FAT_START = PART_START + RESERVED
ROOT_START = FAT_START + FATS * SECTORS_PER_FAT
DATA_START = ROOT_START + ROOT_SECTORS

assert DATA_START - PART_START == RESERVED + FATS * SECTORS_PER_FAT + ROOT_SECTORS
clusters = (PART_SECTORS - (RESERVED + FATS * SECTORS_PER_FAT + ROOT_SECTORS)) // SPC
assert 4085 <= clusters <= 65524, clusters

mbr_code = (W/'mbr.bin').read_bytes()
vbr = (W/'vbr.bin').read_bytes()
kernel = (W/'minidos2-fat16.bin').read_bytes()
setup = (W/'SETUP.COM').read_bytes()
assert len(mbr_code) <= 446
assert len(vbr) == 512 and vbr[510:512] == b'\x55\xaa'
assert len(kernel) <= 48*SECTOR, (len(kernel),48*SECTOR)
assert len(setup) <= 4*SECTOR

# Patch BPB geometry consistency and hidden sector count as fixed by VBR source.
assert struct.unpack_from('<H', vbr, 14)[0] == RESERVED
assert struct.unpack_from('<I', vbr, 28)[0] == PART_START
assert struct.unpack_from('<I', vbr, 32)[0] == PART_SECTORS

img = bytearray(DISK_SECTORS * SECTOR)
# MBR code area.
img[:len(mbr_code)] = mbr_code
# Single active FAT16 partition entry.
entry = bytearray(16)
entry[0] = 0x80
entry[1:4] = b'\xfe\xff\xff'     # saturated CHS start
entry[4] = 0x06                   # FAT16, >=32 MiB
entry[5:8] = b'\xfe\xff\xff'     # saturated CHS end
struct.pack_into('<I', entry, 8, PART_START)
struct.pack_into('<I', entry, 12, PART_SECTORS)
img[446:462] = entry
img[510:512] = b'\x55\xaa'

# FAT16 VBR at the first partition sector.
part_off = PART_START * SECTOR
img[part_off:part_off+SECTOR] = vbr

# CoreDOS shell: sectors 1..48 of the reserved area.
kern_off = part_off + SECTOR
img[kern_off:kern_off+len(kernel)] = kernel
# SETUP.COM: reserved sectors 52..55 (four sectors).
setup_off = part_off + 52*SECTOR
img[setup_off:setup_off+len(setup)] = setup

# Build both FAT copies. WORK.TXT owns clusters 2-5 (4 KiB); README.TXT owns 6.
fat = bytearray(SECTORS_PER_FAT * SECTOR)
struct.pack_into('<H', fat, 0, 0xFFF8)
struct.pack_into('<H', fat, 2, 0xFFFF)
for a,b in [(2,3),(3,4),(4,5)]:
    struct.pack_into('<H', fat, a*2, b)
struct.pack_into('<H', fat, 5*2, 0xFFFF)
struct.pack_into('<H', fat, 6*2, 0xFFFF)
for n in range(FATS):
    off = (FAT_START + n*SECTORS_PER_FAT) * SECTOR
    img[off:off+len(fat)] = fat

# FAT16 fixed root directory.
root = bytearray(ROOT_SECTORS * SECTOR)

def dos_datetime():
    # Reproducible valid FAT date/time (2026-12-24 12:00).
    d = ((2026-1980) << 9) | (12 << 5) | 24
    t = (12 << 11) | (0 << 5) | 0
    return d, t

def dirent(name11: bytes, attr: int, cluster: int, size: int):
    assert len(name11) == 11
    e = bytearray(32)
    e[:11] = name11
    e[11] = attr
    d,t = dos_datetime()
    struct.pack_into('<H', e, 14, t)  # creation time
    struct.pack_into('<H', e, 16, d)  # creation date
    struct.pack_into('<H', e, 18, d)  # access date
    struct.pack_into('<H', e, 22, t)  # write time
    struct.pack_into('<H', e, 24, d)  # write date
    struct.pack_into('<H', e, 26, cluster)
    struct.pack_into('<I', e, 28, size)
    return e

root[0:32] = dirent(b'COREDOS    ', 0x08, 0, 0)
root[32:64] = dirent(b'WORK    TXT', 0x20, 2, 0)
readme = (b'CoreDOS 2.10 FAT16 edition\r\n'
          b'WORK <text> replaces the persistent workspace.\r\n'
          b'APPEND <text> adds a line. WORK displays it.\r\n'
          b'SAVE writes WORK.TXT immediately.\r\n'
          b'AUTOSAVE ON|OFF controls two-minute autosaves.\r\n'
          b'REBOOT saves workspace before restarting.\r\n')
root[64:96] = dirent(b'README  TXT', 0x20, 6, len(readme))
root_off = ROOT_START * SECTOR
img[root_off:root_off+len(root)] = root

# Empty WORK.TXT allocation chain is preallocated and contiguous.
# README.TXT lives at cluster 6 (two sectors per cluster).
readme_cluster_lba = DATA_START + (6-2)*SPC
readme_off = readme_cluster_lba * SECTOR
img[readme_off:readme_off+len(readme)] = readme

# Validate metadata before writing.
assert img[510:512] == b'\x55\xaa'
assert img[part_off+510:part_off+512] == b'\x55\xaa'
assert struct.unpack_from('<H', img, FAT_START*SECTOR+4)[0] == 3
assert struct.unpack_from('<H', img, FAT_START*SECTOR+10)[0] == 0xFFFF
assert img[root_off+32:root_off+43] == b'WORK    TXT'

raw_path = OUT/'CoreDOS-2.10-600MB-FAT16.img'
raw_path.write_bytes(img)
assert len(img) == 600_000_000
print(f'Created {raw_path} ({len(img)} bytes; 600 MB decimal)')
print(f'FAT16: {clusters} clusters, {SPC} sectors/cluster ({SPC*SECTOR} bytes/cluster), {SECTORS_PER_FAT} sectors/FAT')
print(f'Partition LBA {PART_START}, length {PART_SECTORS}; FAT1 {FAT_START}; root {ROOT_START}; data {DATA_START}')
print(f'Kernel {len(kernel)} bytes / {(len(kernel)+SECTOR-1)//SECTOR} sectors, VBR loads 48 sectors')
print(f'SETUP.COM {len(setup)} bytes at reserved sectors 52-55')
