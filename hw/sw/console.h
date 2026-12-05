/* UART1, ZedBoard MIO48..49, 50 MHz refclk, CD=62 / BDIV=6 -> 115207 baud. */
#ifndef HOST_TEST
// PS UART1 레지스터의 시작 주소다. 호스트 시험에서는 이 주소에 접근하지 않는다.
#define UART 0xe0001000u
// 송수신을 끄고 인터럽트를 막은 뒤 FIFO를 리셋한다. 8N1과 분주값 62·6을 설정하고 송수신을 다시 켠다.
static void serial_init(void){wr(UART,0x28);wr(UART+0xc,0x3fff);wr(UART,3);wr(UART+4,0x20);wr(UART+0x18,62);wr(UART+0x34,6);wr(UART,0x14);}
// 상태 bit 4가 0일 때만 송신 FIFO에 쓴다. 100,000번을 기다려도 가득 차면 이 문자를 건너뛰어 추론이 멈추지 않는다.
static void emit(char c){for(unsigned i=0;i<100000;i++)if(!(rd(UART+0x2c)&16)){wr(UART+0x30,(unsigned char)c);break;}}
#else
// 호스트에서는 UART 초기화와 한 글자 출력을 모두 생략한다. 결과는 보고서로 확인한다.
static void serial_init(void){}
static void emit(char c){(void)c;}
#endif
static void text(const char *s){while(*s)emit(*s++);}
// 10으로 나눈 나머지는 낮은 자리부터 나오므로 버퍼에 모았다가 거꾸로 출력한다. 0도 한 글자 출력한다.
static void number(uint64_t x){char s[20];unsigned n=0;do{s[n++]=(char)('0'+x%10);x/=10;}while(x);while(n)emit(s[--n]);}
static void field(const char *name,uint64_t x){text(name);number(x);}
static void summary(const struct model *m,unsigned bytes){volatile struct metrics *s=&report.m[report.model];
 // 송수신 바이트 합과 타이머 주파수를 표시하고 보고서의 상·하위 워드를 합쳐 64비트 틱을 복원한다.
 text("resnet20");field(" bytes=",bytes);field(" ticks=",((uint64_t)s->ticks_hi<<32)|s->ticks_lo);field(" timer_Hz=",TIMER_HZ);
 // 저장된 milli-FPS를 정수부와 세 자리 소수부로 나눠 소수점 아래의 0도 빠뜨리지 않는다.
 field(" us=",s->us);field(" fps=",s->milli_fps/1000);emit('.');uint32_t frac=s->milli_fps%1000;emit((char)('0'+frac/100));emit((char)('0'+frac/10%10));emit((char)('0'+frac%10));
 // top은 최대 점수의 클래스 번호다. 차이가 난 워드 수와 부호 있는 Q5.10 원시값을 그대로 출력한다.
 field(" top=",s->top);field(" exact_errors=",s->exact_errors);text(" logits_raw_Q5.10=");for(unsigned i=0;i<m->n;i++){int v=s->raw[i];emit(' ');if(v<0){emit('-');v=-v;}number((unsigned)v);}text("\r\n");}
