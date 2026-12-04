import hashlib
import shutil
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile
import vitis

root = Path.cwd()
xsa = root / 'zed.xsa'
bit = root / 'zed.bit'
required = {'PCW_SD0_PERIPHERAL_ENABLE': '1', 'PCW_SD0_SD0_IO': 'MIO 40 .. 45',
    'PCW_DDR_RAM_HIGHADDR': '0x1FFFFFFF', 'PCW_UIPARAM_DDR_PARTNO': 'MT41J128M16 HA-15E',
    'PCW_UART1_UART1_IO': 'MIO 48 .. 49'}
with ZipFile(xsa) as z:
    def member(suffix):
        names = [n for n in z.namelist() if n.endswith(suffix)]
        assert len(names) == 1, (suffix, names)
        return z.read(names[0])
    assert member('.bit') == bit.read_bytes(), 'zed.bit is not the bitstream in zed.xsa'
    hwh = ET.fromstring(member('sys.hwh'))
    ps = [m for m in hwh.iter('MODULE') if m.get('MODTYPE') == 'processing_system7']
    assert len(ps) == 1, 'expected one PS7'
    params = {p.get('NAME'):p.get('VALUE') for p in ps[0].iter('PARAMETER')}
    assert all(params[k] == v for k,v in required.items()), required
    init = {n: member(n) for n in ('ps7_init.c', 'ps7_init.h')}

client = vitis.create_client()
client.set_workspace(path=str(root / 'ws'))
platform = client.create_platform_component(name='zed', hw_design=str(xsa), os='standalone',
    cpu='ps7_cortexa9_0', no_boot_bsp=False, generate_dtb=False)
platform.build()
ws = root / 'ws/zed'
for name, data in init.items():
    assert (ws/'zynq_fsbl'/name).read_bytes() == data, 'FSBL source does not match XSA: '+name
    print('XSA/compiled project SHA256', name, hashlib.sha256(data).hexdigest())
assert (ws/'hw'/xsa.name).read_bytes() == xsa.read_bytes(), 'XSA changed during build'
elf = ws/'zynq_fsbl/build/fsbl.elf'
assert (ws/'export/zed/sw/boot/fsbl.elf').read_bytes() == elf.read_bytes(), 'stale export'
shutil.copyfile(elf, root/'fsbl.elf')
print('BOOT_FSBL_OK', required)

