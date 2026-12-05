# R8.1 Vivado 2025.1 routed signoff

2026-12-05T13:06:04.2367918+09:00 source=C:\work\SingleMAC-R8_1-hoseop-acc48 work=C:\work\r81-route-qa\physical

Board IP source seed only: C:\work\r7v2\p\fpga\zedboard/_gen/ps. No DCP, bit, XSA, or accelerator sources. PS Tcl non-comment statements identical; master.xdc and board XML/preset hashes match. Current pinned fabric.v is separately added.
## ooc
Reports: `o/impl_1`; final Vivado audit transcript: `log-ooc-regate/vivado.log`
```text
part=xc7z020clg484-1 top=axi_bottleneck clock=clk port=s_axi_aclk period=10.000 run=impl_1 strategy=Vivado Implementation Defaults
fully_routed=2947 routable=2947 errors=0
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
WNS=0.920 TNS=0.000 setup_failing=0 setup_total=5531 WHS=0.070 THS=0.000 hold_failing=0 hold_total=5531 WPWS=4.020 TPWS=0.000 pulse_failing=0 pulse_total=1895
TIMING_PASS=1
Worst setup path:
Slack (MET) :             0.920ns  (required time - arrival time)
  Source:                 u_top_bottleneck/u_controller/cfg_update_reg[4]/C
  Destination:            u_top_bottleneck/u_controller/active_bounds_reg[macs_per_output_point][4]/CE
  Path Group:             clk
  Path Type:              Setup (Max at Slow Process Corner)
  Requirement:            10.000ns  (clk rise@10.000ns - clk rise@0.000ns)
  Data Path Delay:        8.791ns  (logic 2.428ns (27.620%)  route 6.363ns (72.380%))
  Logic Levels:           10  (CARRY4=3 LUT2=1 LUT4=1 LUT5=1 LUT6=4)
Worst hold path:
Slack (MET) :             0.070ns  (arrival time - required time)
  Source:                 u_top_bottleneck/u_controller/issue_residual_addr_reg[4]/C
  Destination:            u_top_bottleneck/u_controller/rmem_rd_addr_s2_reg[4]_srl2/D
  Path Group:             clk
  Path Type:              Hold (Min at Fast Process Corner)
  Requirement:            0.000ns  (clk rise@0.000ns - clk rise@0.000ns)
  Data Path Delay:        0.209ns  (logic 0.141ns (67.454%)  route 0.068ns (32.546%))
  Logic Levels:           0  
| Slice LUTs                 | 1634 |     0 |          0 |     53200 |  3.07 |
| Slice Registers            | 1707 |     0 |          0 |    106400 |  1.60 |
| Slice Registers                            | 1707 |     0 |          0 |    106400 |  1.60 |
| Block RAM Tile    | 56.5 |     0 |          0 |       140 | 40.36 |
| DSPs           |    1 |     0 |          0 |       220 |  0.45 |
```

## ps
Reports: `p/impl_1`; final Vivado audit transcript: `log-ps-resume/vivado.log`
```text
part=xc7z020clg484-1 top=sys_wrapper clock=clk port=clk period=10.000 run=impl_1 strategy=Performance_ExplorePostRoutePhysOpt
board=digilentinc.com:zed:part0:1.1 pin=Y9 iostandard=LVCMOS33
fully_routed=11731 routable=11731 errors=0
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
WNS=1.020 TNS=0.000 setup_failing=0 setup_total=26384 WHS=0.011 THS=0.000 hold_failing=0 hold_total=26384 WPWS=3.750 TPWS=0.000 pulse_failing=0 pulse_total=9066
TIMING_PASS=1
Worst setup path:
Slack (MET) :             1.020ns  (required time - arrival time)
  Source:                 sys_i/accel/inst/accel/u_top_bottleneck/u_controller/cfg_update_reg[2]/C
  Destination:            sys_i/accel/inst/accel/u_top_bottleneck/u_controller/input_channel_reg[4]/CE
  Path Group:             clk
  Path Type:              Setup (Max at Slow Process Corner)
  Requirement:            10.000ns  (clk rise@10.000ns - clk rise@0.000ns)
  Data Path Delay:        8.694ns  (logic 2.320ns (26.685%)  route 6.374ns (73.315%))
  Logic Levels:           9  (CARRY4=2 LUT2=1 LUT4=1 LUT5=1 LUT6=4)
Worst hold path:
Slack (MET) :             0.011ns  (arrival time - required time)
  Source:                 sys_i/dma/U0/I_PRMRY_DATAMOVER/GEN_S2MM_FULL.I_S2MM_FULL_WRAPPER/I_CMD_STATUS/GEN_INCLUDE_STATUS_FIFO.I_STS_FIFO/USE_SINGLE_REG.sig_regfifo_dout_reg_reg[21]/C
  Destination:            sys_i/dma/U0/INCLUDE_S2MM_SOF_EOF_GENERATOR.I_S2MM_DMA_MNGR/GEN_S2MM_DMA_CONTROL.I_S2MM_CMDSTS/INDETERMINATE_BTT_MODE.s2mm_brcvd_reg[13]/D
  Path Group:             clk
  Path Type:              Hold (Min at Fast Process Corner)
  Requirement:            0.000ns  (clk rise@0.000ns - clk rise@0.000ns)
  Data Path Delay:        0.388ns  (logic 0.186ns (47.886%)  route 0.202ns (52.114%))
  Logic Levels:           1  (LUT3=1)
| Slice LUTs                 | 5997 |     0 |          0 |     53200 | 11.27 |
| Slice Registers            | 7753 |     0 |          0 |    106400 |  7.29 |
| Slice Registers                            | 7753 |     0 |          0 |    106400 |  7.29 |
| Block RAM Tile    | 59.5 |     0 |          0 |       140 | 42.50 |
| DSPs           |    1 |     0 |          0 |       220 |  0.45 |
```

OOC has no external interface delay budget; only internal registered paths are signed off. Board clock, PS/DMA and XDC constraints apply to the integrated result only. No board execution or measurements.
