# R8.2 Vivado 2025.1 routed signoff

2026-12-05T13:25:20.7596332+09:00 source=C:\work\SingleMAC-R8_2-hoseop-acc48 work=C:\work\r82-resnet-qa\phys

Seed copied 471 verified board-source files from C:\work\r81-route-qa\physical/seed. Original assembly C:/work/r7v2/p/fpga/zedboard/_gen/ps; manifest SHA256=C517D6EBD2455D7125778F98BFB77A3FFC7A8D3069708CC4B06C3A6279744DD3. No accelerator RTL, fabric.v, checkpoint, bitstream, or XSA in seed. Current fabric.v added separately.
Controller SHA256: 223D7D4BF7A148CE09726EA1250479D14154106F5173F3705A8D56F4043DF3FA; input manifest SHA256: FFD2B782403C4F774C69CBD772B625D3DB4AC7DDBAC9C7AB61DCE85BEB079E43
## ooc
Reports: `o/impl_1`; final Vivado audit transcript: `log-ooc/vivado.log`
```text
part=xc7z020clg484-1 top=axi_bottleneck clock=clk port=s_axi_aclk period=10.000 run=impl_1 strategy=Vivado Implementation Defaults
fully_routed=3120 routable=3120 errors=0
no_clock=0
constant_clock=0
pulse_width_clock=0
unconstrained_internal_endpoints=0
no_input_delay=157
no_output_delay=59
multiple_clock=0
generated_clocks=0
loops=0
partial_input_delay=0
partial_output_delay=0
latch_loops=0
DRC DPOP-2 Warning 1
DRC ZPS7-1 Warning 1
WNS=0.963 TNS=0.000 setup_failing=0 setup_total=5703 WHS=0.069 THS=0.000 hold_failing=0 hold_total=5703 WPWS=4.020 TPWS=0.000 pulse_failing=0 pulse_total=1981
TIMING_PASS=1
Worst setup path:
Slack (MET) :             0.963ns  (required time - arrival time)
  Source:                 u_top_bottleneck/u_controller/output_channel_reg[2]/C
  Destination:            u_top_bottleneck/u_controller/resp_state_reg[3]/D
  Path Group:             clk
  Path Type:              Setup (Max at Slow Process Corner)
  Requirement:            10.000ns  (clk rise@10.000ns - clk rise@0.000ns)
  Data Path Delay:        8.906ns  (logic 3.116ns (34.988%)  route 5.790ns (65.012%))
  Logic Levels:           11  (CARRY4=3 LUT2=1 LUT3=1 LUT5=3 LUT6=3)
  Largest data net:       u_top_bottleneck/u_controller/output_channel[2] (incr=1.105ns, fanout=22; full ordered nets: setup.rpt)
Worst hold path:
Slack (MET) :             0.069ns  (arrival time - required time)
  Source:                 u_top_bottleneck/u_controller/issue_residual_addr_reg[4]/C
  Destination:            u_top_bottleneck/u_controller/rmem_rd_addr_s2_reg[4]_srl2/D
  Path Group:             clk
  Path Type:              Hold (Min at Fast Process Corner)
  Requirement:            0.000ns  (clk rise@0.000ns - clk rise@0.000ns)
  Data Path Delay:        0.208ns  (logic 0.141ns (67.788%)  route 0.067ns (32.212%))
  Logic Levels:           0  
  Largest data net:       u_top_bottleneck/u_controller/issue_residual_addr_reg[4] (incr=0.067ns, fanout=2; full ordered nets: hold.rpt)
| Slice LUTs                 | 1700 |     0 |          0 |     53200 |  3.20 |
| Slice Registers            | 1793 |     0 |          0 |    106400 |  1.69 |
| Slice Registers                            | 1793 |     0 |          0 |    106400 |  1.69 |
| Block RAM Tile    | 56.5 |     0 |          0 |       140 | 40.36 |
| DSPs           |    1 |     0 |          0 |       220 |  0.45 |
```

