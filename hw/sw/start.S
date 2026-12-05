.syntax unified
.cpu cortex-a9
.arm
/* 예외 벡터를 실행 가능한 섹션에 두고 32바이트 경계에 맞춘다. ddr.ld가 이 섹션을 맨 앞에 보존한다. */
.section .vectors,"ax",%progbits
.balign 32
.global _start
_start:
 b reset
 /* 첫 벡터만 reset으로 간다. 남은 일곱 예외 벡터는 같은 fault 처리기로 분기한다. */
 .rept 7
 b fault
 .endr
reset:
 /* 감독자 모드(0x13)로 들어가 IRQ와 FIQ를 막고 C 호출 전에 링커가 정한 스택 끝을 SP로 쓴다. */
 cpsid if, #0x13
 ldr sp,=__stack_top
 ldr r0,=_start
 /* CP15의 VBAR에 벡터 표 시작 주소를 쓴다. 이후 예외도 이 펌웨어의 표에서 받는다. */
 mcr p15,0,r0,c12,c0,0
 mrc p15,0,r0,c1,c0,0
 /* SCTLR의 V 비트(13)를 지워 높은 고정 벡터 대신 VBAR를 쓰고 ISB로 변경을 반영한다. */
 bic r1,r0,#(1<<13)
 mcr p15,0,r1,c1,c0,0
 isb
 /* 기존 SCTLR의 MMU(bit 0)나 데이터 캐시(bit 2)가 켜져 있으면 주소 변환과 DMA 일관성을 전제할 수 없어 중단한다. */
 tst r0,#5                 @ Cold launch only: MMU and D-cache must be off.
 bne bad_boot
 ldr r0,=0xf8f02100       @ PL310 L2 control
 ldr r0,[r0]
 /* PL310 제어 bit 0은 L2 캐시 활성 표시다. 이 펌웨어는 캐시를 정리하지 않으므로 켜져 있으면 실행하지 않는다. */
 tst r0,#1
 bne bad_boot
 /* ELF에 파일 바이트가 없는 BSS는 시작부터 끝 직전까지 직접 0으로 채운다. */
 ldr r0,=__bss_start
 ldr r1,=__bss_end
 mov r2,#0
1: cmp r0,r1
 /* 아직 끝보다 낮은 주소면 4바이트를 쓰고 포인터를 4만큼 전진시킨다. 1b는 앞쪽의 1: 표지다. */
 strlo r2,[r0],#4
 blo 1b
 /* 초기화를 마쳐야 C 추론 코드로 간다. 반환해도 운영체제로 돌아가지 않고 아래 대기 루프에 머문다. */
 bl firmware
.global finished
finished:
 /* 마지막 메모리 쓰기를 마친 뒤 이벤트를 기다린다. 깨어나도 대기로 돌아가 JTAG가 결과를 읽을 수 있다. */
 dsb sy
 wfe
 b finished
bad_boot:
 /* 부팅 전제 위반은 0xe1, 예외 벡터 진입은 0xe2로 구별한다. */
 mov r1,#0xe1
 b fatal
fault:
 mov r1,#0xe2
fatal:
 /* 치명 오류는 C의 UART 출력 없이 DDR 보고서 첫 워드에 원인을 남기고 대기한다. */
 ldr r0,=report
 str r1,[r0]
 b finished
