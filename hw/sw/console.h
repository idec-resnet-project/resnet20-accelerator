/* UART1, ZedBoard MIO48..49, 50 MHz refclk, CD=62 / BDIV=6 -> 115207 baud. */
#ifndef HOST_TEST
#define UART 0xe0001000u
static void serial_init(void){wr(UART,0x28);wr(UART+0xc,0x3fff);wr(UART,3);wr(UART+4,0x20);wr(UART+0x18,62);wr(UART+0x34,6);wr(UART,0x14);}
static void emit(char c){for(unsigned i=0;i<100000;i++)if(!(rd(UART+0x2c)&16)){wr(UART+0x30,(unsigned char)c);break;}}
#else
static void serial_init(void){}
static void emit(char c){(void)c;}
#endif
static void text(const char *s){while(*s)emit(*s++);}
static void number(uint64_t x){char s[20];unsigned n=0;do{s[n++]=(char)('0'+x%10);x/=10;}while(x);while(n)emit(s[--n]);}
static void field(const char *name,uint64_t x){text(name);number(x);}
static void summary(const struct model *m,unsigned bytes){volatile struct metrics *s=&report.m[report.model];
 text(report.model?"resnet20":"toy");field(" bytes=",bytes);field(" ticks=",((uint64_t)s->ticks_hi<<32)|s->ticks_lo);field(" timer_Hz=",TIMER_HZ);
 field(" us=",s->us);field(" fps=",s->milli_fps/1000);emit('.');uint32_t frac=s->milli_fps%1000;emit((char)('0'+frac/100));emit((char)('0'+frac/10%10));emit((char)('0'+frac%10));
 field(" top=",s->top);field(" exact_errors=",s->exact_errors);text(" logits_raw_Q5.10=");for(unsigned i=0;i<m->n;i++){int v=s->raw[i];emit(' ');if(v<0){emit('-');v=-v;}number((unsigned)v);}text("\r\n");}
