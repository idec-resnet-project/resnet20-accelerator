# 0. 보드 세팅

![](imgs/board.png)

# 1. git 다운로드

```bash

git clone -b feat/memory-hyunkeon-1.0.0 https://github.com/idec-resnet-project/resnet20-accelerator.git
```

# 2.  환경 변수 세팅 및 호환성 체크

2.1 [GnuWin32](https://sourceforge.net/projects/gnuwin32/) 설치

2.2 환경변수 추가

2.3 파이썬 가상환경 생성

```bash
./install.bat
```


# 3. rtl 소스 목록 수정

> [!CAUTION]
> 
> 아마 공통적인 필수 수정사항
> - axi_bottleneck.v로 수정 : .v 파일만 add module 가능
> - axi_lite_reg.sv로 수정 : .v파일에 sv 문법 있음 

* rtl 소스 목록(resnet20-accelerator\hw\read_rtl.tcl) 수정

> [!CAUTION]
>
> 영상에 누락된 수정사항
> - [Makefile](Makefile)의 line 4  본인의 Zedboard 포트로 수정할 것.
> ```bash
> UART_COM ?= COM3
> ```

# 4. 바뀐 rtl에 맞춰 블록 디자인 수정.

```bash
make bd_open
```

# 5. vitis project 리빌드

```bash
make vitis_open
```

# 6. implementation

```bash
make bd_generate_bitstream
```

# 7. on-board testbench
```bash
make vitis_debug
```
- 또는 6, 7 통합해서 all 실행
```bash
make all
```

# 7. 결과 공유

```bash
make output
```

# 8. git 올리기

```bash
./clean.bat
```