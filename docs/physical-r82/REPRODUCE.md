# R8.2 physical signoff, Vivado 2025.1

Only after release-owner `ready`, launch once from PowerShell 7:

```
pwsh -NoProfile -File C:\work\r82-resnet-qa\phys\snapshot-launch.ps1 -ParentReady
```

If supplied with ready, append `-ControllerSHA <64 hex>`. Default source is `C:\work\SingleMAC-R8_2-hoseop-acc48`. A read-only snapshot of profile.f, its actual RTL, fabric, board files and constraints is checked against pre/post copy hashes. The known 471-file board-only source seed is mandatory; no prior project runs, DCP, bit, XSA or accelerator source are copied. Fresh jobs run in distinct `p` and `o` dirs; no existing snapshot is overwritten. To rerun, use another short empty path, copying only these scripts, seed/, seed*.sha256 and seed-origin.txt; obtain independent approval of the new sources before snapshot.

`status.ps1` reads live status; `{ps,ooc}.console.log`, `p/ps.runs/{synth_1,impl_1}/runme.log`, `o/ooc.runs/{synth_1,impl_1}/runme.log` are stage logs. Results live in `{p,o}/{impl_1,retry}`; failing first candidate reports remain there. The valid target for enabled post-route physopt is `phys_opt_design (Post-Route)`; one same-synthesis timing-only fallback. Full default DRC with reviewed rule allowlist plus mandatory REQP-1839/1840 zero; one 10 ns clock, fully routed, setup/hold/pulse checks, no internal unconstrained endpoints. Isolated OOC intentionally has no external delay budget.

`SUMMARY.md` and `signoff.sha256` produced automatically only after both jobs finish and XSA/bit, HWH, and fresh synth provenance are verified; full timing reports list ordered data nets. The compact summary copies the worst data-net increment per first setup and hold path (not a clock net). Final PS run contains `R8_2-ZedBoard-100MHz.{bit,xsa}` and `package-audit.txt`. No on-board execution claimed.
