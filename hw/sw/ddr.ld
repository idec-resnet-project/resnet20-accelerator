/* 벡터 표의 _start가 실행 진입점이다. 적재용 DDR 512 MiB 중 이 ELF에는 아래 16 MiB만 배정한다. */
ENTRY(_start)
MEMORY { DDR (rwx) : ORIGIN = 0x01000000, LENGTH = 16M }
/* ELF 적재 세그먼트를 보고서·코드·변수로 나눈다. 플래그 6은 읽기/쓰기, 5는 읽기/실행이다. */
PHDRS { info PT_LOAD FLAGS(6); image PT_LOAD FLAGS(5); vars PT_LOAD FLAGS(6); }
SECTIONS {
 /* JTAG가 읽는 보고서는 DDR 첫 주소 0x01000000에 둔다. NOLOAD라 파일 안에 초기화 데이터를 넣지 않는다. */
 .report (NOLOAD) : { KEEP(*(.report)) } >DDR :info
 /* 보고서가 4 KiB를 넘어 다음 페이지의 코드와 겹치면 링크를 중단한다. */
 ASSERT(SIZEOF(.report)<=4096,"report overflow")
 /* 0x01001000의 첫 명령은 예외 벡터여야 한다. KEEP은 사용 여부와 관계없이 벡터 섹션을 보존한다. */
 .text 0x01001000 : { KEEP(*(.vectors)) *(.text*) } >DDR :image
 /* 상수와 .rodata.packet을 같은 적재 세그먼트에 모은다. 패킷의 32바이트 정렬은 입력 섹션에서 온다. */
 .rodata : { *(.rodata*) } >DDR :image
 .data ALIGN(32) : { *(.data*) } >DDR :vars
 /* BSS 끝을 8바이트에 맞춰 시작 코드의 4바이트 초기화를 보장한다. 그 뒤 16 KiB는 BSS와 별개로 아래로 자라는 스택에 남긴다. */
 .bss ALIGN(32) (NOLOAD) : { __bss_start = .; *(.bss*) *(COMMON) . = ALIGN(8); __bss_end = .; . += 16384; __stack_top = .; } >DDR :vars
 /* 별도 런타임이 없는 이미지라 컴파일러 설명문과 예외 되감기 표는 최종 ELF에서 뺀다. */
 /DISCARD/ : { *(.comment) *(.ARM.exidx*) *(.ARM.extab*) *(.eh_frame*) }
}
