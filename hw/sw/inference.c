#include <stdint.h>
#include <stddef.h>

// PS가 쓰는 레지스터 주소다. CMD는 가속기에 명령을 보내고, ROUTE는 DMA 송신 데이터의 목적지를 고른다.
#define CMD 0x60000000u
#define ROUTE 0x60001000u
#define TX 0x40400000u
#define RX (TX+0x30u)
#define TIMER 0xf8f00200u
#ifndef TIMER_HZ
#define TIMER_HZ 333333333u
#endif
#define SR 4u
#define ADDR 0x18u
#define LEN 0x28u
#define IOC 0x1000u
#define ERR 0x4770u
#define ACK 0x7000u
#define RUN (1u|IOC)
#define DONE 1u
#define POLLS 10000000u
#define TIMEOUT ((uint64_t)TIMER_HZ*5)
// 명령 한 줄에는 송신 패킷 세 종류의 위치·길이와 최종 출력의 수신 길이가 들어간다. 길이 단위는 바이트다.
struct packet { uint32_t offset,bytes; };
struct command { uint32_t code; struct packet tx[3]; uint32_t rx; };
struct model { const struct command *cmd; unsigned count,n; double gold[10]; int16_t raw[10]; };
#include "build/models.h"
extern const unsigned char packed[],packed_end[];
static volatile int16_t result[16] __attribute__((aligned(32)));
/* Fixed debugger ABI: all fields are little-endian 32-bit words. */
// JTAG에서도 같은 배치로 읽는 결과다. 실패하면 model, row, phase로 어느 명령의 어느 전송에서 멈췄는지 찾는다.
struct metrics { uint32_t ticks_lo,ticks_hi,us,milli_fps,top,exact_errors; int32_t raw[10]; };
volatile struct report { uint32_t state,model,row,phase,code,acc,tx,rx,reset_failed,timer_hz; struct metrics m[2]; } report __attribute__((section(".report")));
_Static_assert(sizeof(struct report)==42*4,"report ABI");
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
static inline void barrier(void){__asm__ volatile("dsb sy":::"memory");}
static uint64_t ticks(void){uint32_t hi=rd(TIMER+4),lo=rd(TIMER);if(hi!=rd(TIMER+4)){hi=rd(TIMER+4);lo=rd(TIMER);}return ((uint64_t)hi<<32)|lo;}
#define pack_size() ((uintptr_t)packed_end-(uintptr_t)packed)
#endif
#include "console.h"
/* DMA reset is global; no accelerator soft-reset exists. Never retry mid-model. */
static unsigned reset_dma(void){wr(TX,4);barrier(); uint64_t start=ticks();for(unsigned i=0;i<POLLS;i++){if(!(rd(TX)&4))return 0;if(ticks()-start>TIMEOUT)break;}return TIME;}
static unsigned health(uint32_t cmd,int check){uint32_t s=rd(CMD);if((rd(TX+SR)|rd(RX+SR))&ERR)return DMA;
 if(s>>31)return CORE;
 if(check&&(s&0x0fffffffu)!=cmd)return ECHO;
 return 0;}
// 완료만 기다리면 고장도 시간 초과처럼 보인다. 대기 중에 DMA 오류, 코어 오류와 명령 에코도 확인한다.
static unsigned wait_bits(uint32_t addr,uint32_t mask,uint32_t want,uint32_t cmd,int check){uint64_t start=ticks();
 for(unsigned i=0;i<POLLS;i++){unsigned e=health(cmd,check);if(e)return e;
 uint32_t s=rd(addr);if((s&mask)==want)return 0;
 if((addr==TX+SR||addr==RX+SR)&&(mask&IOC)&&(s&1))return HALTED;
 if(ticks()-start>TIMEOUT)break;}return TIME;}
