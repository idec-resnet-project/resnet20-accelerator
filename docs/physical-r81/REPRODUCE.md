# R8.1 route audit, ZedBoard, 100 MHz

Tool: Vivado 2025.1 (build 6140274); target `xc7z020clg484-1`. `o` = accelerator-only OOC `axi_bottleneck`, `p` = integrated `sys_wrapper` including original PS7 GP0/HP0, two SmartConnects, AXI DMA, reset and accelerator fabric. Physical build inputs are local copies; never write the R7 prebuilt. No board execution.

## Repeat the exact frozen-input build

In a **new, empty, short local directory** on this Windows host, copy `src/`, `seed/`, `inputs.sha256`, `rtl.sha256`, `snapshot.txt`, `seed.sha256`, `seed-origin.txt`, and `*.ps1`, `*.tcl` from this directory. Do not copy p/o, preflight, startup logs, old reports or bitstreams. From the new directory (PowerShell 7), run:

```powershell
$p = Start-Process pwsh -ArgumentList '-NoProfile','-File','run.ps1','ps' -WorkingDirectory $PWD -PassThru
$o = Start-Process pwsh -ArgumentList '-NoProfile','-File','run.ps1','ooc' -WorkingDirectory $PWD -PassThru
$p.WaitForExit(); $o.WaitForExit()
if ($p.ExitCode -ne 0 -or $o.ExitCode -ne 0) { throw 'Review log-ps/vivado.log and log-ooc/vivado.log' }
./summarize.ps1
```

Each job verifies input hashes, uses separate cwd/temp/project/logs and rejects overwrite. `src/rtl/profile.f` contains 15 RTL files. For a newly approved production revision rather than an exact replay, `snapshot-launch.ps1` in an empty script directory creates the snapshot and launches both jobs. Without a source seed the PS branch of `build.tcl` uses pinned `ps.tcl` to regenerate the board.

**Seed provenance:** Project BD creation repeatedly failed to read various installed AMD TCL files. The PS run instead used the 471 pinned files in `seed/`, from the previously validated Vivado 2025.1 board-only `ps.srcs/.../bd/sys` and `ps.gen/.../bd/sys`, through `seed.ps1`. Executable statements of `ps.tcl` are identical across revisions. Board preset XMLs and board XDC have equal hashes. No old project XPR, accelerator source, run, DCP, bitstream or XSA is imported. Current fabric and all 15 current RTL are separate synthesis sources. Integrated synthesis is monolithic, starting from HDL, not incremental. `verify-package.ps1` checks generated synthesis Tcl + live synthesis log, BD cells and the bit within XSA before summarization.

## Gates and evidence

- Both runs require correct part, top, and one `clk` at exactly 10 ns. PS requires `digilentinc.com:zed:part0:1.1`, pin `Y9`, `LVCMOS33`.
- All routable nets must be fully routed, with zero routing errors. Require nonempty timed setup, hold and pulse-width endpoints; WNS/WHS/WPWS >= 0, TNS/THS/TPWS == 0, all failing endpoint counts zero.
- Require zero of all 12 `check_timing` categories except external input/output delays in the isolated OOC, where no system I/O budgets exist. **Do not claim OOC interface timing closure.** PS permits no such exception.
- Full default DRC: require no error/critical, only explicitly reviewed rule IDs: OOC DPOP-2, ZPS7-1; PS DPOP-2, RTSTAT-10, REQP-165/181; count each reported finding. Separate mandatory REQP-1839/1840 report must show zero. See `drc.rpt` for individual violations; the gate does not lower severities or modify XDC.
- Primary strategy: default OOC, Performance_ExplorePostRoutePhysOpt PS; only if timing fails, one Performance_ExtraTimingOpt run with post-route aggressive physopt, same synthesis/XDC. No RTL timing edits. Only the PS candidate passing all route gates gets `R8_1-ZedBoard-100MHz.bit` and `.xsa`.
- Outputs `o/<run>/`, `p/<run>/`: `gate.txt`, `timing.rpt`, `setup.rpt`, `hold.rpt`, `check_timing.rpt`, `route.rpt`, `utilization.rpt`, `clocks.rpt`, `exceptions.rpt`, `drc*.rpt`. Stage logs: `o/ooc.runs/{synth_1,impl_1}/runme.log`, `p/ps.runs/{synth_1,impl_1}/runme.log`. Combined summary and report hashes: `SUMMARY.md`, `signoff.sha256` only after both passed. Export integrity: `p/<run>/package-audit.txt`.
- This run's first OOC audit misparsed a digit in the warning rule name ZPS7-1. `regate-ooc.tcl` re-opened the same saved routed run read-only; authoritative final log is `log-ooc-regate/vivado.log`, reports `o/impl_1/`. Old parser/startup failures and historical parser test fixture are identified by directory names. These are not pass evidence.

- PS initial synthesis succeeded, but the implementation launch rejected `post_route_phys_opt_design`. `resume-ps.tcl` resumed from this R8.1 synthesis checkpoint (`ps-synth.sha256`); the corrected run target is `phys_opt_design (Post-Route)`. The final implementation transcript is `log-ps-resume/vivado.log`; `ps.invalid-step.status` and `log-ps/vivado.log` describe the superseded launch error. Replays use the corrected shared `implement.tcl` directly.
