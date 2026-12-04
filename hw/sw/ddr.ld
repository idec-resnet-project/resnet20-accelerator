ENTRY(_start)
MEMORY { DDR (rwx) : ORIGIN = 0x01000000, LENGTH = 16M }
PHDRS { info PT_LOAD FLAGS(6); image PT_LOAD FLAGS(5); vars PT_LOAD FLAGS(6); }
SECTIONS {
 .report (NOLOAD) : { KEEP(*(.report)) } >DDR :info
 ASSERT(SIZEOF(.report)<=4096,"report overflow")
 .text 0x01001000 : { KEEP(*(.vectors)) *(.text*) } >DDR :image
 .rodata : { *(.rodata*) } >DDR :image
 .data ALIGN(32) : { *(.data*) } >DDR :vars
 .bss ALIGN(32) (NOLOAD) : { __bss_start = .; *(.bss*) *(COMMON) . = ALIGN(8); __bss_end = .; . += 16384; __stack_top = .; } >DDR :vars
 /DISCARD/ : { *(.comment) *(.ARM.exidx*) *(.ARM.extab*) *(.eh_frame*) }
}
