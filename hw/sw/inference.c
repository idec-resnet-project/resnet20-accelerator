#include <stdint.h>
#include <stddef.h>

// PS가 쓰는 레지스터 주소다. CMD는 가속기에 명령을 보내고, ROUTE는 DMA 송신 데이터의 목적지를 고른다.
#define CMD 0x60000000u
#define ROUTE 0x60001000u
// 같은 AXI DMA에서 TX(MM2S)는 DDR을 읽어 보내고, RX(S2MM)는 스트림을 DDR에 쓴다.
#define TX 0x40400000u
#define RX (TX+0x30u)
// Cortex-A9 전역 타이머의 하위 워드 주소다. 기본 주파수는 경과 틱을 시간으로 바꾸는 데 쓴다.
#define TIMER 0xf8f00200u
#ifndef TIMER_HZ
#define TIMER_HZ 333333333u
#endif
// TX·RX 각각의 기준 주소에 더한다. SR은 상태, ADDR은 DDR 주소, LEN은 전송 바이트 수다.
#define SR 4u
#define ADDR 0x18u
#define LEN 0x28u
// 상태 bit 12가 1이면 이번 전송의 완료 이벤트(IOC)가 기록된 것이다.
#define IOC 0x1000u
// bit 4~6과 8~10은 DMA 오류 원인, bit 14는 오류 인터럽트 상태다. 하나라도 서면 실패다.
#define ERR 0x4770u
// 완료·지연·오류 상태(bit 12~14)는 1을 써서 지운다. 이전 IOC를 새 완료로 읽지 않게 한다.
#define ACK 0x7000u
// 제어 bit 0으로 채널을 실행하고 bit 12로 IOC를 켠다. CPU 인터럽트 대신 SR을 폴링한다.
#define RUN (1u|IOC)
// CMD 상위 4비트의 응답값 1이 DONE이다. DMA의 IOC와는 다른 완료 신호다.
#define DONE 1u
// 타이머가 멈춘 경우도 빠져나오도록 대기 횟수에 상한을 둔다.
#define POLLS 10000000u
// 5초에 해당하는 틱 수다. 먼저 64비트로 넓혀 계산하고, 폴링 횟수가 먼저 바닥나면 5초 전에도 종료한다.
#define TIMEOUT ((uint64_t)TIMER_HZ*5)
// 명령 한 줄에는 송신 패킷 세 종류의 위치·길이와 최종 출력의 수신 길이가 들어간다. 길이 단위는 바이트다.
struct packet { uint32_t offset,bytes; };
struct command { uint32_t code; struct packet tx[3]; uint32_t rx; };
// 같은 출력에 대해 gold는 실수 기준 점수, raw는 맞아야 할 16비트 정수 코드다.
struct model { const struct command *cmd; unsigned count,n; double gold[10]; int16_t raw[10]; };
#include "build/models.h"
extern const unsigned char packed[],packed_end[];
// 수신 DMA가 쓸 DDR 버퍼다. 시작 주소를 32바이트에 맞추고 매번 메모리에서 결과를 읽는다.
static volatile int16_t result[16] __attribute__((aligned(32)));
/* Fixed little-endian debugger ABI: slot 0 reserved, ResNet-20 stays in slot 1. */
// JTAG에서도 같은 배치로 읽는 결과다. 실패하면 model, row, phase로 어느 명령의 어느 전송에서 멈췄는지 찾는다.
struct metrics { uint32_t ticks_lo,ticks_hi,us,milli_fps,top,exact_errors; int32_t raw[10]; };
volatile struct report { uint32_t state,model,row,phase,code,acc,tx,rx,reset_failed,timer_hz; struct metrics m[2]; } report __attribute__((section(".report")));
// JTAG 스크립트는 고정 위치에서 32비트 워드 42개를 읽으므로 구조체 크기가 달라지면 빌드를 막는다.
_Static_assert(sizeof(struct report)==42*4,"report ABI");
// 반환값 0은 성공이고 1부터는 원인별 코드다. 실패 시 보고서 상태의 하위 비트에도 남긴다.
enum { TIME=1,DMA,CORE,ECHO,ROUTING,BOUNDS,SHORT_RX,SCORE,CLOCK,DIRTY,HALTED };
// 호스트 시험은 레지스터와 타이머를 모사한다. 보드 빌드에서는 아래 주소를 직접 읽고 쓴다.
#ifdef HOST_TEST
static uint32_t rd(uint32_t); static void wr(uint32_t,uint32_t); static uint64_t ticks(void);
#define barrier() ((void)0)
#define pack_size() host_size
static size_t host_size;
#else
static inline uint32_t rd(uint32_t a){return *(volatile uint32_t *)(uintptr_t)a;}
static inline void wr(uint32_t a,uint32_t v){*(volatile uint32_t *)(uintptr_t)a=v;}
// 장치 쓰기가 끝난 뒤 다음 레지스터에 접근하도록 DSB를 건다. 캐시를 비우는 명령은 아니다.
static inline void barrier(void){__asm__ volatile("dsb sy":::"memory");}
// 하위 32비트가 읽는 사이에 넘쳤는지 상위 워드를 두 번 본다. 바뀌었으면 둘 다 다시 읽는다.
static uint64_t ticks(void){uint32_t hi=rd(TIMER+4),lo=rd(TIMER);if(hi!=rd(TIMER+4)){hi=rd(TIMER+4);lo=rd(TIMER);}return ((uint64_t)hi<<32)|lo;}
// 링크된 패킷의 시작과 끝 주소 차이가 실제 접근 가능한 바이트 수다.
#define pack_size() ((uintptr_t)packed_end-(uintptr_t)packed)
#endif
#include "console.h"
/* DMA reset is global; no accelerator soft-reset exists. Never retry mid-model. */
// TX 제어 bit 2를 쓰면 양쪽 DMA가 함께 리셋된다. 비트가 스스로 내려가야 성공이며 코어 명령은 재시도하지 않는다.
static unsigned reset_dma(void){wr(TX,4);barrier(); uint64_t start=ticks();for(unsigned i=0;i<POLLS;i++){if(!(rd(TX)&4))return 0;if(ticks()-start>TIMEOUT)break;}return TIME;}
// 송신·수신 상태를 OR해 어느 쪽에서든 오류 비트가 서면 DMA 오류를 먼저 반환한다.
static unsigned health(uint32_t cmd,int check){uint32_t s=rd(CMD);if((rd(TX+SR)|rd(RX+SR))&ERR)return DMA;
 // CMD bit 31이 1인 응답은 코어의 명령 해석 오류나 입력 오류다.
 if(s>>31)return CORE;
 // 명령을 보낸 뒤에만 하위 28비트 에코를 대조한다. 상위 응답 비트는 비교에서 뺀다.
 if(check&&(s&0x0fffffffu)!=cmd)return ECHO;
 return 0;}
