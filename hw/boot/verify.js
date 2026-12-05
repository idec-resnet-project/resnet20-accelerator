// Zynq-7000, unencrypted three-image SD layout. Header offsets: AMD Zynq FSBL image_mover.h.
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
// 첫 파일은 Bootgen 결과이고 뒤의 세 파일은 각 파티션의 원본이다.
const [img, fsbl, bit, app] = process.argv.slice(2).map(f => readFileSync(f));
// BOOT.BIN의 헤더 필드는 리틀엔디언 32비트 워드로 읽는다.
const u = o => img.readUInt32LE(o), hex = n => '0x'+n.toString(16);
function checksum(off, len) {
  let sum = 0;
  // CRC가 아니라 덧셈 체크섬이다. >>> 0으로 넘친 자릿수를 버리고 하위 32비트만 남긴다.
  for (let i = 0; i < len; i+=4) sum = (sum + u(off+i)) >>> 0;
  // 체크섬 워드가 나머지 합의 1의 보수라면 전체 합은 모든 비트가 1이다.
  assert.equal(sum, 0xffffffff, 'header checksum: '+hex(off));
}
// BootROM의 버스 폭 감지 패턴과 Xilinx 식별자를 확인한 뒤 0x20부터 11워드의 합을 검사한다.
assert.equal(u(0x20),0xaa995566); assert.equal(u(0x24),0x584c4e58); checksum(0x20,44);
// 두 값은 이미지 헤더 테이블(IHT)과 파티션 헤더 테이블(PHT)의 파일 내 바이트 위치다.
const iht = u(0x98), pht = u(0x9c);
// IHT의 파티션 수는 3이어야 한다. IHT 안 PHT 포인터만 워드 단위라 4를 곱한다.
assert.equal(u(iht+4),3); assert.equal(4*u(iht+8),pht);
// 첫 데이터는 적어도 64바이트짜리 헤더 세 개가 끝난 뒤에 와야 한다.
let prev = pht+3*64;
const parts = ['FSBL','PL bitstream','ARM firmware'].map((name,i) => {
  // 각 헤더에서 길이·파일 위치는 워드에서 바이트로 바꾸고, 적재 주소와 진입 주소는 그대로 읽는다.
  const h = pht+64*i, n = u(h)*4, addr = u(h+12), entry = u(h+16), off = u(h+20)*4;
  // 헤더 합, 대상 속성(PL=0x20, PS=0x10), 총 길이와 데이터 길이의 일치를 검사한다.
  checksum(h,64); assert.equal(u(h+24),i===1?0x20:0x10); assert.equal(u(h+8)*4,n);
  // 각 파티션은 비어 있지 않고 앞 파티션과 겹치지 않으며 파일 끝을 넘지 않아야 한다.
  assert.ok(n>0 && off>=prev && off+n<=img.length); prev=off+n;
  console.log(`${name}: offset=${hex(off)} size=${hex(n)} load=${hex(addr)} entry=${hex(entry)} checksum=OK`);
  return {n, addr, entry, off};
});
// BootROM이 직접 읽는 FSBL의 위치·길이는 첫 파티션 헤더의 값과 같아야 한다.
assert.equal(parts[0].off,u(0x30)); assert.equal(parts[0].n,u(0x34));
// 두 헤더가 FSBL을 같은 주소로 적재하고 같은 진입점에서 시작하는지도 본다.
assert.equal(parts[0].entry,u(0x3c)); assert.equal(parts[0].addr,u(0x38));
// 이 이미지의 FSBL은 0번지부터 시작하며 OCM용 크기 한도 192 KiB를 넘을 수 없다.
assert.equal(parts[0].addr,0); assert.ok(parts[0].n<=192*1024);
// 앱은 DDR 첫 4 KiB를 보고서용으로 비우고 그 다음 페이지에서 시작한다.
assert.equal(parts[2].entry,0x01001000);
function verifyElf(elf,p) {
  // 매직 바이트 7F 45 4C 46 뒤의 클래스와 데이터 인코딩이 32비트·리틀엔디언인지 본다.
  assert.equal(elf.readUInt32BE(0),0x7f454c46); assert.equal(elf[4],1); assert.equal(elf[5],1);
  // 머신 번호 40은 ARM이다. ELF 진입점도 파티션 헤더의 실행 주소와 같아야 한다.
  assert.equal(elf.readUInt16LE(18),40); assert.equal(elf.readUInt32LE(24),p.entry);
  let checked = 0;
  // ELF가 알려 준 프로그램 헤더 개수, 표 시작점, 항목 크기로 각 헤더를 찾는다.
  for (let i=0;i<elf.readUInt16LE(44);i++) {
    const h=elf.readUInt32LE(28)+i*elf.readUInt16LE(42);
    // 메모리에 적재하는 PT_LOAD(1)가 아닌 항목은 바이트 대조 대상이 아니다.
    if(elf.readUInt32LE(h)!==1) continue;
    // 파일에 들어 있지 않은 BSS처럼 초기화 바이트가 없는 세그먼트는 건너뛴다.
    const n=elf.readUInt32LE(h+16); if(!n) continue;
    // ELF 쪽은 파일 오프셋, 부트 이미지 쪽은 물리 주소에서 파티션 적재 주소를 뺀 값으로 찾는다.
    const start=elf.readUInt32LE(h+4), delta=elf.readUInt32LE(h+12)-p.addr;
    // 양쪽 범위를 확인한 뒤 비교한다. 범위가 잘린 두 조각이 우연히 같아지는 일을 막는다.
    assert.ok(delta>=0 && delta+n<=p.n && start+n<=elf.length);
    // 주소 계산이 가리킨 BOOT.BIN 바이트가 원본 ELF의 초기화 데이터와 전부 같아야 한다.
    assert.ok(elf.subarray(start,start+n).equals(img.subarray(p.off+delta,p.off+delta+n)), 'ELF segment mismatch');
    checked+=n;
  }
  // 실제로 대조한 바이트가 하나도 없으면 빈 검사로 통과시키지 않는다.
  assert.ok(checked>0); return checked;
}
const f=verifyElf(fsbl,parts[0]), a=verifyElf(app,parts[2]);
// .bit field e holds the length; Bootgen strips the container, swaps each word, and pads.
// 첫 길이 필드, 그 길이만큼의 머리말, 뒤의 2바이트를 지나 .bit 메타데이터로 이동한다.
let pos=2+bit.readUInt16BE(0)+2;
// a~d 태그의 순서를 확인하고 태그 1바이트·길이 2바이트·필드 내용만큼씩 이동한다.
for (const key of 'abcd') { assert.equal(bit[pos],key.charCodeAt(0)); pos+=3+bit.readUInt16BE(pos+1); }
// 다음 태그는 e(ASCII 101)여야 한다. 뒤의 빅엔디언 32비트 길이가 실제 PL 데이터 크기다.
assert.equal(bit[pos],101); const n=bit.readUInt32BE(pos+1), data=bit.subarray(pos+5);
// 길이 표기가 실제 데이터와 같고, Bootgen이 덧댄 뒷부분은 64바이트 미만이어야 한다.
assert.equal(data.length,n); assert.ok(n<=parts[1].n && parts[1].n-n<64);
// 각 32비트 워드 안의 바이트 순서를 뒤집어 Bootgen 형식으로 맞춘 뒤 패딩을 빼고 비교한다.
assert.ok(data.swap32().equals(img.subarray(parts[1].off,parts[1].off+n)), 'PL payload mismatch');
console.log(`PASS: BootROM and three partition headers; matched all initialized ELF PT_LOAD bytes (FSBL=${f}, firmware=${a}) and ${n} PL bytes.`);
