// Run: node build.js [test]. Node + native GCC/clang (test) or ARM GNU GCC (firmware).
const cp=require('node:child_process'), fs=require('node:fs'), path=require('node:path');
// 어디서 실행해도 sw 기준으로 패킹을 먼저 끝낸다. 호스트 시험과 ARM 빌드가 같은 모델 표를 읽는다.
process.chdir(__dirname);require('./pack')('build'); const win=process.platform==='win32';
// 컴파일러가 쓰는 임시 파일은 세 환경 변수를 통해 이 빌드의 tmp 폴더로 모은다.
const temp=path.resolve('build/tmp');fs.mkdirSync(temp,{recursive:true});let env={...process.env,TMP:temp,TEMP:temp,TMPDIR:temp};
// 절대 경로로 지정한 도구의 폴더를 PATH 앞에 두고 동기로 실행한다. 실행 실패와 0이 아닌 종료 코드를 호출 측에 전달한다.
function run(bin,args){env.PATH=(path.isAbsolute(bin)?path.dirname(bin)+path.delimiter:'')+env.PATH;const r=cp.spawnSync(bin,args,{stdio:'inherit',env});if(r.error)throw r.error;if(r.status!==0)process.exit(r.status||1);}
const flags=['-std=c11','-O2','-Wall','-Wextra','-Werror'];
if(process.argv[2]==='test'){
 // test에서는 PC용 컴파일러로 펌웨어 모형 시험을 빌드하고 실행한다. Windows에서만 실행 파일에 .exe를 붙인다.
 const cc=process.env.CC||'cc'; const exe=path.resolve('build/host_test'+(win?'.exe':''));run(cc,[...flags,'host_test.c','-o',exe]);run(exe,[]);
}else{
 const cc=process.env.ARM_CC||'arm-none-eabi-gcc';
 // A9의 ARM 명령 모드와 소프트웨어 부동소수점 ABI를 쓰며 컴파일러가 비정렬 접근을 생성하지 않게 한다.
 const arm=['-mcpu=cortex-a9','-marm','-mfloat-abi=soft','-mno-unaligned-access'];
 // 시작 코드·추론·패킷을 런타임이나 표준 라이브러리를 전제하지 않는 개별 오브젝트로 만든다.
 for(const src of ['start.S','inference.c','pack.S'])run(cc,[...flags,...arm,'-ffreestanding','-fno-builtin','-fno-stack-protector','-c',src,'-o','build/tmp/'+src+'.o']);
 // ddr.ld로 주소를 고정해 정적 ELF를 만든다. 표준 시작 코드 대신 start.S를 쓰며 필요한 컴파일러 도우미는 libgcc로 연결한다.
 run(cc,[...arm,'-nostdlib','-static','-Tddr.ld','-Wl,--build-id=none,-Map=build/inference.map','build/tmp/start.S.o','build/tmp/inference.c.o','build/tmp/pack.S.o','-lgcc','-o','build/inference.elf']);
 // ELF 매직·ARM 머신 번호·진입점 0x01001000을 확인하고 ELF 안에서 pack.bin 전체와 같은 바이트열을 찾는다.
 const b=fs.readFileSync('build/inference.elf');if(b.readUInt32LE(0)!==0x464c457f||b.readUInt16LE(18)!==40||b.readUInt32LE(24)!==0x01001000)throw Error('Wrong ELF machine or entry');const bytes=fs.readFileSync('build/pack.bin'),offset=b.indexOf(bytes);let valid=false;
 // 패킷은 한 PT_LOAD의 파일 범위에 전부 있어야 한다. 세그먼트는 예약한 DDR 16 MiB 안에, 패킷의 적재 주소는 32바이트 경계에 있어야 한다.
 for(let i=0;i<b.readUInt16LE(44);i++){const h=b.readUInt32LE(28)+i*b.readUInt16LE(42),f=b.readUInt32LE(h+4),a=b.readUInt32LE(h+12);if(b.readUInt32LE(h)===1&&offset>=f&&offset+bytes.length<=f+b.readUInt32LE(h+16)&&a>=0x01000000&&a+b.readUInt32LE(h+20)<=0x02000000&&(a+offset-f)%32===0)valid=true;}
 // 파일 안에서 바이트만 같아도 메모리에 적재되지 않거나 주소가 어긋나면 ARM 빌드를 실패로 끝낸다.
 if(!valid)throw Error('Model bytes not present in aligned DDR LOAD segment');console.log('ARM ELF entry 0x01001000, '+b.length+' file bytes, exact aligned DDR packet payload checked');
}

