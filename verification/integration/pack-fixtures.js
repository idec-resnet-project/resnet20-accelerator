const assert=require('node:assert/strict'), fs=require('node:fs'), os=require('node:os'), path=require('node:path');
const root=path.resolve(__dirname,'../..'), pack=require(path.join(root,'hw/sw/pack.js'));
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'r7-pack-')), cwd=process.cwd();
try {
  const sw=path.join(tmp,'hw/sw');
  fs.cpSync(path.join(root,'hw/sw/fixtures'),path.join(sw,'fixtures'),{recursive:true});
  for(const name of ['toy','resnet20']){
    const sub='tb/libs/models/'+name;
    fs.cpSync(path.join(root,sub),path.join(tmp,sub),{recursive:true});
  }
  process.chdir(sw); pack('good');
  for(const file of ['models.h','pack.bin','plan.txt'])assert(fs.statSync('good/'+file).size>0);
  // HW 해시는 그대로 둔다. TB 사본 하나만 달라져도 이전 기준으로 새 패킷을 쓰면 안 된다.
  for(const model of ['toy','resnet20'])for(const [file,change] of [
    ['data/input_q5_10.hex',b=>b.toString().replace(/[\da-f]+/i,s=>(parseInt(s,16)^1).toString(16).padStart(4,'0'))],
    ['data/weight.bin',b=>{b[0]^=1;return b;}],
    ['data/reference_logits_float.txt',b=>b.toString().replace(/\S+/,s=>String(Number(s)+0.25))],
    ['model_program.svh',b=>b.toString().replace(/'\{1,/,"'{2,")],
    ['data/reference_r6_q510.txt',b=>b.toString().replace(/-?\d+/,s=>String(Number(s)+1))]
  ]){
    const tb='../../tb/libs/models/'+model+'/'+file, original=fs.readFileSync(tb);
    const changed=Buffer.from(change(Buffer.from(original)));assert(!changed.equals(original),tb);
    fs.writeFileSync(tb,changed);
    assert.throws(()=>pack('bad'),e=>e.code==='ERR_ASSERTION' && e.message.includes(tb));
    assert(!fs.existsSync('bad')); fs.writeFileSync(tb,original);
    console.log('PASS: rejected '+tb+' before writing');
  }
}finally{process.chdir(cwd);fs.rmSync(tmp,{recursive:true,force:true});}
