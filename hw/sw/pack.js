const fs=require('node:fs'), crypto=require('node:crypto'), assert=require('node:assert/strict');
module.exports=function pack(out){
  // 다음 단계로 가기 전에 목록에 적힌 모든 입력 파일의 SHA-256이 보관된 기준과 같은지 본다.
  for(const line of fs.readFileSync('fixtures/resnet20/sha256.txt','utf8').trim().split(/\r?\n/)){
    const [sum,name]=line.split('  '); assert.equal(crypto.createHash('sha256').update(fs.readFileSync(name)).digest('hex'),sum,name);
  }
  const replay=fs.readFileSync('fixtures/resnet20/replay.txt','utf8').trim().split(/\r?\n/);let ri=0;
  let size=0, parts=[], header='';
  // 빈 전송은 {0,0}으로 둔다. 나머지는 0~31바이트를 앞에 채워 시작을 32바이트에 맞추고 패딩을 뺀 길이를 기록한다.
  function packet(bytes){if(!bytes.length)return '{0,0}'; const pad=(-size)&31; parts.push(Buffer.alloc(pad),bytes); size+=pad+bytes.length;return '{'+(size-bytes.length)+','+bytes.length+'}';}
  // 실수 로짓은 SNR 기준이다. 정수 출력은 반올림해 만들지 않고 RTL replay와 TB 정수 기준끼리 비교한다.
  assert.match(replay.at(-1),/^raw= /);const raw=replay.at(-1).slice(5).split(' ').map(Number);assert.equal(raw.length,10);
  // 각 모델의 명령 수와 예상 워드 합(feature·kernel·bias·결과 순서)을 고정해 누락과 과다 전송을 찾는다.
  const name='resnet20', n=30, counts=[3072,270896,794,10], plan=['model '+name+' '+n+' '+raw.join(' ')];
  const dir='fixtures/'+name+'/', text=k=>fs.readFileSync(dir+k,'utf8').trim();
  const tb='../../tb/libs/models/'+name+'/';
  // HW 해시만으로는 TB만 바뀐 경우를 잡지 못한다. 패킷을 쓰기 전에 두 사본을 직접 대조한다.
  for(const file of ['input_q5_10.hex','weight.bin','reference_logits_float.txt','model_program.svh']){
    // 명령표는 모델 폴더 바로 아래에 있고 나머지 세 원본은 data 아래에 있어 비교 경로만 달리한다.
    const other=tb+(file==='model_program.svh'?'':'data/')+file;
    assert(fs.readFileSync(dir+file).equals(fs.readFileSync(other)),`Fixture mismatch: ${dir+file} vs ${other}`);
  }
  const oracle=tb+'data/reference_r6_q510.txt';
  // replay의 raw 출력이 시험벤치에 별도로 보관한 부호 있는 16비트 정수 기준과 같은지 본다.
  assert.deepEqual(raw,fs.readFileSync(oracle,'utf8').trim().split(/\s+/).map(Number),`Raw replay mismatch: ${oracle}`);
  // SystemVerilog 명령 배열의 본문만 잘라 행 단위로 읽는다.
  const t=text('model_program.svh').split('PROGRAM[')[1].split('};')[0];
  // 숫자 묶음을 명령 행으로 바꾸고 개수가 ResNet-20의 30개인지 확인한다.
  const rows=[...t.matchAll(/'\{([0-9, ]+)\}/g)].map(x=>x[1].split(',').map(Number));assert.equal(rows.length,n);
  // 입력 한 항목은 최대 네 자리 16진수다. 부호 비트까지 보존해 DMA용 리틀엔디언 16비트 워드로 쓴다.
  const hex=text('input_q5_10.hex').split(/\s+/); const pixels=Buffer.alloc(2*hex.length);hex.forEach((s,i)=>{assert.match(s,/^[a-fA-F0-9]{1,4}$/);pixels.writeUInt16LE(parseInt(s,16),i*2);});
  // 실수 기준의 모든 점수는 유한해야 하며 정수 기준과 클래스 수도 같아야 한다.
  const w=fs.readFileSync(dir+'weight.bin'), ref=text('reference_logits_float.txt').split(/\s+/).map(Number);assert(ref.every(Number.isFinite));assert.equal(ref.length,raw.length);
  // 가중치는 명령 순서대로 소비한다. 요청한 워드 수의 두 배보다 짧은 조각이면 입력이 잘린 것이다.
  let offset=0, totals=[0,0,0,0], entries=[];function take(words){const slice=w.subarray(offset,offset+=2*words);assert.equal(slice.length,2*words);return slice;}
  // 8개 필드에서 길이를 워드로 구한다. INPUT만 x·y·ci개, MAC(bit 6)만 커널 ci·co·k²개와 편향 co개, FC_OUT(66)만 출력 co개다.
  for(const row of rows){assert.equal(row.length,8);const [op,x,y,ci,co,k,s,p]=row, mac=!!(op&64), f=op===1?x*y*ci:0,a=mac?ci*co*k*k:0,b=mac?co:0,o=op===66?co:0;
    // 하위 8비트는 연산, 그 위는 stride−1·패딩·두 크기−1·채널 수−1이다. MAC은 커널과 출력 채널, 비-MAC은 x·y와 입력 채널을 쓴다.
    const cmd=op|((s-1)<<8)|(p<<9)|(((mac?k:x)-1)<<10)|(((mac?k:y)-1)<<16)|(((mac?co:ci)-1)<<22);
    // 해당 행의 명령 워드, DONE, 네 경로의 워드 수가 RTL 재생 기록과 정확히 맞아야 패킹을 계속한다.
    assert.equal(replay[ri++],'cmd '+entries.length+' 0x'+cmd.toString(16)+' DONE f/k/b/out '+[f,a,b,o].join('/'));
    // 입력 행에서 픽셀 파일이 정확히 2바이트×워드 수인지 보고 네 경로별 워드 수를 누적한다.
    if(f)assert.equal(pixels.length,2*f); [f,a,b,o].forEach((v,i)=>totals[i]+=v);
    // feature·kernel·bias 순서의 바이트 구간을 만든다. plan에는 각 오프셋·길이 쌍과 출력 바이트 수를 적는다.
    const tx=[packet(f?pixels:Buffer.alloc(0)),packet(take(a)),packet(take(b))];plan.push(cmd.toString(16)+' '+tx.map(x=>x.slice(1,-1).replace(',',' ')).join(' ')+' '+2*o);
    // 펌웨어의 명령 표도 동일한 세 송신 구간과 수신 바이트 수를 쓰도록 C 초기값으로 만든다.
    entries.push('{0x'+cmd.toString(16)+', {'+tx.join(',')+'},'+2*o+'}');}
  // 모델 끝에서 raw 행·경로별 합계·가중치 파일 소진을 확인한 뒤 C 표에 실수 및 정수 기준 로짓을 함께 넣는다.
  assert.equal(replay[ri++],'raw= '+raw.join(' '));assert.deepEqual(totals,counts);assert.equal(offset,w.length); header+='static const struct command '+name+'_cmd[]={'+entries.join(',\n')+'};\nstatic const struct model '+name+'={'+name+'_cmd,'+n+','+ref.length+',{'+ref.join(',')+'},{'+raw.join(',')+'}};\n';
  console.log(name+': rows='+n+' words(feature,kernel,bias,result)='+totals+' weight bytes='+offset);
  // 읽지 않은 replay 행이 없어야 명령·기준값(models.h), DMA 본문(pack.bin), 전송 목록(plan.txt)을 쓴다.
  assert.equal(ri,replay.length);fs.mkdirSync(out,{recursive:true});fs.writeFileSync(out+'/models.h',header);fs.writeFileSync(out+'/pack.bin',Buffer.concat(parts));fs.writeFileSync(out+'/plan.txt',plan.join('\n')+'\n');
}
