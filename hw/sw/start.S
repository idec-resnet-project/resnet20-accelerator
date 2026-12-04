.syntax unified
.cpu cortex-a9
.arm
.section .vectors,"ax",%progbits
.balign 32
.global _start
_start:
 b reset
 .rept 7
 b fault
 .endr
reset:
 cpsid if, #0x13
 ldr sp,=__stack_top
 ldr r0,=_start
 mcr p15,0,r0,c12,c0,0
 mrc p15,0,r0,c1,c0,0
 bic r1,r0,#(1<<13)
 mcr p15,0,r1,c1,c0,0
 isb
 tst r0,#5                 @ Cold launch only: MMU and D-cache must be off.
 bne bad_boot
 ldr r0,=0xf8f02100       @ PL310 L2 control
 ldr r0,[r0]
 tst r0,#1
 bne bad_boot
 ldr r0,=__bss_start
 ldr r1,=__bss_end
 mov r2,#0
1: cmp r0,r1
 strlo r2,[r0],#4
 blo 1b
 bl firmware
.global finished
finished:
 dsb sy
 wfe
 b finished
bad_boot:
 mov r1,#0xe1
 b fatal
fault:
 mov r1,#0xe2
fatal:
 ldr r0,=report
 str r1,[r0]
 b finished
