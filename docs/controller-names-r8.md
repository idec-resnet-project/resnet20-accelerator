# R8 컨트롤러 신호 이름

기준은 [진혁의 11월 19일 초안](https://github.com/idec-resnet-project/resnet20-accelerator/blob/44d23a0f3af6b5e5d1f0d08296b5dd004c148637/rtl/compute/controller.sv), [11월 23일 Toy FSM](https://github.com/idec-resnet-project/resnet20-accelerator/blob/99fc7396eac9a7e028062558be1a32d01639ccc7/rtl/compute/controller.sv), 로컬 R2 Toy·ResNet의 `SIGNAL_NAMES.md`예요. 예전 코드가 아직 연결하지 않은 포트를 되살리는 대신, 지금도 같은 값을 다루는 이름을 복원했어요. 특히 R2 대조표의 ‘원본’은 개인 R2 ZIP을 뜻해요. 11월 23일 Git 원본과 같다는 뜻은 아니에요.

| 파형에서 찾을 이름 | 뜻 |
|---|---|
| `cfg_update` / `decoded_command` / `layer_state` | IDLE에서 저장한 명령 / 그 명령의 조합 디코드 / DECODE 에지에 저장한 연산이에요. |
| `state_now` / `resp_state` | 내부 one-hot 상태와 소프트웨어가 읽는 응답 코드예요. 같은 숫자로 해석하면 안 돼요. |
| `cnt_output` / `cnt_result` | 전자는 BRAM에 **저장한** 워드 수, 후자는 DMA가 **수락한** 워드 수예요. |
| `addr_krow`, `addr_kcol` / `addr_wr_row`, `addr_wr_col` | 지금 발행하는 커널 탭과 돌아온 결과의 쓰기 좌표는 따로 세요. |
| `feature_last_index` / `output_words_before_gap` | 3,072개 입력의 마지막 번호는 3,071이고, 16,384개 결과의 개수는 16,384예요. |
| `run_end` / `drain_end` / `dma_result_last_hk` | 마지막 입력 슬롯 발행 / 저장 개수 확인 / 마지막 DMA 워드 수락이에요. `_hk`는 같은 에지에 valid와 ready가 모두 1인 전송을 뜻해요. |
| `addr_in_row_s1` / `feature_out_of_bounds_s2` / `kmem_rd_addr_s3` | 새 파이프라인은 기능 이름 뒤에 단계를 붙였어요. `s1`은 발행 에지 E0 직후예요. |

## 팀 브랜치에서 확인한 범위

아래 17개 브랜치의 파일 트리와 대표 RTL을 대조했어요. 같은 커밋이나 같은 파일 내용은 별개 관례로 중복 집계하지 않았어요. 공통 컨트롤러·래퍼는 `clk/nrst`, `in_enable/out_enable`, `dma_feature_valid/ready/last` 계열을 써요. 일부 코어는 `rst_n`, `valid_in/valid_out`을 써요. 하나를 팀 전체의 공식 규칙으로 단정하지 않고, 컨트롤러와 코어가 만나는 기존 포트 이름을 유지했어요. 메모리는 주소·쓰기 enable을, DMA는 valid/ready를 사용해요. BRAM 읽기 포트에 없는 ready를 새로 만들지는 않았어요.

| 확인한 브랜치 | 대표 소스(확인 시점 커밋) |
|---|---|
| `develop-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/mac.v) |
| `feat/core-CHS` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/mac.v) |
| `feat/core-LHS-1.0.0` | [mac_packed_lhs.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/1176f3b56a240301147eb976ce0936debb8e4e14/rtl_finished/mac_packed_lhs.v) |
| `feat/core-hyeji-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/c6b6991e5cd9d9d8026cefb2fa4306ef44edd95c/rtl/core/controller.sv) · [mac_32bit.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/c6b6991e5cd9d9d8026cefb2fa4306ef44edd95c/rtl/core/mac_32bit.v) |
| `feat/core-jaegwang-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/c8d522db9dad33a553a1cc20121bad70e870cee1/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/c8d522db9dad33a553a1cc20121bad70e870cee1/mac.v) |
| `feat/core-kyungEun-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/c732519a835de2cc3f17b1d7fe15d99f84a44155/rtl/compute/controller.sv) · [mac_packed.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/c732519a835de2cc3f17b1d7fe15d99f84a44155/rtl/compute/mac_packed.v) |
| `feat/core-kyungEun-1.0.1` | [mac_packed_KKE.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/be5ee17307d00389f8e83b076afae71df3c893f4/rtl/compute/mac_packed_KKE.v) |
| `feat/core-kyungEun-1.0.2` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/f4cdccb231bf610ff6d160c3e292a4b7ed6da349/rtl/compute/controller.sv) |
| `feat/core-seongjin-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/mac.v) |
| `feat/core-yjw-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/30371332d40700b847584aae7273c3e38c123a59/rtl/compute/controller.sv) · [mac_accumulator.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/30371332d40700b847584aae7273c3e38c123a59/rtl_finished/mac_accumulator.v) |
| `feat/memory-hansul-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/mac.v) |
| `feat/memory-hyunkeon-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/f3401418ce05fbaaeeca9aefac56b37731bfdcea/rtl/compute/controller.sv) · [mac_packed_lhs.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/f3401418ce05fbaaeeca9aefac56b37731bfdcea/rtl/core/mac_packed_lhs.v) |
| `feat/memory-jihye-1.0.0` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/1e05524977319f18a5ece4ff215d9a19d677beb1/rtl/compute/controller.sv) · [mac_packed_lhs.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/1e05524977319f18a5ece4ff215d9a19d677beb1/rtl/core_lhs/mac_packed_lhs.v) |
| `feat/memory-jinhyeok-1.0.1` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/9a5acbabafbaeec2e62e61d610b8b8d7d6f18892/rtl/compute/controller.sv) · [mac_accumulate.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/9a5acbabafbaeec2e62e61d610b8b8d7d6f18892/rtl/core/mac_accumulate.v) |
| `main` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/00e8fa75293ee33ae000ac3cc1b47c9164ab90d1/rtl/compute/mac.v) |
| `template` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/3a572b0316cf715f4a4132b39d9c4570841fdcff/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/3a572b0316cf715f4a4132b39d9c4570841fdcff/rtl/compute/mac.v) |
| `testbench_resnet20` | [controller.sv](https://github.com/idec-resnet-project/resnet20-accelerator/blob/4cbdfef45eaf737fd17fe5be872a44031bf5d2e4/rtl/compute/controller.sv) · [mac.v](https://github.com/idec-resnet-project/resnet20-accelerator/blob/4cbdfef45eaf737fd17fe5be872a44031bf5d2e4/rtl/compute/mac.v) |
