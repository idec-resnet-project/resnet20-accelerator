import hashlib
import shutil
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile
import vitis

# 빌드 스크립트가 만든 작업 폴더에서 XSA와 .bit를 짝으로 읽는다.
root = Path.cwd()
xsa = root / 'zed.xsa'
bit = root / 'zed.bit'
# SD0 핀, DDR 끝 주소·부품, UART1 핀이 이 보드용 PS 설정인지 대조할 기준이다.
required = {'PCW_SD0_PERIPHERAL_ENABLE': '1', 'PCW_SD0_SD0_IO': 'MIO 40 .. 45',
    'PCW_DDR_RAM_HIGHADDR': '0x1FFFFFFF', 'PCW_UIPARAM_DDR_PARTNO': 'MT41J128M16 HA-15E',
    'PCW_UART1_UART1_IO': 'MIO 48 .. 49'}
with ZipFile(xsa) as z:
    def member(suffix):
        # XSA는 ZIP이다. 경로 앞부분이 달라도 같은 이름의 파일은 정확히 하나여야 한다.
        names = [n for n in z.namelist() if n.endswith(suffix)]
        assert len(names) == 1, (suffix, names)
        return z.read(names[0])
    # 별도 .bit가 XSA에 들어 있는 것과 한 바이트라도 다르면 다른 하드웨어용 FSBL을 만들지 않는다.
    assert member('.bit') == bit.read_bytes(), 'zed.bit is not the bitstream in zed.xsa'
    hwh = ET.fromstring(member('sys.hwh'))
    # HWH에서 단 하나의 PS7만 골라야 다음 매개변수가 어느 PS의 설정인지 분명하다.
    ps = [m for m in hwh.iter('MODULE') if m.get('MODTYPE') == 'processing_system7']
    assert len(ps) == 1, 'expected one PS7'
    params = {p.get('NAME'):p.get('VALUE') for p in ps[0].iter('PARAMETER')}
    # 필수 설정값은 문자열까지 일치해야 하며 키가 빠져도 검사가 중단된다.
    assert all(params[k] == v for k,v in required.items()), required
    # 실제 FSBL 프로젝트에 복사된 PS 초기화 코드와 비교할 원본을 XSA에서 읽어 둔다.
    init = {n: member(n) for n in ('ps7_init.c', 'ps7_init.h')}
    (root / 'ps7_init.tcl').write_bytes(member('ps7_init.tcl'))  # JTAG uses this XSA's PS init.

client = vitis.create_client()
client.set_workspace(path=str(root / 'ws'))
# A9 0번 코어의 standalone 플랫폼을 만든다. 부트 BSP는 생성하고 디바이스 트리는 만들지 않는다.
platform = client.create_platform_component(name='zed', hw_design=str(xsa), os='standalone',
    cpu='ps7_cortexa9_0', no_boot_bsp=False, generate_dtb=False)
platform.build()
ws = root / 'ws/zed'
for name, data in init.items():
    # 빌드에 쓴 초기화 파일을 XSA 바이트와 직접 대조한 다음 추적용 SHA-256을 기록한다.
    assert (ws/'zynq_fsbl'/name).read_bytes() == data, 'FSBL source does not match XSA: '+name
    print('XSA/compiled project SHA256', name, hashlib.sha256(data).hexdigest())
# 플랫폼이 보관한 XSA도 입력과 동일해야 한다. 다른 하드웨어 사양으로 바뀐 결과를 배제한다.
assert (ws/'hw'/xsa.name).read_bytes() == xsa.read_bytes(), 'XSA changed during build'
elf = ws/'zynq_fsbl/build/fsbl.elf'
# 내보낸 FSBL이 방금 빌드한 ELF와 같을 때만 작업 폴더에 복사한다.
assert (ws/'export/zed/sw/boot/fsbl.elf').read_bytes() == elf.read_bytes(), 'stale export'
shutil.copyfile(elf, root/'fsbl.elf')
# 호출 측은 종료 코드와 함께 이 표식이 있어야 FSBL 생성을 성공으로 인정한다.
print('BOOT_FSBL_OK', required)

