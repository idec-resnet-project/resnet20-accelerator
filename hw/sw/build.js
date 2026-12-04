// Run: node build.js [test]. Node + native GCC/clang (test) or ARM GNU GCC (firmware).
const cp=require('node:child_process'), fs=require('node:fs'), path=require('node:path');
process.chdir(__dirname);require('./pack')('build'); const win=process.platform==='win32';
const temp=path.resolve('build/tmp');fs.mkdirSync(temp,{recursive:true});let env={...process.env,TMP:temp,TEMP:temp,TMPDIR:temp};
function run(bin,args){env.PATH=(path.isAbsolute(bin)?path.dirname(bin)+path.delimiter:'')+env.PATH;const r=cp.spawnSync(bin,args,{stdio:'inherit',env});if(r.error)throw r.error;if(r.status!==0)process.exit(r.status||1);}
const flags=['-std=c11','-O2','-Wall','-Wextra','-Werror'];
if(process.argv[2]==='test'){
 const cc=process.env.CC||'cc'; const exe=path.resolve('build/host_test'+(win?'.exe':''));run(cc,[...flags,'host_test.c','-o',exe]);run(exe,[]);
}else{
 const cc=process.env.ARM_CC||'arm-none-eabi-gcc';
 const arm=['-mcpu=cortex-a9','-marm','-mfloat-abi=soft','-mno-unaligned-access'];
 for(const src of ['start.S','inference.c','pack.S'])run(cc,[...flags,...arm,'-ffreestanding','-fno-builtin','-fno-stack-protector','-c',src,'-o','build/tmp/'+src+'.o']);
 run(cc,[...arm,'-nostdlib','-static','-Tddr.ld','-Wl,--build-id=none,-Map=build/inference.map','build/tmp/start.S.o','build/tmp/inference.c.o','build/tmp/pack.S.o','-lgcc','-o','build/inference.elf']);
 const b=fs.readFileSync('build/inference.elf');if(b.readUInt32LE(0)!==0x464c457f||b.readUInt16LE(18)!==40||b.readUInt32LE(24)!==0x01001000)throw Error('Wrong ELF machine or entry');const bytes=fs.readFileSync('build/pack.bin'),offset=b.indexOf(bytes);let valid=false;
 for(let i=0;i<b.readUInt16LE(44);i++){const h=b.readUInt32LE(28)+i*b.readUInt16LE(42),f=b.readUInt32LE(h+4),a=b.readUInt32LE(h+12);if(b.readUInt32LE(h)===1&&offset>=f&&offset+bytes.length<=f+b.readUInt32LE(h+16)&&a>=0x01000000&&a+b.readUInt32LE(h+20)<=0x02000000&&(a+offset-f)%32===0)valid=true;}
 if(!valid)throw Error('Model bytes not present in aligned DDR LOAD segment');console.log('ARM ELF entry 0x01001000, '+b.length+' file bytes, exact aligned DDR packet payload checked');
}

