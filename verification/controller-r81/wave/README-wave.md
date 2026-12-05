# R8.1 controller edge evidence | XSim 2025.1 | PASS

Controller: `C:\work\SingleMAC-R8_1-hoseop-acc48\rtl\compute\controller.sv`, SHA-256 `B8F70E0389EFDB674D4F52690C6CAB43A2053B3030DC58A8CF740AD4647607E7` (stable across compile/run). Source profile, compiled files and model inputs: `inputs.sha256.csv`. Original UVM Toy top and production files were read directly. Only the external TB's sink READY is held low, to guarantee exactly two final stall edges. Directed controller test drives its own input pins; no production register is forced.

`pre > post` is one rising edge, not two cycles: pre is sampled at posedge before sequential nonblocking updates; post is sampled 1 ps later after the outputs settle (2 ns Toy clock). `sr` is `state_now` (one-hot hex) / `resp_state` (nibble). `cmd_done` is combinational, `RESP_DONE` is stored, and registered `end_of_file` is separate. Two E0 origins below belong to different diagrams. Toy `n` starts at its first rising clock, including reset. The negative/direct bench has its own `n`.

| Diagram in controller.sv | Measured edge / sample | Interpretation |
|---|---|---|
| CMD, line 487 | Toy n579 W handshake: `en/tr 00>11`, `cfg` changes to `00c20b50`, old `cfg_update=00c001c0` persists. C0 n580 `01/1>02/0`, `en/tr 11>00`, update latches `00c20b50`. C1 n581 `02/0>08/2`. | W acceptance precedes C0 by one rising edge. C0 is controller capture, not AXI W acceptance. |
| KB/BB, line 628 | Directed K0 n216: done `00>10`, `08/2`. B0 n220: `10>11`, `08/2`. B1 n221 `08/2>10/4`; B2 n222 `10/4>10/0`. Real Toy CONV has the reverse order: BB n592, KB n739, RUN n740, `RESP_IDLE` n741. | The FSM reads both prior done flags. RUN response lasts one cycle; RUN state continues. K0 and B0 need not be adjacent. |
| Padded input, line 716 | Toy n741..745: E0 post S1=(-1,-1); E1 post S2 valid/OOB; E2 post S3 valid/OOB, read addr=0; E3 reads FB[0], post `in_enable/feed_pad=11`, selected FB=`fdc0` vs core=`0000`; E4 pre core enable=1/data=0. | Continuous issues overlap. Interpret OOB only with the matching stage valid; raw OOB can already be high. |
| Ordinary CONV end, line 1157 | E0 n2468 pre `run_end=1`, post `10/0>20/0`; E35 n2503 `out_enable 0>1`. E36 n2504 pre write FB1[63]=`0000`, count `63>64`, `drain_end 0>1`. E37 n2505 pre `drain_end=cmd_done=1`, post `01/1`. | E36 writes the FB; only E37 registers IDLE/DONE. Toy GAP writes/finishes +35/+36, not +36/+37. FC n5221 enters OUTPUT/6, not DONE. Count 64 is Toy, not ResNet's 16,384. |
| Final output, line 594 | O0/O1 n5252–5253: pre `V/R/L=101`, idx=2, data=`01fa`, `40/6`, `cmd_done=eof=0`. O2 n5254 pre `111`, `cmd_done=1`; post `01/1`, valid/last=0, `eof=1`. n5255 `eof 1>0`, `01/1` remains. | Only O2 accepts +506. Data after valid drops is not another result. Eight post-test ready cycles accepted zero extra words. |
| Error, line 974 | Direct n3 `02/0>80/8` bad command; n4 `80/8>01/0`. Separate n7 first feature accepted with early TLAST `04/2>80/A`; n8 `80/A>01/0`. | Unlike successful DONE held during IDLE, errors are one-clock responses, not sticky faults. |

**Verdict:** normal Toy exact logits `752 -573 506`; 5 commands; 4 parameter handoffs; 3 accepted logits; 27 total stalled samples including the 2 final stalls; 65.20 dB; 8 ready drain samples, no excess words. Both directed errors and the KB-first sequence pass. Device timing, live AXI software polling, full 16,384-word ResNet row and post-route simulation were not measured here.

## Reproduce

In an external empty scratch folder containing `run.ps1`, `wave_observer.sv`, and `wave_error.sv`, with Vivado 2025.1 `bin` on PATH, run:

```powershell
.\run.ps1 -Root 'C:\work\SingleMAC-R8_1-hoseop-acc48' -Tag replay01
```

Choose a new tag per run. No project writes: the script compiles `rtl/profile.f` plus the original Toy TB into a fresh local directory, checks controller/input hashes, UVM marker, raw golden logits, drain and observer pass markers. `verified/toy.log` and `verified/error.log` are the unedited simulator logs. `verified/wave.log` extracts `WAVE` and `PERF` rows from `toy.log`. The first package iteration (`final02` on the host) used a three-edge stall and is not the run tabulated above.
