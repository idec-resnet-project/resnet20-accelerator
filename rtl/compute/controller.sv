//==============================================================================
// controller.sv - ResNet-20 가속기 controller (Jihye, v0.7, 100 MHz)
//
// 역할
//	 PS가 axi_lite_reg로 보낸 32bit 명령 1개 = 레이어 연산 1개.
//	 명령을 해석해 DMA · BRAM · core의 제어 신호와 BRAM 주소만 만든다.
//	 데이터는 다루지 않는다 (데이터 MUX는 top_bottleneck.sv).
//
// 명령 1개의 흐름
//	 IDLE -> DECODE (4 clk) -> (IN_FEATURE | IN_KERNEL -> IN_BIAS) -> RUN -> (OUTPUT) -> IDLE
//
// 메모리 배치 (빈칸 없는 일렬 주소, DMA 전송 순서와 동일)
//	 feature [ic][y][x]	 addr = (ic*W + y)*W + x
//	 kernel	 [oc][ic][ky][kx]  (최대 36,864칸, buffer.v에서 32K + 4K로 분할)
//	 bias	 [oc]
//	 result	 [oc][y][x]	 (core 출력 순서)
//
// 코드 지도 (노션 코드 분석서와 같은 번호)
//	 [1] 파라미터 · 상수		 [2] Config 저장		[3] 길이 계산 · 발행 순서
//	 [4] FSM				  [5] 카운터			  [6] DMA handshake · 결과 전송
//	 [7] Core 제어			[8] BRAM 주소 · 핑퐁  [9] 응답 코드
//
// 버전
//	 v0.6	 : 50 MHz, negedge 레지스터, DECODE 2 clk
//	 v0.7-S1 : 레지스터 전부 posedge (BRAM · core와 같은 엣지) -> 반 주기 경로 제거
//	 v0.7-S2 : 100 MHz용 파이프라인
//			   - RUN 읽기 주소 +2단 (feature: 부분합 -> feat_addr_q, kernel · bias · residual: 2단 지연)
//			   - in_enable · is_zero 도 같은 2 clk 지연 (발행 후 3 clk에 core 입력)
//			   - DECODE 4 clk (크기 -> 제곱 -> 곱 -> 길이, 클럭당 곱셈 1단)
//			   - RUN 종료 = 남은 개수 rem_output == 0
//	 v0.7	 : 팀 코딩 컨벤션 적용 (동작 동일, v0.7-S2와 등가성 확인)
//
// 검증
//	 TB	   : tb_axi_bottleneck_stepbystep_lhs 4/4, tb_axi_bottleneck_lhs SNR 52.40 dB (v0.6과 동일)
//	 OOC   : 100 MHz WNS +0.482 ns, BRAM 42.5 / DSP 6 / LUT 1,417 / FF 1,463
//	 Board : ZedBoard FCLK 100 MHz, 50장 37/50 (74%), PL 409.4 ms/장, 2.33 fps, WNS +0.995 ns
//			 (feat/memory-jihye-1.3.0)
// TODO	   : pooling 일정, TLAST 검사 / ERROR 진입 조건
//==============================================================================

