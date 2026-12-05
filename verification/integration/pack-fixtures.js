const assert=require('node:assert/strict'), fs=require('node:fs'), os=require('node:os'), path=require('node:path');
const root=path.resolve(__dirname,'../..'), pack=require(path.join(root,'hw/sw/pack.js'));
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'r82-pack-')), cwd=process.cwd();
try {
  // 임시 폴더에 hw/sw와 tb의 상대 위치를 그대로 만든다. 아래에서 바꾸는 것은 원본 모델이 아니라 이 사본이다.
  const sw=path.join(tmp,'hw/sw');
  const model='resnet20', sub='tb/libs/models/'+model;
  // Toy와 혼합 replay/manifest를 복사하지 않아도 현재 패커가 동작해야 한다.
  fs.cpSync(path.join(root,'hw/sw/fixtures',model),path.join(sw,'fixtures',model),{recursive:true});
  fs.cpSync(path.join(root,sub),path.join(tmp,sub),{recursive:true});
  process.chdir(sw); pack('good');
  // 정상 경로는 세 파일이 생기고 비어 있지 않은지만 본다. 패킷 내용 전체의 바이트 일치 검사는 아니다.
  for(const file of ['models.h','pack.bin','plan.txt'])assert(fs.statSync('good/'+file).size>0);
  const rows=fs.readFileSync('good/plan.txt','utf8').trim().split(/\r?\n/);
  assert.equal(rows.length,31);assert.match(rows[0],/^model resnet20 30 /);assert.match(rows[1],/^9f7c01 0 6144 /);
  // HW 해시는 그대로 둔다. TB 사본 하나만 달라져도 이전 기준으로 새 패킷을 쓰면 안 된다.
  for(const [file,change] of [
    ['data/input_q5_10.hex',b=>b.toString().replace(/[\da-f]+/i,s=>(parseInt(s,16)^1).toString(16).padStart(4,'0'))],
    ['data/weight.bin',b=>{b[0]^=1;return b;}],
    ['data/reference_logits_float.txt',b=>b.toString().replace(/\S+/,s=>String(Number(s)+0.25))],
    ['model_program.svh',b=>b.toString().replace(/'\{1,/,"'{2,")],
    ['data/reference_r6_q510.txt',b=>b.toString().replace(/-?\d+/,s=>String(Number(s)+1))]
  ]){
    const tb='../../tb/libs/models/'+model+'/'+file, original=fs.readFileSync(tb);
    // 변조가 실제로 바이트를 바꿨는지 먼저 본다. 치환이 빗나간 입력으로는 거부 시험을 통과시킬 수 없다.
    const changed=Buffer.from(change(Buffer.from(original)));assert(!changed.equals(original),tb);
    fs.writeFileSync(tb,changed);
    // 아무 예외나 성공으로 치지 않는다. assertion 오류이고 메시지에 이번에 바꾼 TB 경로가 있어야 한다.
    assert.throws(()=>pack('bad'),e=>e.code==='ERR_ASSERTION' && e.message.includes(tb));
    // 잘못된 입력으로 출력 폴더조차 생기지 않았는지 확인하고, 다음 항목을 시험하기 전에 이 사본을 원복한다.
    assert(!fs.existsSync('bad')); fs.writeFileSync(tb,original);
    console.log('PASS: rejected '+tb+' before writing');
  }
}finally{process.chdir(cwd);fs.rmSync(tmp,{recursive:true,force:true});}
