# How to use toy controller TB 

## Setup

```bash
# Clone repository
git clone -b feat/memory-hyunkeon-1.0.0 https://github.com/idec-resnet-project/resnet20-accelerator.git

# Enter project directory
cd resnet20-accelerator

# Run behavioral simulation
./utiles/scripts/behav_sim.bat tb_axi_bottleneck --gui --no-wdb
```

## Use Your Own Core RTL

1. Replace the RTL files in `resnet20-accelerator/tb/libs/rtl/` with your own implementation.

2. Run the behavioral simulation:

```bash
./utiles/scripts/behav_sim.bat tb_axi_bottleneck --gui --no-wdb
```

> [!CAUTION]
> Do not modify the port definitions in `core.sv`.

## PASS criteria

- SNR ~ 54.61 dB

## Appendix

```bash
# Run behavioral simulation
./utiles/scripts/behav_sim.bat tb_axi_bottleneck --gui
# without gui
./utiles/scripts/behav_sim.bat tb_axi_bottleneck
# without gui, skip complie
./utiles/scripts/behav_sim.bat tb_axi_bottleneck --skip-compile

# Run synthesis simulation
./utiles/scripts/synthesis_sim.bat tb_axi_bottleneck --gui

```