// DMA는 LEN을 쓰는 순간 전송을 시작하므로 이전 상태를 지우고 주소를 먼저 설정한다.
static void launch(uint32_t base,uintptr_t ptr,uint32_t bytes){wr(base+SR,ACK);wr(base+ADDR,(uint32_t)ptr);barrier();wr(base+LEN,bytes);barrier();}
static unsigned inference(const struct model *m){volatile struct metrics *dst=&report.m[report.model];unsigned bytes=0;uint64_t start=ticks();
 for(unsigned j=0;j<m->count;j++){const struct command *c=&m->cmd[j];report.row=j;report.code=c->code; unsigned e;
 // 최종 출력은 명령을 내기 전에 수신 DMA부터 준비한다. 설정된 버퍼보다 길거나 마지막 명령이 아니면 시작하지 않는다.
 if(c->rx){report.phase=1;if(c->rx!=m->n*2||c->rx>sizeof(result)||j+1!=m->count)return BOUNDS;
 for(unsigned i=0;i<m->n;i++)result[i]=(int16_t)0x8000;
 bytes+=c->rx; launch(RX,(uintptr_t)result,c->rx);}
 report.phase=2;wr(CMD,c->code);barrier();if((e=health(c->code,1)))return e;
 // 송신 DMA 하나를 feature(0), kernel(1), bias(2)가 나눠 쓴다. 현재 전송이 끝나야 다음 ROUTE로 넘어간다.
 for(unsigned route=0;route<3;route++){const struct packet p=c->tx[route];if(!p.bytes)continue;report.phase=3+route;
 if(p.offset>pack_size()||p.bytes>pack_size()-p.offset||(p.offset&31)||(p.bytes&1)||p.bytes>=1u<<26)return BOUNDS;
 wr(ROUTE,route);barrier();if(rd(ROUTE)!=route)return ROUTING;
 bytes+=p.bytes;launch(TX,(uintptr_t)packed+p.offset,p.bytes);
 if((e=wait_bits(TX+SR,IOC|2,IOC|2,c->code,1)))return e;}
 // DMA 수신 완료와 가속기 DONE은 별개다. 출력을 받는 명령은 실제 수신 길이까지 확인한다.
 report.phase=6;if(c->rx){if((e=wait_bits(RX+SR,IOC|2,IOC|2,c->code,1)))return e;if(rd(RX+LEN)!=c->rx)return SHORT_RX;barrier();}
 report.phase=7;if((e=wait_bits(CMD,0xf0000000u,DONE<<28,c->code,1)))return e;}
 // 시간 측정은 마지막 명령의 DONE까지다. 아래의 로짓 채점과 콘솔 출력은 포함하지 않는다.
 uint64_t dt=ticks()-start;if(!dt)return CLOCK;dst->ticks_lo=(uint32_t)dt;dst->ticks_hi=(uint32_t)(dt>>32);
 dst->us=(uint32_t)((dt*1000000u+TIMER_HZ/2)/TIMER_HZ);dst->milli_fps=(uint32_t)(((uint64_t)TIMER_HZ*1000+dt/2)/dt);
 // Q5.10을 실수로 바꿔 SNR과 예측 클래스를 보고, 정수 기준값과도 비교해 1 LSB 차이를 놓치지 않는다.
 double power=0,noise=0;unsigned top=0,ref=0,diffs=0;for(unsigned i=0;i<m->n;i++){int16_t v=result[i];dst->raw[i]=v;
 double d=v/1024.0-m->gold[i];power+=m->gold[i]*m->gold[i];noise+=d*d;
 if(v>result[top])top=i;
 if(m->gold[i]>m->gold[ref])ref=i;
 diffs+=(v!=m->raw[i]);}
 dst->top=top;dst->exact_errors=diffs;report.phase=8;summary(m,bytes);
 return (diffs||ref!=top||noise*100000.0>power)?SCORE:0; /* SNR >=50 dB, including zero noise */
}
void firmware(void){volatile uint32_t *p=(volatile uint32_t *)&report;for(unsigned i=0;i<sizeof(report)/4;i++)p[i]=0;
 serial_init();text("ZedBoard PS/DMA inference\r\n");report.state=0x52554e; report.timer_hz=TIMER_HZ;wr(TIMER+8,1);barrier();uint64_t t=ticks();unsigned e=CLOCK;
 for(unsigned i=0;i<10000;i++)if(ticks()!=t){e=0;break;}
 // 가속기에는 소프트 리셋이 없다. 시작 상태를 확인하고 DMA를 준비한 뒤 Toy가 통과해야 ResNet-20을 실행한다.
 if(!e&&rd(CMD)!=0)e=DIRTY;
 if(!e)e=reset_dma();
 if(!e){wr(TX+SR,ACK);wr(RX+SR,ACK);wr(TX,RUN);wr(RX,RUN);barrier();e=wait_bits(TX+SR,1,0,0,0);if(!e)e=wait_bits(RX+SR,1,0,0,0);}
 if(!e){report.model=0;e=inference(&toy);}if(!e){report.model=1;e=inference(&resnet20);}
 if(e){report.acc=rd(CMD);report.tx=rd(TX+SR);report.rx=rd(RX+SR);report.reset_failed=reset_dma();}
 if(e){field("FAIL error=",e);field(" model=",report.model);field(" row=",report.row);field(" phase=",report.phase);text("\r\n");}else text("PASS\r\n");
 barrier();report.state=e?0xbad00000u|e:0x50415353u;barrier();}
