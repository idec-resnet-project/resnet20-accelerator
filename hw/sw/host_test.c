/* Tests the compiled firmware logic, not the FPGA arithmetic or silicon throughput. */
#define HOST_TEST
#include "inference.c"
#include <assert.h>
#include <stdio.h>
#include <string.h>
const unsigned char packed[1] __attribute__((aligned(32)))={0};
static uint32_t ts,rs,trl,rrl,ta,ra,ack[2],acc,route,nrow,rxbytes,reset_count,nbytes,txbytes[3];
static int armed,inject;static uint64_t now;
static uint64_t ticks(void){return inject==CLOCK?0:(now+=100000);}
static uint32_t rd(uint32_t a){switch(a){case TX:return inject==12?4:trl;case RX:return rrl;case TX+SR:return ts;case RX+SR:return rs;
 case CMD:return acc;case ROUTE:return route^(inject==ROUTING);case RX+LEN:return rxbytes;default:assert(0);return 0;}}
static void wr(uint32_t a,uint32_t v){const struct model *m=report.model?&resnet20:&toy;
 const struct command *c=&m->cmd[report.row];
 switch(a){case TIMER+8:return;
 case TX:if(v&4){reset_count++;ts=rs=1;trl=rrl=0;armed=0;}else{trl=v;ts=0;}return;case RX:rrl=v;rs=0;return;
 case TX+SR:assert(v==ACK);ts&=~v;ack[0]=1;return;case RX+SR:assert(v==ACK);rs&=~v;ack[1]=1;return;
 case TX+ADDR:ta=v;return;case RX+ADDR:ra=v;return;
 case ROUTE:assert(v<=2);route=v;return;
 case RX+LEN:assert(!armed&&ack[1]&&!(ra&31)&&v==c->rx&&v<=20);armed=1;ack[1]=0;rxbytes=v;rs=0;return;
 case CMD:assert(v==c->code&&(!c->rx||armed));assert(!nrow||(acc>>28)==DONE);nrow++;acc=v|(2u<<28);
 if(!c->tx[0].bytes&&!c->tx[1].bytes)acc=v|(DONE<<28);
 if(inject==ECHO)acc^=1;
 if(inject==CORE)acc|=1u<<31;
 return;
 case TX+LEN:assert(ack[0]&&trl==RUN&&!(ta&31)&&v==c->tx[route].bytes&&ta==(uint32_t)(uintptr_t)packed+c->tx[route].offset);
 ack[0]=0;nbytes+=v;txbytes[route]+=v;ts=IOC|2;
 if(inject==DMA)ts|=0x40;
 if(inject==HALTED)ts=1;
 if(inject==TIME)ts=2; /* stale IDLE alone must not finish */
 if(route==0||route==2){acc=c->code|(DONE<<28);if(c->rx){assert(armed);armed=0;
 for(unsigned i=0;i<m->n;i++)result[i]=m->raw[i];
 if(inject==SCORE)result[0]++;
 if(inject==SHORT_RX)rxbytes-=2;
 rs=IOC|2;nbytes+=rxbytes;}}return;
 default:assert(0);}}
static void run(int failure,uint32_t expected){ts=rs=1;trl=rrl=acc=nrow=armed=reset_count=nbytes=0;memset(txbytes,0,sizeof(txbytes));inject=failure;
 if(failure==DIRTY)acc=1u<<28;
 host_size=failure==BOUNDS?1:600000;firmware();assert(report.state==expected);
 if(!failure){assert(nrow==35&&!armed&&reset_count==1);assert(nbytes==972+549544);assert(txbytes[0]==6528&&txbytes[1]==542344&&txbytes[2]==1618);
 assert(report.m[0].top==0&&report.m[1].top==3&&report.m[0].ticks_lo&&report.m[1].milli_fps);}
 else assert(reset_count>0);
 if(failure==12)assert(report.reset_failed==TIME);
}
int main(void){run(0,0x50415353);for(int i=TIME;i<=HALTED;i++)run(i,0xbad00000u|(uint32_t)i);
 run(12,0xbad00000u|TIME);puts("PASS: 35 commands, exact signed 16-bit payload lengths, RX before FC, current IOC + idle, alignment, logits/top1/timing; 12 injected failures including stuck reset");return 0;}
