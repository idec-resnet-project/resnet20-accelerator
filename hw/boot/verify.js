// Zynq-7000, unencrypted three-image SD layout. Header offsets: AMD Zynq FSBL image_mover.h.
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const [img, fsbl, bit, app] = process.argv.slice(2).map(f => readFileSync(f));
const u = o => img.readUInt32LE(o), hex = n => '0x'+n.toString(16);
function checksum(off, len) {
  let sum = 0;
  for (let i = 0; i < len; i+=4) sum = (sum + u(off+i)) >>> 0;
  assert.equal(sum, 0xffffffff, 'header checksum: '+hex(off));
}
assert.equal(u(0x20),0xaa995566); assert.equal(u(0x24),0x584c4e58); checksum(0x20,44);
const iht = u(0x98), pht = u(0x9c);
assert.equal(u(iht+4),3); assert.equal(4*u(iht+8),pht);
let prev = pht+3*64;
const parts = ['FSBL','PL bitstream','ARM firmware'].map((name,i) => {
  const h = pht+64*i, n = u(h)*4, addr = u(h+12), entry = u(h+16), off = u(h+20)*4;
  checksum(h,64); assert.equal(u(h+24),i===1?0x20:0x10); assert.equal(u(h+8)*4,n);
  assert.ok(n>0 && off>=prev && off+n<=img.length); prev=off+n;
  console.log(`${name}: offset=${hex(off)} size=${hex(n)} load=${hex(addr)} entry=${hex(entry)} checksum=OK`);
  return {n, addr, entry, off};
});
assert.equal(parts[0].off,u(0x30)); assert.equal(parts[0].n,u(0x34));
assert.equal(parts[0].entry,u(0x3c)); assert.equal(parts[0].addr,u(0x38));
assert.equal(parts[0].addr,0); assert.ok(parts[0].n<=192*1024);
assert.equal(parts[2].entry,0x01001000);
function verifyElf(elf,p) {
  assert.equal(elf.readUInt32BE(0),0x7f454c46); assert.equal(elf[4],1); assert.equal(elf[5],1);
  assert.equal(elf.readUInt16LE(18),40); assert.equal(elf.readUInt32LE(24),p.entry);
  let checked = 0;
  for (let i=0;i<elf.readUInt16LE(44);i++) {
    const h=elf.readUInt32LE(28)+i*elf.readUInt16LE(42);
    if(elf.readUInt32LE(h)!==1) continue;
    const n=elf.readUInt32LE(h+16); if(!n) continue;
    const start=elf.readUInt32LE(h+4), delta=elf.readUInt32LE(h+12)-p.addr;
    assert.ok(delta>=0 && delta+n<=p.n && start+n<=elf.length);
    assert.ok(elf.subarray(start,start+n).equals(img.subarray(p.off+delta,p.off+delta+n)), 'ELF segment mismatch');
    checked+=n;
  }
  assert.ok(checked>0); return checked;
}
const f=verifyElf(fsbl,parts[0]), a=verifyElf(app,parts[2]);
// .bit field e holds the length; Bootgen strips the container, swaps each word, and pads.
let pos=2+bit.readUInt16BE(0)+2;
for (const key of 'abcd') { assert.equal(bit[pos],key.charCodeAt(0)); pos+=3+bit.readUInt16BE(pos+1); }
assert.equal(bit[pos],101); const n=bit.readUInt32BE(pos+1), data=bit.subarray(pos+5);
assert.equal(data.length,n); assert.ok(n<=parts[1].n && parts[1].n-n<64);
assert.ok(data.swap32().equals(img.subarray(parts[1].off,parts[1].off+n)), 'PL payload mismatch');
console.log(`PASS: BootROM and three partition headers; matched all initialized ELF PT_LOAD bytes (FSBL=${f}, firmware=${a}) and ${n} PL bytes.`);