// 완료만 기다리면 고장도 시간 초과처럼 보인다. 대기 중에 DMA 오류, 코어 오류와 명령 에코도 확인한다.
static unsigned wait_bits(uint32_t addr,uint32_t mask,uint32_t want,uint32_t cmd,int check){uint64_t start=ticks();
 for(unsigned i=0;i<POLLS;i++){unsigned e=health(cmd,check);if(e)return e;
 // 관심 비트만 마스킹한다. 다른 상태 비트가 함께 켜져 있어도 요구한 조합이면 통과한다.
 uint32_t s=rd(addr);if((s&mask)==want)return 0;
 // DMA 완료를 기다리는데 SR bit 0(Halted)이 올라오면 더 기다리지 않고 정지 오류로 구분한다.
 if((addr==TX+SR||addr==RX+SR)&&(mask&IOC)&&(s&1))return HALTED;
 // 5초분의 틱을 넘기거나 폴링 10,000,000회를 소진하면 먼저 걸린 쪽에서 TIME을 반환한다.
 if(ticks()-start>TIMEOUT)break;}return TIME;}
// DMA는 LEN을 쓰는 순간 전송을 시작하므로 이전 상태를 지우고 주소를 먼저 설정한다.
static void launch(uint32_t base,uintptr_t ptr,uint32_t bytes){wr(base+SR,ACK);wr(base+ADDR,(uint32_t)ptr);barrier();wr(base+LEN,bytes);barrier();}
static unsigned inference(const struct model *m){volatile struct metrics *dst=&report.m[report.model];unsigned bytes=0;uint64_t start=ticks();
 // 실패하더라도 어느 명령에서 멈췄는지 알 수 있도록 실행 전에 행 번호와 명령을 기록한다.
 for(unsigned j=0;j<m->count;j++){const struct command *c=&m->cmd[j];report.row=j;report.code=c->code; unsigned e;
 // 최종 출력은 명령을 내기 전에 수신 DMA부터 준비한다. 설정된 버퍼보다 길거나 마지막 명령이 아니면 시작하지 않는다.
 if(c->rx){report.phase=1;if(c->rx!=m->n*2||c->rx>sizeof(result)||j+1!=m->count)return BOUNDS;
 // 출력 자리를 최솟값으로 채워 두어 수신되지 않은 출력이 남는 경우를 구별한다.
 for(unsigned i=0;i<m->n;i++)result[i]=(int16_t)0x8000;
 // 수신 바이트도 전송량에 더하고, 코어에 명령을 쓰기 전에 RX의 주소와 길이를 건다.
 bytes+=c->rx; launch(RX,(uintptr_t)result,c->rx);}
 // 명령을 쓴 직후 하위 비트가 방금 보낸 값인지, 코어와 DMA에 오류가 없는지 확인한다.
 report.phase=2;wr(CMD,c->code);barrier();if((e=health(c->code,1)))return e;
 // 송신 DMA 하나를 feature(0), kernel(1), bias(2)가 나눠 쓴다. 현재 전송이 끝나야 다음 ROUTE로 넘어간다.
 // 이 명령에 없는 입력은 건너뛴다. phase 3·4·5는 각각 feature·kernel·bias 송신이다.
 for(unsigned route=0;route<3;route++){const struct packet p=c->tx[route];if(!p.bytes)continue;report.phase=3+route;
 // 끝 주소를 더하는 대신 남은 크기로 범위를 확인한다. 32바이트 정렬, 짝수 길이, 26비트 길이 한도도 지켜야 한다.
 if(p.offset>pack_size()||p.bytes>pack_size()-p.offset||(p.offset&31)||(p.bytes&1)||p.bytes>=1u<<26)return BOUNDS;
 // ROUTE 쓰기가 반영됐는지 되읽는다. 다른 포트를 가리키면 패킷을 보내지 않는다.
 wr(ROUTE,route);barrier();if(rd(ROUTE)!=route)return ROUTING;
 // 패킷 시작 주소에 표의 오프셋을 더한다. 정렬용 패딩은 DMA 길이에 포함하지 않는다.
 bytes+=p.bytes;launch(TX,(uintptr_t)packed+p.offset,p.bytes);
 // TX는 새 IOC(bit 12)와 Idle(bit 1)이 모두 서야 끝난다. Idle만으로는 새 패킷의 완료를 알 수 없다.
 if((e=wait_bits(TX+SR,IOC|2,IOC|2,c->code,1)))return e;}
 // DMA 수신 완료와 가속기 DONE은 별개다. 출력을 받는 명령은 실제 수신 길이까지 확인한다.
 report.phase=6;if(c->rx){if((e=wait_bits(RX+SR,IOC|2,IOC|2,c->code,1)))return e;if(rd(RX+LEN)!=c->rx)return SHORT_RX;barrier();}
 // 하위 명령은 health에서 별도로 비교한다. 여기서는 상위 네 비트가 정확히 DONE(1)인지 기다린다.
 report.phase=7;if((e=wait_bits(CMD,0xf0000000u,DONE<<28,c->code,1)))return e;}
 // 시간 측정은 마지막 명령의 DONE까지다. 아래의 로짓 채점과 콘솔 출력은 포함하지 않는다.
 // 0틱이면 속도를 계산할 수 없다. 정상 측정값은 JTAG가 읽도록 하위·상위 32비트로 나눈다.
 uint64_t dt=ticks()-start;if(!dt)return CLOCK;dst->ticks_lo=(uint32_t)dt;dst->ticks_hi=(uint32_t)(dt>>32);
 // μs는 틱에 비례하고 FPS는 틱에 반비례한다. 각각 반올림하며 FPS는 1/1000 단위 정수로 남긴다.
 dst->us=(uint32_t)((dt*1000000u+TIMER_HZ/2)/TIMER_HZ);dst->milli_fps=(uint32_t)(((uint64_t)TIMER_HZ*1000+dt/2)/dt);
 // Q5.10을 실수로 바꿔 SNR과 예측 클래스를 보고, 정수 기준값과도 비교해 1 LSB 차이를 놓치지 않는다.
 double power=0,noise=0;unsigned top=0,ref=0,diffs=0;for(unsigned i=0;i<m->n;i++){int16_t v=result[i];dst->raw[i]=v;
 // 원시값을 1024로 나눈 뒤 FP32 기준과의 오차 제곱합과 기준값 제곱합을 따로 누적한다.
 double d=v/1024.0-m->gold[i];power+=m->gold[i]*m->gold[i];noise+=d*d;
 // 출력의 최댓값 인덱스를 찾는다. 엄격한 > 비교라 동점이면 앞 클래스가 남는다.
 if(v>result[top])top=i;
 // 실수 기준의 최댓값 인덱스도 같은 규칙으로 독립적으로 찾는다.
 if(m->gold[i]>m->gold[ref])ref=i;
 // 허용 오차 없이 정수 코드를 비교하므로 1 LSB만 달라도 차이 한 개로 센다.
 diffs+=(v!=m->raw[i]);}
 // 통과 여부와 별개로 예측 클래스·오차 수·원시값을 남겨 어떤 기준에서 틀렸는지 볼 수 있다.
 dst->top=top;dst->exact_errors=diffs;report.phase=8;summary(m,bytes);
 // 정수 워드와 top-1이 모두 맞고 오차 에너지×10⁵가 기준 에너지 이하여야 한다. 로그나 0 나눗셈 없이 50 dB를 판정한다.
 return (diffs||ref!=top||noise*100000.0>power)?SCORE:0; /* SNR >=50 dB, including zero noise */
}
// 이전 실행의 상태와 측정값이 섞이지 않도록 보고서 전체를 32비트 단위로 비운다.
void firmware(void){volatile uint32_t *p=(volatile uint32_t *)&report;for(unsigned i=0;i<sizeof(report)/4;i++)p[i]=0;
 // RUN 표식과 타이머 주파수를 공개하고 타이머를 켠다. 실제로 틱이 변하기 전까지는 CLOCK 오류로 둔다.
 serial_init();text("ZedBoard PS/DMA inference\r\n");report.state=0x52554e; report.model=1; report.timer_hz=TIMER_HZ;wr(TIMER+8,1);barrier();uint64_t t=ticks();unsigned e=CLOCK;
 // 최대 10,000번 읽는 동안 틱이 한 번이라도 바뀌면 타이머가 진행한다고 판단한다.
 for(unsigned i=0;i<10000;i++)if(ticks()!=t){e=0;break;}
 // 가속기에는 소프트 리셋이 없다. 시작 상태를 확인하고 DMA를 준비한 뒤 ResNet-20을 실행한다.
 // 시작 전에 CMD가 0이 아니면 이전 실행 흔적이 있는 상태다. 새 모델의 첫 명령을 보내지 않는다.
 if(!e&&rd(CMD)!=0)e=DIRTY;
 if(!e)e=reset_dma();
 // 양쪽의 이전 이벤트를 지우고 채널을 켠 뒤 TX와 RX 모두 Halted(bit 0)가 내려갔는지 확인한다.
 if(!e){wr(TX+SR,ACK);wr(RX+SR,ACK);wr(TX,RUN);wr(RX,RUN);barrier();e=wait_bits(TX+SR,1,0,0,0);if(!e)e=wait_bits(RX+SR,1,0,0,0);}
 if(!e)e=inference(&resnet20);
 // 리셋하면 단서가 사라지므로 오류 당시 CMD와 양쪽 SR을 먼저 저장하고 DMA 리셋 결과도 따로 남긴다.
 if(e){report.acc=rd(CMD);report.tx=rd(TX+SR);report.rx=rd(RX+SR);report.reset_failed=reset_dma();}
 // UART 실패 메시지는 오류 종류, 모델, 명령 행, 전송 단계를 함께 표시한다.
 if(e){field("FAIL error=",e);field(" model=",report.model);field(" row=",report.row);field(" phase=",report.phase);text("\r\n");}else text("PASS\r\n");
 // 보고서를 다 쓴 뒤 마지막에 PASS 표식이나 0xBAD00000에 원인을 합친 실패값을 공개한다.
 barrier();report.state=e?0xbad00000u|e:0x50415353u;barrier();}