## ps
Reports: `p/impl_1`; final Vivado audit transcript: `log-ps/vivado.log`
```text
part=xc7z020clg484-1 top=sys_wrapper clock=clk port=clk period=10.000 run=impl_1 strategy=Performance_ExplorePostRoutePhysOpt
board=digilentinc.com:zed:part0:1.1 pin=Y9 iostandard=LVCMOS33
fully_routed=11899 routable=11899 errors=0
no_clock=0
constant_clock=0
pulse_width_clock=0
unconstrained_internal_endpoints=0
no_input_delay=0
no_output_delay=0
multiple_clock=0
generated_clocks=0
loops=0
partial_input_delay=0
partial_output_delay=0
latch_loops=0
DRC DPOP-2 Warning 1
DRC RTSTAT-10 Warning 1
DRC REQP-165 Advisory 2
DRC REQP-181 Advisory 2
WNS=0.889 TNS=0.000 setup_failing=0 setup_total=26605 WHS=0.013 THS=0.000 hold_failing=0 hold_total=26605 WPWS=3.750 TPWS=0.000 pulse_failing=0 pulse_total=9168
TIMING_PASS=1
Worst setup path:
Slack (MET) :             0.889ns  (required time - arrival time)
  Source:                 sys_i/accel/inst/accel/u_top_bottleneck/u_controller/output_channel_reg[0]/C
  Destination:            sys_i/accel/inst/accel/u_top_bottleneck/u_controller/main_channels_reg[0]/CE
  Path Group:             clk
  Path Type:              Setup (Max at Slow Process Corner)
  Requirement:            10.000ns  (clk rise@10.000ns - clk rise@0.000ns)
  Data Path Delay:        8.767ns  (logic 3.743ns (42.692%)  route 5.024ns (57.308%))
  Logic Levels:           12  (CARRY4=7 LUT3=1 LUT5=1 LUT6=3)
  Largest data net:       sys_i/accel/inst/accel/u_top_bottleneck/u_controller/output_channel[0] (incr=1.185ns, fanout=24; full ordered nets: setup.rpt)
Worst hold path:
Slack (MET) :             0.013ns  (arrival time - required time)
  Source:                 sys_i/dma/U0/INCLUDE_MM2S_SOF_EOF_GENERATOR.I_MM2S_DMA_MNGR/GEN_MM2S_DMA_CONTROL.GEN_SIMPLE_DMA_MODE.I_MM2S_SMPL_SM/GEN_CMD_BTT_EQL_23.cmnd_data_reg[57]/C
  Destination:            sys_i/dma/U0/I_PRMRY_DATAMOVER/GEN_MM2S_FULL.I_MM2S_FULL_WRAPPER/I_CMD_STATUS/I_CMD_FIFO/USE_SINGLE_REG.sig_regfifo_dout_reg_reg[57]/D
  Path Group:             clk
  Path Type:              Hold (Min at Fast Process Corner)
  Requirement:            0.000ns  (clk rise@0.000ns - clk rise@0.000ns)
  Data Path Delay:        0.347ns  (logic 0.141ns (40.678%)  route 0.206ns (59.322%))
  Logic Levels:           0  
  Largest data net:       sys_i/dma/U0/I_PRMRY_DATAMOVER/GEN_MM2S_FULL.I_MM2S_FULL_WRAPPER/I_CMD_STATUS/I_CMD_FIFO/D[50] (incr=0.206ns, fanout=1; full ordered nets: hold.rpt)
| Slice LUTs                 | 6064 |     0 |          0 |     53200 | 11.40 |
| Slice Registers            | 7855 |     0 |          0 |    106400 |  7.38 |
| Slice Registers                            | 7855 |     0 |          0 |    106400 |  7.38 |
| Block RAM Tile    | 59.5 |     0 |          0 |       140 | 42.50 |
| DSPs           |    1 |     0 |          0 |       220 |  0.45 |
```

OOC has no external interface delay budget; only internal registered paths are signed off. Board clock, PS/DMA and XDC constraints apply to the integrated result only. No board execution or measurements.
