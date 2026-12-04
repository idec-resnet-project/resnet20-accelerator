const fs=require('node:fs'), crypto=require('node:crypto'), assert=require('node:assert/strict');
module.exports=function pack(out){
  for(const line of fs.readFileSync('fixtures/sha256.txt','utf8').trim().split(/\r?\n/)){
    const [sum,name]=line.split('  '); assert.equal(crypto.createHash('sha256').update(fs.readFileSync(name)).digest('hex'),sum,name);
  }
  const replay=fs.readFileSync('fixtures/replay.txt','utf8').trim().split(/\r?\n/);let ri=0;
  let size=0, parts=[], header='';
  function packet(bytes){if(!bytes.length)return '{0,0}'; const pad=(-size)&31; parts.push(Buffer.alloc(pad),bytes); size+=pad+bytes.length;return '{'+(size-bytes.length)+','+bytes.length+'}';}
  // 실수 로짓은 SNR 기준이다. 정수 출력은 반올림해 만들지 않고 RTL replay와 TB 정수 기준끼리 비교한다.
  const raws=replay.filter(l=>l.startsWith('raw= ')).map(l=>l.slice(5).split(' ').map(Number)), plan=[];assert.equal(raws.length,2);
  for(const [name,n,counts,raw] of [['toy',5,[192,276,15,3],raws[0]],['resnet20',30,[3072,270896,794,10],raws[1]]]){plan.push('model '+name+' '+n+' '+raw.join(' '));
    const dir='fixtures/'+name+'/', text=k=>fs.readFileSync(dir+k,'utf8').trim();
    const tb='../../tb/libs/models/'+name+'/';
    // HW 해시만으로는 TB만 바뀐 경우를 잡지 못한다. 패킷을 쓰기 전에 두 사본을 직접 대조한다.
    for(const file of ['input_q5_10.hex','weight.bin','reference_logits_float.txt','model_program.svh']){
      const other=tb+(file==='model_program.svh'?'':'data/')+file;
      assert(fs.readFileSync(dir+file).equals(fs.readFileSync(other)),`Fixture mismatch: ${dir+file} vs ${other}`);
    }
    const oracle=tb+'data/reference_r6_q510.txt';
    assert.deepEqual(raw,fs.readFileSync(oracle,'utf8').trim().split(/\s+/).map(Number),`Raw replay mismatch: ${oracle}`);
    const t=text('model_program.svh').split('PROGRAM[')[1].split('};')[0];
    const rows=[...t.matchAll(/'\{([0-9, ]+)\}/g)].map(x=>x[1].split(',').map(Number));assert.equal(rows.length,n);
    const hex=text('input_q5_10.hex').split(/\s+/); const pixels=Buffer.alloc(2*hex.length);hex.forEach((s,i)=>{assert.match(s,/^[a-fA-F0-9]{1,4}$/);pixels.writeUInt16LE(parseInt(s,16),i*2);});
    const w=fs.readFileSync(dir+'weight.bin'), ref=text('reference_logits_float.txt').split(/\s+/).map(Number);assert(ref.every(Number.isFinite));assert.equal(ref.length,raw.length);
    let offset=0, totals=[0,0,0,0], entries=[];function take(words){const slice=w.subarray(offset,offset+=2*words);assert.equal(slice.length,2*words);return slice;}
    for(const row of rows){assert.equal(row.length,8);const [op,x,y,ci,co,k,s,p]=row, mac=!!(op&64), f=op===1?x*y*ci:0,a=mac?ci*co*k*k:0,b=mac?co:0,o=op===66?co:0;
      const cmd=op|((s-1)<<8)|(p<<9)|(((mac?k:x)-1)<<10)|(((mac?k:y)-1)<<16)|(((mac?co:ci)-1)<<22);
      assert.equal(replay[ri++],'cmd '+entries.length+' 0x'+cmd.toString(16)+' DONE f/k/b/out '+[f,a,b,o].join('/'));
      if(f)assert.equal(pixels.length,2*f); [f,a,b,o].forEach((v,i)=>totals[i]+=v);
      const tx=[packet(f?pixels:Buffer.alloc(0)),packet(take(a)),packet(take(b))];plan.push(cmd.toString(16)+' '+tx.map(x=>x.slice(1,-1).replace(',',' ')).join(' ')+' '+2*o);
      entries.push('{0x'+cmd.toString(16)+', {'+tx.join(',')+'},'+2*o+'}');}
    assert.equal(replay[ri++],'raw= '+raw.join(' '));assert.deepEqual(totals,counts);assert.equal(offset,w.length); header+='static const struct command '+name+'_cmd[]={'+entries.join(',\n')+'};\nstatic const struct model '+name+'={'+name+'_cmd,'+n+','+ref.length+',{'+ref.join(',')+'},{'+raw.join(',')+'}};\n';
    console.log(name+': rows='+n+' words(feature,kernel,bias,result)='+totals+' weight bytes='+offset);}
  assert.equal(ri,replay.length);fs.mkdirSync(out,{recursive:true});fs.writeFileSync(out+'/models.h',header);fs.writeFileSync(out+'/pack.bin',Buffer.concat(parts));fs.writeFileSync(out+'/plan.txt',plan.join('\n')+'\n');
}
