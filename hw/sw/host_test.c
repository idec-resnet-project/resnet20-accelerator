/* Tests the compiled firmware logic, not the FPGA arithmetic or silicon throughput. */
// 실제 MMIO 대신 아래 rd·wr·ticks 모형을 택하되, 판정과 실패 처리는 보드용 C 코드를 그대로 실행한다.
#define HOST_TEST
#include "inference.c"
#include <assert.h>
#include <stdio.h>
#include <string.h>
// DMA 주소 계산만 확인하는 모형이라 패킷 본문을 읽지 않는다. 기준 주소의 32바이트 정렬은 유지한다.
const unsigned char packed[1] __attribute__((aligned(32)))={0};
static uint32_t ts,rs,trl,rrl,ta,ra,ack[2],acc,route,nrow,rxbytes,reset_count,nbytes,txbytes[3];
static int armed,inject;static uint64_t now;
// 보통은 읽을 때마다 100,000틱 전진하지만 CLOCK 주입 때는 0에 고정해 멈춘 타이머를 재현한다.
static uint64_t ticks(void){return inject==CLOCK?0:(now+=100000);}
// 오류 12에서는 TX 리셋 비트(4)가 계속 읽힌다. 그 밖에는 모형에 저장한 채널 제어·상태를 돌려준다.
static uint32_t rd(uint32_t a){switch(a){case TX:return inject==12?4:trl;case RX:return rrl;case TX+SR:return ts;case RX+SR:return rs;
 // ROUTING은 되읽은 경로의 최하위 비트를 뒤집는다. RX 길이는 예약값이 아니라 모형의 실제 수신량을 보여 준다.
 case CMD:return acc;case ROUTE:return route^(inject==ROUTING);case RX+LEN:return rxbytes;default:assert(0);return 0;}}
static void wr(uint32_t a,uint32_t v){const struct model *m=&resnet20;
 const struct command *c=&m->cmd[report.row];
 // 모형의 시간은 ticks()가 진행시키므로 하드웨어 타이머 제어 쓰기에는 할 일이 없다.
 switch(a){case TIMER+8:return;
 // 리셋은 송수신을 함께 정지시키고 예약한 RX를 푼다. RUN을 쓰면 해당 채널만 Halted가 내려간다.
 case TX:if(v&4){reset_count++;ts=rs=1;trl=rrl=0;armed=0;}else{trl=v;ts=0;}return;case RX:rrl=v;rs=0;return;
 // ACK는 1을 쓴 비트만 지운다. 새 LEN 전에 이전 완료 표시를 지웠는지 채널별로 기억한다.
 case TX+SR:assert(v==ACK);ts&=~v;ack[0]=1;return;case RX+SR:assert(v==ACK);rs&=~v;ack[1]=1;return;
 // 주소 쓰기만으로는 전송하지 않는다. 뒤의 LEN 쓰기에서 이 값을 검사한다.
 case TX+ADDR:ta=v;return;case RX+ADDR:ra=v;return;
 // 송신 목적지는 feature(0), kernel(1), bias(2) 중 하나여야 한다.
 case ROUTE:assert(v<=2);route=v;return;
 // RX 예약 전에 ACK했는지, 주소가 32바이트 정렬인지, 요청 길이가 명령과 같고 20바이트 이하인지 검사한다.
 case RX+LEN:assert(!armed&&ack[1]&&!(ra&31)&&v==c->rx&&v<=20);armed=1;ack[1]=0;rxbytes=v;rs=0;return;
 // 코어 명령은 이전 DONE과 필요한 RX 예약 뒤에만 받는다. 상위 응답을 2로 두고 처리 중임을 나타낸다.
 case CMD:assert(report.model==1&&report.row==nrow&&nrow<30);assert(v==c->code&&(!c->rx||armed));assert(!nrow||(acc>>28)==DONE);nrow++;acc=v|(2u<<28);
 // feature와 kernel을 보내지 않는 행은 모형에서 즉시 DONE으로 바꾼다. 연산 시간을 재는 시험이 아니다.
 if(!c->tx[0].bytes&&!c->tx[1].bytes)acc=v|(DONE<<28);
 // 명령 에코 한 비트만 뒤집는다. 응답 비트가 정상이더라도 잘못 쓴 명령을 검출해야 한다.
 if(inject==ECHO)acc^=1;
 // 코어 오류 응답을 흉내 내기 위해 CMD의 최상위 비트를 세운다.
 if(inject==CORE)acc|=1u<<31;
 return;
 // TX 시작 때 ACK·RUN·32바이트 정렬뿐 아니라 해당 ROUTE의 길이와 패킷 절대 주소까지 비교한다.
 case TX+LEN:assert(ack[0]&&trl==RUN&&!(ta&31)&&v==c->tx[route].bytes&&ta==(uint32_t)(uintptr_t)packed+c->tx[route].offset);
 // 한 번 쓴 ACK를 소모하고 경로별 바이트를 센다. 정상 완료 상태는 IOC와 Idle이 함께 선 값이다.
 ack[0]=0;nbytes+=v;txbytes[route]+=v;ts=IOC|2;
 // DMA 디코드 오류(bit 6)를 완료 상태에 섞어도 성공 대신 DMA 오류가 나야 한다.
 if(inject==DMA)ts|=0x40;
 // IOC 없이 Halted만 남겨 채널 정지와 시간 초과를 구별하게 한다.
 if(inject==HALTED)ts=1;
 // Idle만 남겨 이전 전송의 유휴 상태를 새 IOC로 오인하지 않고 시간 초과하는지 본다.
 if(inject==TIME)ts=2; /* stale IDLE alone must not finish */
 // INPUT은 feature, MAC 명령은 bias가 마지막 송신이다. 여기서 DONE을 세우고 출력이 있으면 예약된 RX를 소모한다.
 if(route==0||route==2){acc=c->code|(DONE<<28);if(c->rx){assert(armed);armed=0;
 // 산술 결과를 다시 계산하지 않고 보관한 정수 기준값을 써서 펌웨어의 수신·채점 절차를 시험한다.
 for(unsigned i=0;i<m->n;i++)result[i]=m->raw[i];
 // 첫 로짓을 1 LSB만 바꿔 작은 차이도 정수 워드 검사가 잡는지 본다.
 if(inject==SCORE)result[0]++;
 // 로짓 한 워드(2바이트)가 빠졌다고 보고해 완료 표시와 별도로 길이 검사가 실패하게 한다.
 if(inject==SHORT_RX)rxbytes-=2;
 // 짧은 수신도 완료 이벤트는 발생한다. 바이트 합계에는 실제로 받았다고 보고한 양만 더한다.
 rs=IOC|2;nbytes+=rxbytes;}}return;
 default:assert(0);}}
