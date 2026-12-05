# CIFAR-10 실제 이미지 10장

한 클래스에서 한 장씩 미리 고른 입력이에요. 입력과 가중치는 과거와 같지만 여기의 RTL 결과는 R8.2를 새로 컴파일해 얻었어요. 매 이미지마다 30개 명령을 실제 AXI 포트에 보내고 결과 10개를 확인해요. 10장을 한 프로세스에서 연속 실행하며 이미지를 바꿀 때 리셋하지 않아요. 출력 워드마다 READY를 두 클럭 내려 데이터·TLAST 유지도 확인해요. 이 작은 표본을 전체 CIFAR-10 정확도로 해석하지 마세요.

- `cases.csv`: 입력 SHA-256, 클래스, 독립 소프트웨어 고정소수점 모델의 부호 있는 정수 로짓.
- `cases/<이미지>/image.hex`: 32×32×3 Q5.10 입력. `reference.txt`는 별도 부동소수점 기준이에요.
- `replay.cpp`: DUT의 외부 AXI만 구동해요. 30개 명령은 FPGA에 보내는 테스트 입력이며 RTL 내부에 들어가지 않아요.
- `build.ps1` 뒤 `test.ps1`을 실행해요. Windows x64, Visual Studio C++ 빌드 도구와 동봉된 Verilator wheel을 사용해요.

이번 실행: [관측된 AXI 전송 및 로짓](../evidence/cifar-10-rtl.log) · [100개 정수값 대조](../evidence/cifar-10-checked.log).
