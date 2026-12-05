// Snapshot both files; only change their module names, then build a common-input wrapper.
const fs = require('node:fs'), path = require('node:path'), crypto = require('node:crypto');
const [oldFile,newFile,out,mode]=process.argv.slice(2);
const read=f=>fs.readFileSync(f,'utf8'), write=(f,s)=>fs.writeFileSync(path.join(out,f),s,{flag:'wx'});
const strip=s=>s.replace(/\/\*[\s\S]*?\*\//g,' ').replace(/\/\/[^\n]*/g,'');
function api(s) {
  const m=strip(s).match(/\bmodule\s+controller\s*#\s*\(([\s\S]*?)\)\s*\(([\s\S]*?)\)\s*;/);
  if(!m)throw Error('Cannot parse controller header');
  const params=m[1].split(',').map(x=>{const g=x.trim().match(/^parameter\s+integer\s+(\w+)\s*=\s*(\d+)$/);if(!g)throw Error(x);return g.slice(1)});
  const ports=m[2].split(',').map(x=>{const g=x.trim().match(/^(input|output)\s+(?:wire\s+|reg\s+|logic\s+)?(\[[^\]]+\])?\s*(\w+)$/);if(!g)throw Error(x);return [g[1],(g[2]||'').replace(/\s/g,''),g[3]]});
  return {params,ports};
}
const a=read(oldFile), b=read(newFile), {params,ports}=api(a), outputs=ports.filter(x=>x[0]==='output'), inputs=ports.filter(x=>x[0]==='input');
if(JSON.stringify(api(a))!==JSON.stringify(api(b)))throw Error('Interface or parameter defaults changed: review rather than truncate or omit ports');
if(outputs.length!==33||inputs.length!==12)throw Error(`Unexpected interface: ${inputs.length} inputs, ${outputs.length} outputs`);
function renameOnly(s,name){const pat=/^(\s*module\s+)controller\b/gm;if([...s.matchAll(pat)].length!==1)throw Error('Expected one module declaration');return s.replace(pat,`$1${name}`)}
let signedB=renameOnly(b,'eq_candidate');
if(mode==='mutation') {const before='assign cfg_response_out = resp_state;';if(signedB.split(before).length!==2)throw Error('Mutation site changed');signedB=signedB.replace(before,"assign cfg_response_out = (resp_state == 4'd0) ? 4'b000x : resp_state;");}
const pack=p=>'{'+outputs.map(x=>p+x[2]).join(',')+'}';
const wrapper=`\n\`timescale 1ns/1ps\nmodule controller #(\n${params.map(([n,v])=>`parameter integer ${n}=${v}`).join(',\n')}\n)(\n${ports.map(([d,w,n])=>`${d} wire ${w} ${n}`).join(',\n')}\n);\n${outputs.map(([,w,n])=>`wire ${w} test_${n};`).join('\n')}\n`+
  ['eq_reference','eq_candidate'].map((mod,i)=>`${mod} #(\n${params.map(([n])=>`.${n}(${n})`).join(',')}\n) dut${i}(\n${ports.map(([d,,n])=>`.${n}(${i&&d==='output'?'test_':''}${n})`).join(',\n')}\n);`).join('\n')+`
  integer eq_cycles=0, eq_post=0;
  task automatic compare_outputs(input bit post);
    if (${pack('')} !== ${pack('test_')}) begin
      $display("[EQ_FAIL] cycle=%0d post=%0b t=%0t nrst=%b cfg=%h cfg_enable=%b",eq_cycles,post,$time,nrst,cfg,cfg_enable);
      ${outputs.map(([,w,n])=>`if (${n} !== test_${n}) $display("[EQ_PORT] ${n} ref=%b candidate=%b",${n},test_${n});`).join('\n      ')}
      $fatal(1,"Controller outputs diverged");
    end
  endtask
  always @(posedge clk) begin
    eq_cycles++; compare_outputs(0);
    if (dma_result_valid && dma_result_ready && dma_result_last) $display("[EQ_LAST] cycle=%0d",eq_cycles);
    #1ps; compare_outputs(1); eq_post++;
  end
  final $display("[EQ_COUNTS] cycles=%0d post=%0d outputs=${outputs.length} bits=%0d",eq_cycles,eq_post,$bits(${pack('')}));
endmodule
`;
write('controller.sv',renameOnly(a,'eq_reference')+'\n'+signedB+'\n'+wrapper);
const hash=f=>crypto.createHash('sha256').update(fs.readFileSync(f)).digest('hex');
write('manifest.json',JSON.stringify({mode,reference:oldFile,candidate:newFile,refSha256:hash(oldFile),candidateSha256:hash(newFile),assembledSha256:hash(path.join(out,'controller.sv')),params,inputs,outputs},null,2));