static void run(int failure,uint32_t expected){ts=rs=1;trl=rrl=acc=nrow=armed=reset_count=nbytes=0;memset(txbytes,0,sizeof(txbytes));inject=failure;
 // DIRTY는 첫 명령 전에 CMD에 이전 DONE이 남아 있는 상황이다.
 if(failure==DIRTY)acc=1u<<28;
 // BOUNDS에서는 모형이 알리는 패킷 전체 크기만 1바이트로 줄인다. 실행 뒤 오류 코드를 포함한 상태값을 대조한다.
 host_size=failure==BOUNDS?1:600000;firmware();assert(report.state==expected);
 // 정상 경로는 ResNet 30행, 리셋 1회, 미처리 RX 0개다. 총 송수신량과 경로별 송신량도 별도로 맞춘다.
 if(!failure){assert(nrow==30&&!armed&&reset_count==1);assert(nbytes==549544&&rxbytes==20);assert(txbytes[0]==6144&&txbytes[1]==541792&&txbytes[2]==1588);
 // 예약 슬롯이 비어 있고 ResNet의 예측 클래스가 3인지 확인한다. 가상 틱과 FPS가 기록됐는지도 보되 보드 성능으로 해석하지 않는다.
 assert(!report.m[0].ticks_lo&&report.m[1].top==3&&report.m[1].ticks_lo&&report.m[1].milli_fps);}
 // 실패를 보고할 때는 원인에 상관없이 DMA 리셋을 한 번 이상 시도해야 한다.
 else assert(reset_count>0);
 // 리셋 자체가 멈추면 원래 실패 상태와 별도로 복구 시도의 시간 초과도 보고서에 남아야 한다.
 if(failure==12)assert(report.reset_failed==TIME);
}
// 정상 PASS를 먼저 확인하고 TIME부터 HALTED까지 각 주입 원인과 실패 상태 하위 코드가 일치하는지 본다.
int main(void){run(0,0x50415353);for(int i=TIME;i<=HALTED;i++)run(i,0xbad00000u|(uint32_t)i);
 // 열두 번째는 별도의 리셋 고착 시나리오다. 새 오류 번호가 아니라 기존 TIME 코드로 보고해야 한다.
 run(12,0xbad00000u|TIME);puts("PASS: ResNet20 only, 30 commands, 549544 DMA bytes, exact signed 16-bit payload lengths, RX before FC, current IOC + idle, alignment, logits/top1/timing; 12 injected failures including stuck reset");return 0;}