module controller #(
	parameter integer CONFIG_BITWIDTH			 = 32,	// 명령 비트 수
	parameter integer CONFIG_DATA_BITWIDTH		 = 6,	// (top 호환용, 미사용)
	parameter integer BITWIDTH_MAC_ITERATION	 = 16,	// mac_iteration 포트 비트 수
	parameter integer BITWIDTH_POOLING_ITERATION = 16,	// pooling_iteration 포트 비트 수
	parameter integer BITWIDTH_GAP_ITERATION	 = 16,	// gap_iteration 포트 비트 수
	parameter integer BRAM_FEATRE_CAPACITY		 = 14,	// feature · residual BRAM 주소 비트 수
	parameter integer BRAM_KERNEL_CAPACITY		 = 16,	// kernel BRAM 주소 비트 수
	parameter integer BRAM_BIAS_CAPACITY		 = 6,	// bias BRAM 주소 비트 수
	parameter integer ADDR_BITWIDTH				 = 3,	// (top 호환용, 미사용)
	parameter integer RESP_W					 = 4	// 응답 코드 비트 수 (PS가 cfg[31:28]로 읽음)
)(
	//--------------------------------------------------------------------------
	// Input Ports (1-bit -> Bus 순서)
	//--------------------------------------------------------------------------
	input	wire									clk,				// s_axi_aclk, 모든 레지스터 posedge
	input	wire									nrst,				// active-low 비동기 리셋
	input	wire									cfg_enable,			// PS가 명령을 쓸 때 1 clk 펄스 (IDLE · ERROR에서 받음)
	input	wire									out_enable,			// core 결과 valid, 펄스 1개 = 결과 1개
	input	wire									dma_feature_valid,	// AXIS slave : feature 입력
	input	wire									dma_feature_last,	// 미사용 (끝 = cnt == len)
	input	wire									dma_kernel_valid,	// AXIS slave : kernel 입력
	input	wire									dma_kernel_last,	// 미사용
	input	wire									dma_bias_valid,		// AXIS slave : bias 입력
	input	wire									dma_bias_last,		// 미사용
	input	wire									dma_result_ready,	// AXIS master : 결과 출력 ready
	input	wire	[CONFIG_BITWIDTH-1:0]			cfg,				// 명령 (비트 배치는 [2] 참고)

	//--------------------------------------------------------------------------
	// Output Ports (1-bit -> Bus 순서)
	//--------------------------------------------------------------------------
	output	reg										mac_enable,			// core 기능 enable (명령 동안 유지)
	output	reg										residual_enable,
	output	reg										relu_enable,
	output	reg										pooling_enable,
	output	reg										gap_enable,
	output	reg										is_fmem0_in,		// 핑퐁 : 쓰기 · 결과 DMA = FB[is], core 읽기 = FB[~is]
	output	wire									is_feature_in,		// IN_FEATURE에서 1 (top : FB 쓰기 데이터 = DMA feature)
	output	wire									output_init_flag,	// OUTPUT 1단계 : top이 결과 word 0을 미리 적재
	output	wire									in_enable,			// core 입력 valid (발행 후 3 clk)
	output	reg										is_zero,			// top : in_data = is_zero ? 0 : FB 데이터
	output	wire									is_skip_connection, // residual 명령 (= residual_enable)
	output	wire									dma_feature_ready,	// IN_FEATURE에서만 1
	output	wire									dma_kernel_ready,	// IN_KERNEL에서만 1
	output	wire									dma_bias_ready,		// IN_BIAS에서만 1
	output	wire									dma_result_valid,	// OUTPUT 2단계부터 1
	output	wire									dma_result_last,	// 마지막 결과 word에서 1
	output	wire									kmem_wr_enable,		// kernel BRAM 쓰기
	output	wire									bmem_wr_enable,		// bias BRAM 쓰기
	output	wire									rmem_wr_enable,		// residual BRAM 쓰기 (SKIP 명령 결과)
	output	wire									fmem_wr_enable	[0:1],	// FB0 · FB1 쓰기
	output	reg		[RESP_W-1:0]					cfg_response,		// 0 IDLE, 1 DONE, 2 INPUT, 4 RUN, 6 OUTPUT, 8 ERROR
	output	wire	[BITWIDTH_MAC_ITERATION-1:0]	mac_iteration,		// 출력 1칸당 tap 수 = K*K*Cin
	output	wire	[BITWIDTH_POOLING_ITERATION-1:0] pooling_iteration, // 임시값 (pooling 일정 미구현)
	output	wire	[BITWIDTH_GAP_ITERATION-1:0]	gap_iteration,		// 채널당 평균 낼 칸 수 = OW*OW
	output	wire	[BRAM_FEATRE_CAPACITY-1:0]		fmem_wr_addr	[0:1],	// FB 쓰기 주소
	output	wire	[BRAM_FEATRE_CAPACITY-1:0]		fmem_rd_addr	[0:1],	// FB 읽기 주소 (RUN : core 입력, OUTPUT : 결과 DMA)
	output	wire	[BRAM_KERNEL_CAPACITY-1:0]		kmem_wr_addr,
	output	wire	[BRAM_KERNEL_CAPACITY-1:0]		kmem_rd_addr,
	output	wire	[BRAM_BIAS_CAPACITY-1:0]		bmem_wr_addr,
	output	wire	[BRAM_BIAS_CAPACITY-1:0]		bmem_rd_addr,
	output	wire	[BRAM_FEATRE_CAPACITY-1:0]		rmem_wr_addr,
	output	wire	[BRAM_FEATRE_CAPACITY-1:0]		rmem_rd_addr
);

	//==========================================================================
	// [1] 상수
	// 설명 : 숫자를 직접 쓰지 않고 이름을 붙인 값. 비트 수는 명령 크기 필드(6bit)에서 계산
	//==========================================================================
	// 명령 비트 배치 (11/11 회의 사양)
	localparam integer CFG_INPUT	= 0;	// input
	localparam integer CFG_OUTPUT	= 1;	// output
	localparam integer CFG_GAP		= 2;	// GAP
	localparam integer CFG_POOL		= 3;	// pool
	localparam integer CFG_RELU		= 4;	// ReLU
	localparam integer CFG_RESIDUAL = 5;	// residual
	localparam integer CFG_MAC		= 6;	// MAC
	localparam integer CFG_SKIP		= 7;	// is_skip
	localparam integer CFG_STRIDE	= 8;	// stride - 1
	localparam integer CFG_PADDING	= 9;	// padding
	localparam integer CFG_W_LSB	= 10;	// [15:10] W-1 (MAC : K-1)
	localparam integer CFG_H_LSB	= 16;	// [21:16] H-1 (미사용, W = H)
	localparam integer CFG_C_LSB	= 22;	// [27:22] C-1 (MAC : Cout-1)

	// 비트 수
	localparam integer SZ_W		= 6;			// 크기 필드 (0-based, 최대 63)
	localparam integer CW_W		= SZ_W + 1;		// W (= fw + 1, 최대 64)
	localparam integer SQ_W		= 2*SZ_W + 1;	// W*W, K*K, Cin*Cout (최대 64*64)
	localparam integer TAP_W	= 3*SZ_W;		// tap 수 K*K*Cin
	localparam integer LEN_W	= 4*SZ_W;		// 길이 (최대 64^4 - 1)
	localparam integer PROD_W	= 4*SZ_W + 1;	// DECODE 곱셈 결과
	localparam integer CRD_W	= SZ_W + 4;		// 부호 있는 좌표 (stride · padding 포함)
	localparam integer CNT_W	= 32;			// 카운터
	localparam integer AW		= (BRAM_KERNEL_CAPACITY > BRAM_FEATRE_CAPACITY) ?
								  BRAM_KERNEL_CAPACITY : BRAM_FEATRE_CAPACITY;	// 주소 계산 비트 수

	// 크기 계산용 값
	localparam [CNT_W-1:0]			PAD_SUM	  = 2;	// padding 1칸 x 양쪽
	localparam signed [CRD_W-1:0]	PAD_SHIFT = 1;	// padding 시 좌표 -1

	// FSM 상태 (one-hot)
	localparam [7:0]	IDLE		= 8'h01;
	localparam [7:0]	DECODE		= 8'h02;
	localparam [7:0]	IN_FEATURE	= 8'h04;
	localparam [7:0]	IN_KERNEL	= 8'h08;
	localparam [7:0]	IN_BIAS		= 8'h10;
	localparam [7:0]	RUN			= 8'h20;
	localparam [7:0]	OUTPUT		= 8'h40;
	localparam [7:0]	ERROR		= 8'h80;

	// 응답 코드 (cfg_response)
	localparam [RESP_W-1:0] RESP_IDLE	= 4'h0;
	localparam [RESP_W-1:0] RESP_DONE	= 4'h1;
	localparam [RESP_W-1:0] RESP_INPUT	= 4'h2;
	localparam [RESP_W-1:0] RESP_RUN	= 4'h4;
	localparam [RESP_W-1:0] RESP_OUTPUT = 4'h6;
	localparam [RESP_W-1:0] RESP_ERROR	= 4'h8;

	// DECODE 단계 (dec_ph)
	localparam [1:0]	DEC_SIZE	= 2'd0;		// 크기 fw..oc 저장
	localparam [1:0]	DEC_SQUARE	= 2'd1;		// 제곱 (W*W, K*K, OW*OW, Cin*Cout)
	localparam [1:0]	DEC_PROD	= 2'd2;		// 곱 (개수)
	localparam [1:0]	DEC_LEN		= 2'd3;		// 길이 = 곱 - 1

	// 결과 전송 단계 (out_stage)
	localparam [1:0]	OUT_ADDR	= 2'd0;		// word 0 주소 출력
	localparam [1:0]	OUT_INIT	= 2'd1;		// output_init_flag : TDATA <- word 0
	localparam [1:0]	OUT_SEND	= 2'd2;		// TVALID

	//==========================================================================
	// 신호 선언
	//==========================================================================
	// [4] FSM
	reg		[7:0]			cstate;
	reg		[7:0]			nstate;
	reg						seen_command;		// 명령을 1번 이상 받았으면 1 (IDLE 응답 = DONE)

	// [2] 명령에서 저장한 값
	reg						cfg_input_enable;
	reg						cfg_output_enable;
	reg						cfg_is_skip;
	reg						cfg_stride;
	reg						cfg_padding;
	reg		[SZ_W-1:0]		size_w;
	reg		[SZ_W-1:0]		size_h;
	reg		[SZ_W-1:0]		size_c;

	// [2] 이번 명령의 크기 (0-based) : 입력 W · Cin / 커널 K · Cout / 출력 W · Cout
	reg		[SZ_W-1:0]		fw;
	reg		[SZ_W-1:0]		fc;
	reg		[SZ_W-1:0]		kw;
	reg		[SZ_W-1:0]		kc;
	reg		[SZ_W-1:0]		ow;
	reg		[SZ_W-1:0]		oc;
	reg		[SZ_W-1:0]		nw;					// 다음 본 길 명령이 읽을 맵의 크기 (SKIP은 갱신 안 함)
	reg		[SZ_W-1:0]		nc;
	reg		[SZ_W-1:0]		fw_n;
	reg		[SZ_W-1:0]		fc_n;
	reg		[SZ_W-1:0]		kw_n;
	reg		[SZ_W-1:0]		kc_n;
	reg		[SZ_W-1:0]		ow_n;
	reg		[SZ_W-1:0]		oc_n;
	wire	[SZ_W-1:0]		conv_ow;			// conv 출력 크기 - 1

	// [3] DECODE 중간값 · 길이
	reg		[1:0]			dec_ph;
	reg		[SQ_W-1:0]		sq_f;				// W*W
	reg		[SQ_W-1:0]		sq_k;				// K*K
	reg		[SQ_W-1:0]		sq_o;				// OW*OW
	reg		[SQ_W-1:0]		cc;					// Cin*Cout
	reg		[PROD_W-1:0]	p_feature;			// W*W*Cin
	reg		[PROD_W-1:0]	p_kernel;			// K*K*Cin*Cout
	reg		[PROD_W-1:0]	p_tap;				// K*K*Cin
	reg		[PROD_W-1:0]	p_output;			// 출력 개수
	reg		[LEN_W-1:0]		len_feature;		// 개수 - 1 (카운터 끝 값)
	reg		[LEN_W-1:0]		len_kernel;
	reg		[LEN_W-1:0]		len_bias;
	reg		[LEN_W-1:0]		len_output;
	reg		[LEN_W-1:0]		rem_output;			// RUN에서 남은 결과 수 (= len_output - cnt_output)
	reg		[TAP_W-1:0]		tap_count;
	reg		[SQ_W-1:0]		gap_count;
	wire	[SQ_W-1:0]		sq_f_1;
	wire	[SQ_W-1:0]		sq_k_1;
	wire	[SQ_W-1:0]		sq_o_1;
	wire	[SQ_W-1:0]		cc_1;
	wire	[PROD_W-1:0]	feature_count_2;
	wire	[PROD_W-1:0]	kernel_count_2;
	wire	[PROD_W-1:0]	tap_count_2;
	wire	[PROD_W-1:0]	output_count_2;
	wire	[CNT_W-1:0]		sq_f32;
	wire	[CNT_W-1:0]		tap_count32;
	wire	[CNT_W-1:0]		gap_count32;

	// [5] 카운터
	reg		[CNT_W-1:0]		cnt_feature;
	reg		[CNT_W-1:0]		cnt_kernel;
	reg		[CNT_W-1:0]		cnt_bias;
	reg		[CNT_W-1:0]		cnt_run;
	reg		[CNT_W-1:0]		cnt_output;
	reg		[CNT_W-1:0]		cnt_dma_output;

	// [6] DMA handshake · 결과 전송
	wire					hk_feature;
	wire					hk_kernel;
	wire					hk_bias;
	wire					hk_output;
	wire					out_load;			// TDATA 적재 -> 다음 word 미리 읽기
	reg		[1:0]			out_stage;
	reg		[BRAM_FEATRE_CAPACITY-1:0]	out_ptr;
	wire	[BRAM_FEATRE_CAPACITY-1:0]	out_rd_addr;

	// [3] RUN 발행 순서 (6중 카운터)
	reg		[SZ_W-1:0]		r_kx;
	reg		[SZ_W-1:0]		r_ky;
	reg		[SZ_W-1:0]		r_ic;
	reg		[SZ_W-1:0]		r_ox;
	reg		[SZ_W-1:0]		r_oy;
	reg		[SZ_W-1:0]		r_oc;
	reg		[CNT_W-1:0]		r_lin;				// MAC 아닌 명령의 일렬 index
	reg						issue_done;
	wire					issue;
	wire					c_kx;				// 각 카운터가 끝 값인지
	wire					c_ky;
	wire					c_ic;
	wire					c_ox;
	wire					c_oy;
	wire					c_oc;
	wire					tap_end;			// 출력 1칸의 마지막 tap
	wire					pix_end;
	wire					all_end;
	reg		[SZ_W-1:0]		kx_n;
	reg		[SZ_W-1:0]		ky_n;
	reg		[SZ_W-1:0]		ic_n;
	reg		[SZ_W-1:0]		ox_n;
	reg		[SZ_W-1:0]		oy_n;

	// [8] 주소 계산
	reg		[CW_W-1:0]		c_w;				// W = fw + 1
	reg		[AW-1:0]		c_ww;				// W*W
	reg		[AW-1:0]		c_sw;				// stride*W
	reg		[AW-1:0]		c_tap;				// 출력 1칸당 tap 수
	reg		[AW-1:0]		ch_base;			// ic*W*W
	reg		[AW-1:0]		oys_w;				// oy*stride*W
	reg		[AW-1:0]		ky_w;				// ky*W
	reg		[AW-1:0]		k_base;				// oc*taps
	reg		[AW-1:0]		k_off;				// tap index
	reg		[AW-1:0]		o_lin;				// 출력 칸 index (residual 주소)
	reg		[AW-1:0]		ch_base_n;
	reg		[AW-1:0]		oys_w_n;
	reg		[AW-1:0]		ky_w_n;
	wire signed [CRD_W-1:0] oys;
	wire signed [CRD_W-1:0] oxs;
	wire signed [CRD_W-1:0] iy;
	wire signed [CRD_W-1:0] ix;
	wire					in_pad;				// 좌표가 맵 밖 (padding)
	wire	[AW-1:0]		kern_addr;
	wire	[AW-1:0]		out_index;
	wire	[AW-1:0]		row_w;

	// [8] 읽기 주소 파이프라인
	reg		[AW-1:0]		p_ch;
	reg		[AW-1:0]		p_rowix;
	reg		[AW-1:0]		p_lin;
	reg						p_pad;
	reg		[AW-1:0]		feat_addr_q;		// 발행 i의 feature 읽기 주소 (i+2 clk에 출력)
	wire	[CNT_W-1:0]		feat_addr;
	reg		[AW-1:0]		k_addr1;
	reg		[AW-1:0]		k_addr2;
	reg		[AW-1:0]		o_addr1;
	reg		[AW-1:0]		o_addr2;
	reg		[SZ_W-1:0]		b_addr1;
	reg		[SZ_W-1:0]		b_addr2;

	// [7] core 입력 타이밍
	reg						in_en_1;
	reg						in_en_2;
	reg						in_en_q;
	reg						is_zero_1;
	reg						is_zero_2;

	// [8] BRAM 쓰기 · 핑퐁
	wire					core_wr;
	wire					core_wr_skip;
	wire	[BRAM_FEATRE_CAPACITY-1:0]	core_wr_addr;
	reg						toggle_pending;
	wire					fb_wr;
	wire	[BRAM_FEATRE_CAPACITY-1:0]	fb_wr_addr;
	wire	[BRAM_FEATRE_CAPACITY-1:0]	fb_rd_addr;

	//==========================================================================
	// [2] 이번 명령의 크기 선택
	// 설명 : DECODE 0단계에서 fw..oc에 저장할 값. 명령 종류에 따라 입력 크기를 고름
	//	 INPUT : 명령의 크기 그대로
	//	 MAC   : 커널 = 명령 크기, 입력 = 본 길 크기(nw, nc), 출력 = conv 출력 크기
	//	 그 외 : 본 길 크기 그대로 (SKIP, ReLU 등)
	//==========================================================================
	// conv 출력 크기 - 1 = (입력 + padding*2 - 커널) / stride
	assign conv_ow = ({{(CNT_W-SZ_W){1'b0}}, nw} + (cfg_padding ? PAD_SUM : {CNT_W{1'b0}})
					 - {{(CNT_W-SZ_W){1'b0}}, size_w}) >> cfg_stride;

	always @*
	begin
		fw_n = fw;
		fc_n = fc;
		kw_n = kw;
		kc_n = kc;
		ow_n = ow;
		oc_n = oc;
		if (cfg_input_enable)		// INPUT 명령
		begin
			fw_n = size_w;
			fc_n = size_c;
			ow_n = size_w;
			oc_n = size_c;
		end
		else if (mac_enable)		// MAC 명령 : W 필드 = 커널 크기, C 필드 = Cout
		begin
			kw_n = size_w;
			kc_n = size_c;
			fw_n = nw;
			fc_n = nc;
			ow_n = conv_ow;
			oc_n = size_c;
		end
		else						// 그 외 : 본 길 맵을 그대로 처리
		begin
			fw_n = nw;
			fc_n = nc;
			ow_n = nw;
			oc_n = nc;
		end
	end

	//==========================================================================
	// [3] DECODE 길이 계산식
	// 설명 : 한 클럭에 곱셈 1단만 거치도록 4단계로 나눔
	//	 DEC_SQUARE : 저장된 크기로 제곱 계산
	//	 DEC_PROD	: 제곱 x 채널 수 = 개수
	//	 DEC_LEN	: 개수 - 1 = 카운터 끝 값
	//==========================================================================
	assign sq_f_1 = ({{(SQ_W-SZ_W){1'b0}}, fw} + 1'b1) * ({{(SQ_W-SZ_W){1'b0}}, fw} + 1'b1);
	assign sq_k_1 = ({{(SQ_W-SZ_W){1'b0}}, kw} + 1'b1) * ({{(SQ_W-SZ_W){1'b0}}, kw} + 1'b1);
	assign sq_o_1 = ({{(SQ_W-SZ_W){1'b0}}, ow} + 1'b1) * ({{(SQ_W-SZ_W){1'b0}}, ow} + 1'b1);
	assign cc_1	  = ({{(SQ_W-SZ_W){1'b0}}, fc} + 1'b1) * ({{(SQ_W-SZ_W){1'b0}}, kc} + 1'b1);

	assign feature_count_2 = {{(PROD_W-SQ_W){1'b0}}, sq_f} * ({{(PROD_W-SZ_W){1'b0}}, fc} + 1'b1);
	assign kernel_count_2  = {{(PROD_W-SQ_W){1'b0}}, sq_k} * {{(PROD_W-SQ_W){1'b0}}, cc};
	assign tap_count_2	   = {{(PROD_W-SQ_W){1'b0}}, sq_k} * ({{(PROD_W-SZ_W){1'b0}}, fc} + 1'b1);
	// 출력 개수 : GAP = Cout, MAC = OW*OW*Cout, 그 외 = 입력 개수
	assign output_count_2  = gap_enable ? ({{(PROD_W-SZ_W){1'b0}}, oc} + 1'b1) :
							 (mac_enable ? {{(PROD_W-SQ_W){1'b0}}, sq_o} * ({{(PROD_W-SZ_W){1'b0}}, oc} + 1'b1)
										 : feature_count_2);

	assign sq_f32	   = {{(CNT_W-SQ_W){1'b0}}, sq_f};
	assign tap_count32 = {{(CNT_W-TAP_W){1'b0}}, tap_count};
	assign gap_count32 = {{(CNT_W-SQ_W){1'b0}}, gap_count};

	//==========================================================================
	// [7] core 설정 출력
	//==========================================================================
	assign mac_iteration	  = mac_enable ? tap_count32[BITWIDTH_MAC_ITERATION-1:0] : '0;
	assign pooling_iteration  = ow + 1'b1;	   // 임시값
	assign gap_iteration	  = gap_enable ? gap_count32[BITWIDTH_GAP_ITERATION-1:0] : '0;
	assign is_skip_connection = residual_enable;

	//==========================================================================
	// [6] DMA 입력 handshake
	// 설명 : ready = 해당 상태. handshake = valid & ready (posedge에서 성립)
	//		  BRAM 쓰기, 카운터, FSM이 같은 posedge에서 handshake를 사용
	//==========================================================================
	assign dma_feature_ready = (cstate == IN_FEATURE);
	assign dma_kernel_ready	 = (cstate == IN_KERNEL);
	assign dma_bias_ready	 = (cstate == IN_BIAS);
	assign is_feature_in	 = (cstate == IN_FEATURE);

	assign hk_feature = dma_feature_valid && dma_feature_ready;
	assign hk_kernel  = dma_kernel_valid  && dma_kernel_ready;
	assign hk_bias	  = dma_bias_valid	  && dma_bias_ready;

	//==========================================================================
	// [6] 결과 전송 (AXIS master)
	// 설명 : top이 (handshake | output_init_flag)일 때 FB 출력을 TDATA에 적재하므로,
	//		  읽기 주소를 보내는 word보다 한 칸 앞서 냄
	//	 OUT_ADDR : word 0 주소 출력 (BRAM이 word 0을 읽음)
	//	 OUT_INIT : output_init_flag (TDATA <- word 0, word 1 읽기)
	//	 OUT_SEND : TVALID, handshake마다 TDATA <- word k+1, word k+2 읽기
	//==========================================================================
	assign dma_result_valid = (cstate == OUTPUT) && (out_stage == OUT_SEND);
	assign output_init_flag = (cstate == OUTPUT) && (out_stage == OUT_INIT);
	assign hk_output		= dma_result_valid && dma_result_ready;
	assign dma_result_last	= dma_result_valid && (cnt_dma_output == len_output);	 // 마지막 word
	assign out_load			= hk_output || output_init_flag;
	assign out_rd_addr		= out_load ? out_ptr + 1'b1 : out_ptr;

	//==========================================================================
	// [3] RUN 발행 순서
	// 설명 : 1 clk에 1개 발행
	//	 MAC  : oc -> oy -> ox -> { ic -> ky -> kx : tap }	(안쪽이 kx)
	//	 그 외 : feature 맵을 일렬로
	//==========================================================================
	assign issue   = (cstate == RUN) && !issue_done;
	assign c_kx	   = (r_kx == kw);
	assign c_ky	   = (r_ky == kw);
	assign c_ic	   = (r_ic == fc);
	assign c_ox	   = (r_ox == ow);
	assign c_oy	   = (r_oy == ow);
	assign c_oc	   = (r_oc == oc);
	assign tap_end = c_kx && c_ky && c_ic;
	assign pix_end = mac_enable ? tap_end : 1'b1;
	assign all_end = mac_enable ? (pix_end && c_ox && c_oy && c_oc) : (r_lin == len_feature);

	//==========================================================================
	// [8] 발행 i의 읽기 주소 (곱셈 없이 덧셈만)
	// 설명 :
	//	 feature  (ic*W + iy)*W + ix   = ch_base + row_w + ix,	row_w = oys_w + ky_w - pad_w
	//	 kernel	  oc*taps + tap index  = k_base + k_off
	//	 residual (oc*OW + oy)*OW + ox = o_lin (출력 1칸마다 +1)
	//	 padding 칸 : 주소 = ch_base, 데이터는 is_zero로 0
	//	 주소 레지스터는 BRAM 주소 비트 수(AW)만 가짐 (덧셈 후 하위 비트만 사용)
	//==========================================================================
	assign oys	   = cfg_stride ? $signed({{(CRD_W-SZ_W-1){1'b0}}, r_oy, 1'b0}) : $signed({{(CRD_W-SZ_W){1'b0}}, r_oy});
	assign oxs	   = cfg_stride ? $signed({{(CRD_W-SZ_W-1){1'b0}}, r_ox, 1'b0}) : $signed({{(CRD_W-SZ_W){1'b0}}, r_ox});
	assign iy	   = oys + $signed({{(CRD_W-SZ_W){1'b0}}, r_ky}) - (cfg_padding ? PAD_SHIFT : 0);
	assign ix	   = oxs + $signed({{(CRD_W-SZ_W){1'b0}}, r_kx}) - (cfg_padding ? PAD_SHIFT : 0);
	assign in_pad  = (iy < 0) || (ix < 0) ||
					 (iy > $signed({{(CRD_W-SZ_W){1'b0}}, fw})) || (ix > $signed({{(CRD_W-SZ_W){1'b0}}, fw}));
	assign row_w	 = oys_w + ky_w - (cfg_padding ? {{(AW-CW_W){1'b0}}, c_w} : {AW{1'b0}});
	assign kern_addr = k_base + k_off;
	assign out_index = o_lin;

	//==========================================================================
	// [8] 카운터 · 주소 기준값의 다음 값
	// 설명 : 매 clk 레지스터에 적재. 카운터가 끝 값이면 0, 아니면 +1 (기준값은 +stride)
	//==========================================================================
	always @*
	begin
		kx_n	  = r_kx;
		ky_n	  = r_ky;
		ic_n	  = r_ic;
		ox_n	  = r_ox;
		oy_n	  = r_oy;
		ch_base_n = ch_base;
		oys_w_n	  = oys_w;
		ky_w_n	  = ky_w;
		if (cstate != RUN)						// RUN 밖 : 전부 0
		begin
			kx_n	  = 0;
			ky_n	  = 0;
			ic_n	  = 0;
			ox_n	  = 0;
			oy_n	  = 0;
			ch_base_n = 0;
			oys_w_n	  = 0;
			ky_w_n	  = 0;
		end
		else if (issue && mac_enable)			// MAC 발행 : kx부터 올림(carry)
		begin
			kx_n = c_kx ? {SZ_W{1'b0}} : r_kx + 1'b1;
			if (c_kx)							// kx 끝 -> ky +1
			begin
				ky_n   = c_ky ? {SZ_W{1'b0}} : r_ky + 1'b1;
				ky_w_n = c_ky ? {AW{1'b0}} : ky_w + {{(AW-CW_W){1'b0}}, c_w};
			end
			if (c_kx && c_ky)					// ky 끝 -> ic +1
			begin
				ic_n	  = c_ic ? {SZ_W{1'b0}} : r_ic + 1'b1;
				ch_base_n = c_ic ? {AW{1'b0}} : ch_base + c_ww;
			end
			if (pix_end)						// 출력 1칸 끝 -> ox +1
			begin
				ox_n = c_ox ? {SZ_W{1'b0}} : r_ox + 1'b1;
				if (c_ox)						// ox 끝 -> oy +1
				begin
					oy_n	= c_oy ? {SZ_W{1'b0}} : r_oy + 1'b1;
					oys_w_n = c_oy ? {AW{1'b0}} : oys_w + c_sw;
				end
			end
		end
	end

	//==========================================================================
	// [8] 읽기 주소 파이프라인 · [7] core 입력 타이밍
	// 설명 : 발행 i 기준
	//	 i	 clk : 부분합 p_ch = ch_base, p_rowix = row_w + ix, p_pad = in_pad 저장
	//	 i+1 clk : feat_addr_q = p_pad ? p_ch : p_ch + p_rowix (MAC 아님 : p_lin) 저장
	//	 i+2 clk : feat_addr_q -> BRAM 주소 (kernel · bias · residual 주소도 2단 지연)
	//	 i+3 clk : BRAM 데이터 + in_enable · is_zero 가 core에 도착
	//==========================================================================
	assign feat_addr = {{(CNT_W-AW){1'b0}}, feat_addr_q};
	assign in_enable = in_en_q;

	//==========================================================================
	// [8] BRAM 쓰기 · 읽기 주소
	// 설명 : 쓰기(DMA feature 또는 core 결과) -> FB[is_fmem0_in]
	//		  core 읽기 -> FB[~is_fmem0_in], 결과 DMA 읽기 -> FB[is_fmem0_in]
	//		  core 결과는 out_enable이 온 posedge에 바로 씀 (out_data와 같은 clk)
	//==========================================================================
	assign core_wr		= (cstate == RUN) && out_enable;
	assign core_wr_skip = cfg_is_skip;									// SKIP 명령 결과 -> RB
	assign core_wr_addr = cnt_output[BRAM_FEATRE_CAPACITY-1:0];
	assign fb_wr		= hk_feature || (core_wr && !core_wr_skip);
	assign fb_wr_addr	= hk_feature ? cnt_feature[BRAM_FEATRE_CAPACITY-1:0] : core_wr_addr;
	assign fb_rd_addr	= (cstate == OUTPUT) ? out_rd_addr : feat_addr[BRAM_FEATRE_CAPACITY-1:0];

	assign fmem_wr_enable[0] = fb_wr && !is_fmem0_in;
	assign fmem_wr_enable[1] = fb_wr &&	 is_fmem0_in;
	assign fmem_wr_addr[0]	 = fb_wr_addr;
	assign fmem_wr_addr[1]	 = fb_wr_addr;
	assign fmem_rd_addr[0]	 = fb_rd_addr;
	assign fmem_rd_addr[1]	 = fb_rd_addr;

	assign kmem_wr_enable = hk_kernel;
	assign kmem_wr_addr	  = cnt_kernel[BRAM_KERNEL_CAPACITY-1:0];
	assign kmem_rd_addr	  = k_addr2[BRAM_KERNEL_CAPACITY-1:0];

	assign bmem_wr_enable = hk_bias;
	assign bmem_wr_addr	  = cnt_bias[BRAM_BIAS_CAPACITY-1:0];
	assign bmem_rd_addr	  = b_addr2[BRAM_BIAS_CAPACITY-1:0];

	assign rmem_wr_enable = core_wr && core_wr_skip;
	assign rmem_wr_addr	  = core_wr_addr;
	assign rmem_rd_addr	  = o_addr2[BRAM_FEATRE_CAPACITY-1:0];

	//==========================================================================
	// [9] 응답 코드
	//==========================================================================
	always @*
	begin
		case (cstate)
			IDLE:									cfg_response = seen_command ? RESP_DONE : RESP_IDLE;
			DECODE, IN_FEATURE, IN_KERNEL, IN_BIAS: cfg_response = RESP_INPUT;
			RUN:									cfg_response = RESP_RUN;
			OUTPUT:									cfg_response = RESP_OUTPUT;
			default:								cfg_response = RESP_ERROR;
		endcase
	end

	//==========================================================================
	// [4] FSM 다음 상태
	// 설명 : 각 입력 상태는 마지막 handshake(cnt == len)에서, RUN은 마지막 결과에서 끝남
	//==========================================================================
	always @*
	begin
		nstate = cstate;
		case (cstate)
			IDLE:
			begin
				if (cfg_enable)									// 새 명령
					nstate = DECODE;
			end
			DECODE:
			begin
				if (dec_ph != DEC_LEN)							// 4 clk 동안 유지
					nstate = DECODE;
				else if (cfg_input_enable)
					nstate = IN_FEATURE;
				else if (mac_enable)
					nstate = IN_KERNEL;
				else
					nstate = RUN;
			end
			IN_FEATURE:
			begin
				if (hk_feature && cnt_feature == len_feature)	// 마지막 feature
				begin
					if (mac_enable)
						nstate = IN_KERNEL;
					else if (cfg_is_skip || gap_enable || relu_enable || residual_enable || pooling_enable)
						nstate = RUN;
					else
						nstate = IDLE;							// INPUT만 하는 명령
				end
			end
			IN_KERNEL:
			begin
				if (hk_kernel && cnt_kernel == len_kernel)		// 마지막 kernel
					nstate = IN_BIAS;
			end
			IN_BIAS:
			begin
				if (hk_bias && cnt_bias == len_bias)			// 마지막 bias
					nstate = RUN;
			end
			RUN:
			begin
				if (out_enable && rem_output == {LEN_W{1'b0}})	// 마지막 결과
					nstate = cfg_output_enable ? OUTPUT : IDLE;
			end
			OUTPUT:
			begin
				if (hk_output && cnt_dma_output == len_output)	// 마지막 결과 word 전송
					nstate = IDLE;
			end
			ERROR:
			begin
				if (cfg_enable)
					nstate = DECODE;
			end
			default:
			begin
				nstate = ERROR;
			end
		endcase
	end

	//==========================================================================
	// [4] 상태 레지스터 · [2] 명령 저장
	// 설명 : IDLE에서 cfg_enable이 오면 명령 비트를 1번 저장 (명령 동안 유지)
	//==========================================================================
	always @(posedge clk or negedge nrst)
	begin
		if (!nrst)
		begin
			cstate			  <= IDLE;
			seen_command	  <= 1'b0;
			cfg_input_enable  <= 1'b0;
			cfg_output_enable <= 1'b0;
			cfg_is_skip		  <= 1'b0;
			cfg_stride		  <= 1'b0;
			cfg_padding		  <= 1'b0;
			mac_enable		  <= 1'b0;
			residual_enable	  <= 1'b0;
			relu_enable		  <= 1'b0;
			pooling_enable	  <= 1'b0;
			gap_enable		  <= 1'b0;
			size_w			  <= {SZ_W{1'b0}};
			size_h			  <= {SZ_W{1'b0}};
			size_c			  <= {SZ_W{1'b0}};
		end
		else
		begin
			cstate <= nstate;
			if (cstate == IDLE && cfg_enable)	// 새 명령 받음
			begin
				seen_command	  <= 1'b1;
				cfg_input_enable  <= cfg[CFG_INPUT];
				cfg_output_enable <= cfg[CFG_OUTPUT];
				gap_enable		  <= cfg[CFG_GAP];
				pooling_enable	  <= cfg[CFG_POOL];
				relu_enable		  <= cfg[CFG_RELU];
				residual_enable	  <= cfg[CFG_RESIDUAL];
				mac_enable		  <= cfg[CFG_MAC];
				cfg_is_skip		  <= cfg[CFG_SKIP];
				cfg_stride		  <= cfg[CFG_STRIDE];
				cfg_padding		  <= cfg[CFG_PADDING];
				size_w			  <= cfg[CFG_W_LSB +: SZ_W];
				size_h			  <= cfg[CFG_H_LSB +: SZ_W];
				size_c			  <= cfg[CFG_C_LSB +: SZ_W];
			end
		end
	end

	//==========================================================================
	// [2] 크기 · [3] 길이 (DECODE 4 clk)
	// 설명 : DEC_SIZE   -> fw..oc, 본 길 크기(nw, nc), 주소 간격(c_w, c_sw) 저장
	//		  DEC_SQUARE -> 제곱 저장
	//		  DEC_PROD	 -> 개수 저장
	//		  DEC_LEN	 -> 길이(개수 - 1), tap · GAP 수, 주소 간격(c_ww, c_tap) 저장
	//		  RUN 동안 rem_output은 결과 1개마다 -1
	//==========================================================================
	always @(posedge clk or negedge nrst)
	begin
		if (!nrst)
		begin
			dec_ph		<= DEC_SIZE;
			fw			<= {SZ_W{1'b0}};
			fc			<= {SZ_W{1'b0}};
			kw			<= {SZ_W{1'b0}};
			kc			<= {SZ_W{1'b0}};
			ow			<= {SZ_W{1'b0}};
			oc			<= {SZ_W{1'b0}};
			nw			<= {SZ_W{1'b0}};
			nc			<= {SZ_W{1'b0}};
			c_w			<= 1;
			c_sw		<= 1;
			c_ww		<= 1;
			c_tap		<= 1;
			sq_f		<= 1;
			sq_k		<= 1;
			sq_o		<= 1;
			cc			<= 1;
			p_feature	<= 1;
			p_kernel	<= 1;
			p_tap		<= 1;
			p_output	<= 1;
			len_feature <= {LEN_W{1'b0}};
			len_kernel	<= {LEN_W{1'b0}};
			len_bias	<= {LEN_W{1'b0}};
			len_output	<= {LEN_W{1'b0}};
			rem_output	<= {LEN_W{1'b0}};
			tap_count	<= 1;
			gap_count	<= 1;
		end
		else
		begin
			// DECODE 단계 : DECODE 안에서만 0 -> 3, 밖에서는 0
			if (cstate == DECODE)
				dec_ph <= dec_ph + 1'b1;
			else
				dec_ph <= DEC_SIZE;

			if (cstate == DECODE && dec_ph == DEC_SIZE)
			begin
				fw <= fw_n;
				fc <= fc_n;
				kw <= kw_n;
				kc <= kc_n;
				ow <= ow_n;
				oc <= oc_n;
				if (cfg_input_enable)					// INPUT : 새 맵 크기
				begin
					nw <= size_w;
					nc <= size_c;
				end
				else if (mac_enable && !cfg_is_skip)	// 본 길 conv : 출력 크기 (GAP 후 1x1)
				begin
					nw <= gap_enable ? {SZ_W{1'b0}} : conv_ow;
					nc <= size_c;
				end
				// 곱셈 없이 정해지는 주소 간격
				c_w	 <= {1'b0, fw_n} + 1'b1;
				c_sw <= cfg_stride ? (({{(AW-SZ_W){1'b0}}, fw_n} + 1'b1) << 1) : ({{(AW-SZ_W){1'b0}}, fw_n} + 1'b1);
			end

			if (cstate == DECODE && dec_ph == DEC_SQUARE)
			begin
				sq_f <= sq_f_1;
				sq_k <= sq_k_1;
				sq_o <= sq_o_1;
				cc	 <= cc_1;
			end

			if (cstate == DECODE && dec_ph == DEC_PROD)
			begin
				p_feature <= feature_count_2;
				p_kernel  <= kernel_count_2;
				p_tap	  <= tap_count_2;
				p_output  <= output_count_2;
			end

			if (cstate == DECODE && dec_ph == DEC_LEN)
			begin
				len_feature <= p_feature[LEN_W-1:0] - 1'b1;
				len_kernel	<= p_kernel[LEN_W-1:0]	- 1'b1;
				len_bias	<= {{(LEN_W-SZ_W){1'b0}}, kc};	  // (kc + 1) - 1
				len_output	<= p_output[LEN_W-1:0]	- 1'b1;
				rem_output	<= p_output[LEN_W-1:0]	- 1'b1;
				tap_count	<= p_tap[TAP_W-1:0];
				gap_count	<= sq_o;
				c_ww		<= sq_f32[AW-1:0];
				c_tap		<= p_tap[AW-1:0];
			end

			if (cstate == RUN && out_enable)			// 결과 1개 나옴
				rem_output <= rem_output - 1'b1;

			if (cstate == RUN && nstate != RUN && gap_enable)  // GAP 명령 끝 : 출력 1x1
			begin
				ow		  <= {SZ_W{1'b0}};
				gap_count <= 1;							// (0+1)*(0+1)
			end
		end
	end

	//==========================================================================
	// [8] 핑퐁 전환
	// 설명 : FB에 쓴 명령(INPUT, 본 길 RUN, OUTPUT)이 끝나면 전환. SKIP은 전환 안 함
	//		  마지막 쓰기는 상태를 떠나는 posedge에 들어가고, 선택은 1 clk 뒤에 바뀜
	//==========================================================================
	always @(posedge clk or negedge nrst)
	begin
		if (!nrst)
		begin
			toggle_pending <= 1'b0;
			is_fmem0_in	   <= 1'b0;
		end
		else
		begin
			toggle_pending <= (cstate == IN_FEATURE && nstate == IDLE) ||
							  (cstate == RUN		&& nstate == IDLE && !cfg_is_skip) ||
							  (cstate == OUTPUT		&& nstate == IDLE && !cfg_is_skip);
			if (toggle_pending)
				is_fmem0_in <= ~is_fmem0_in;
		end
	end

	//==========================================================================
	// [3] 발행 순서 · [8] 읽기 주소 파이프라인 · [7] core 입력 타이밍
	// 설명 : 카운터는 매 clk 다음 값 적재. 발행 i의 주소는 2 clk 뒤 BRAM으로,
	//		  in_enable · is_zero는 3 clk 뒤 core로 (BRAM 읽기 1 clk 포함)
	//==========================================================================
	always @(posedge clk or negedge nrst)
	begin
		if (!nrst)
		begin
			r_kx		<= {SZ_W{1'b0}};
			r_ky		<= {SZ_W{1'b0}};
			r_ic		<= {SZ_W{1'b0}};
			r_ox		<= {SZ_W{1'b0}};
			r_oy		<= {SZ_W{1'b0}};
			r_oc		<= {SZ_W{1'b0}};
			r_lin		<= {CNT_W{1'b0}};
			issue_done	<= 1'b0;
			ch_base		<= {AW{1'b0}};
			oys_w		<= {AW{1'b0}};
			ky_w		<= {AW{1'b0}};
			k_base		<= {AW{1'b0}};
			k_off		<= {AW{1'b0}};
			o_lin		<= {AW{1'b0}};
			p_ch		<= {AW{1'b0}};
			p_rowix		<= {AW{1'b0}};
			p_lin		<= {AW{1'b0}};
			p_pad		<= 1'b0;
			feat_addr_q <= {AW{1'b0}};
			k_addr1		<= {AW{1'b0}};
			k_addr2		<= {AW{1'b0}};
			o_addr1		<= {AW{1'b0}};
			o_addr2		<= {AW{1'b0}};
			b_addr1		<= {SZ_W{1'b0}};
			b_addr2		<= {SZ_W{1'b0}};
			in_en_1		<= 1'b0;
			in_en_2		<= 1'b0;
			in_en_q		<= 1'b0;
			is_zero_1	<= 1'b0;
			is_zero_2	<= 1'b0;
			is_zero		<= 1'b0;
		end
		else
		begin
			// core 입력 valid · padding 표시 : 발행 후 3 clk
			in_en_1	  <= issue;
			in_en_2	  <= in_en_1;
			in_en_q	  <= in_en_2;
			is_zero_1 <= issue && mac_enable && in_pad;
			is_zero_2 <= is_zero_1;
			is_zero	  <= is_zero_2;

			// 카운터 · 주소 기준값 : 다음 값 적재
			r_kx	<= kx_n;
			r_ky	<= ky_n;
			r_ic	<= ic_n;
			r_ox	<= ox_n;
			r_oy	<= oy_n;
			ch_base <= ch_base_n;
			oys_w	<= oys_w_n;
			ky_w	<= ky_w_n;

			// feature 읽기 주소 : 부분합 -> 주소
			p_ch	<= ch_base;
			p_rowix <= row_w + {{(AW-CRD_W){ix[CRD_W-1]}}, ix};
			p_pad	<= in_pad;
			p_lin	<= r_lin[AW-1:0];
			if (!mac_enable)					// MAC 아님 : 일렬 주소
				feat_addr_q <= p_lin;
			else if (p_pad)						// padding 칸 : 채널 시작 주소 (데이터는 0)
				feat_addr_q <= p_ch;
			else
				feat_addr_q <= p_ch + p_rowix;

			// kernel · residual · bias 읽기 주소 : 2단 지연
			k_addr1 <= kern_addr;
			k_addr2 <= k_addr1;
			o_addr1 <= out_index;
			o_addr2 <= o_addr1;
			b_addr1 <= r_oc;
			b_addr2 <= b_addr1;

			if (cstate != RUN)					// RUN 밖 : 초기화
			begin
				r_oc	   <= {SZ_W{1'b0}};
				r_lin	   <= {CNT_W{1'b0}};
				issue_done <= 1'b0;
				k_base	   <= {AW{1'b0}};
				k_off	   <= {AW{1'b0}};
				o_lin	   <= {AW{1'b0}};
			end
			else if (issue)						// 발행 1개
			begin
				if (all_end)					// 마지막 발행
					issue_done <= 1'b1;
				if (!mac_enable)
					r_lin <= r_lin + 1'b1;
				else
					k_off <= tap_end ? {AW{1'b0}} : k_off + 1'b1;
				if (mac_enable && pix_end)		// 출력 1칸 끝
				begin
					o_lin <= all_end ? {AW{1'b0}} : o_lin + 1'b1;
					if (c_ox && c_oy)			// 출력 채널 1개 끝 -> oc +1, 커널 기준 이동
					begin
						r_oc   <= c_oc ? {SZ_W{1'b0}} : r_oc + 1'b1;
						k_base <= c_oc ? {AW{1'b0}} : k_base + c_tap;
					end
				end
			end
		end
	end

	//==========================================================================
	// [6] 결과 전송 단계
	// 설명 : OUT_ADDR -> OUT_INIT -> OUT_SEND, TDATA 적재마다 읽기 포인터 +1
	//==========================================================================
	always @(posedge clk or negedge nrst)
	begin
		if (!nrst)
		begin
			out_stage <= OUT_ADDR;
			out_ptr	  <= '0;
		end
		else if (cstate != OUTPUT)
		begin
			out_stage <= OUT_ADDR;
			out_ptr	  <= '0;
		end
		else
		begin
			if (out_stage != OUT_SEND)
				out_stage <= out_stage + 1'b1;
			if (out_load)
				out_ptr <= out_ptr + 1'b1;
		end
	end

	//==========================================================================
	// [5] 카운터
	// 설명 : 자기 상태 밖에서는 0, 안에서는 handshake · 발행 · out_enable마다 +1
	//==========================================================================
	always @(posedge clk or negedge nrst)
	begin
		if (!nrst)
		begin
			cnt_feature	   <= {CNT_W{1'b0}};
			cnt_kernel	   <= {CNT_W{1'b0}};
			cnt_bias	   <= {CNT_W{1'b0}};
			cnt_run		   <= {CNT_W{1'b0}};
			cnt_output	   <= {CNT_W{1'b0}};
			cnt_dma_output <= {CNT_W{1'b0}};
		end
		else
		begin
			cnt_feature	   <= (cstate != IN_FEATURE) ? {CNT_W{1'b0}} : cnt_feature	  + hk_feature;
			cnt_kernel	   <= (cstate != IN_KERNEL)	 ? {CNT_W{1'b0}} : cnt_kernel	  + hk_kernel;
			cnt_bias	   <= (cstate != IN_BIAS)	 ? {CNT_W{1'b0}} : cnt_bias		  + hk_bias;
			cnt_dma_output <= (cstate != OUTPUT)	 ? {CNT_W{1'b0}} : cnt_dma_output + hk_output;
			cnt_run		   <= (cstate != RUN)		 ? {CNT_W{1'b0}} : cnt_run		  + issue;
			cnt_output	   <= (cstate != RUN)		 ? {CNT_W{1'b0}} : cnt_output	  + out_enable;
		end
	end

endmodule
