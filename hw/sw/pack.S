/* 패킷 바이트를 읽기 전용 데이터 섹션에 실어 펌웨어 ELF와 함께 DDR에 적재한다. */
.section .rodata.packet,"a",%progbits
/* pack.bin 안의 각 오프셋은 32의 배수다. 첫 바이트도 32바이트 경계에 두어 실제 DMA 주소를 맞춘다. */
.balign 32
.global packed, packed_end
/* C의 packed는 별도 포인터 변수가 아니라 아래에 그대로 삽입한 파일의 첫 바이트 주소다. */
packed: .incbin "build/pack.bin"
/* 마지막 바이트 바로 뒤를 가리킨다. packed_end에서 packed를 빼면 패딩까지 포함한 전체 길이가 된다. */
packed_end:
