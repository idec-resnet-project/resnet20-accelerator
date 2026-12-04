.section .rodata.packet,"a",%progbits
.balign 32
.global packed, packed_end
packed: .incbin "build/pack.bin"
packed_end:
