# How to use toy controller TB 

## Setup

```bash
# Clone repository
git clone -b feat/memory-hyunkeon-1.0.0 https://github.com/idec-resnet-project/resnet20-accelerator.git

# Enter project directory
cd resnet20-accelerator

# Run behavioral simulation
./utiles/scripts/behav_sim.bat tb_axi_bottleneck_stepbystep --gui
```

## Use Your Own Core RTL

1. Replace the RTL files in `resnet20-accelerator/rtl/compute` with your own implementation.

2. Run the behavioral simulation:

```bash
./utiles/scripts/behav_sim.bat tb_axi_bottleneck_stepbystep --gui
```

> [!CAUTION]
> Do not modify the port definitions in `resnet20-accelerator/rtl/compute/axi_bottleneck.v`.

## PASS criteria

- SNR >  50 dB or inf

## Appendix

```bash
# Run behavioral simulation
./utiles/scripts/behav_sim.bat tb_axi_bottleneck_conv1x1 --gui
# without gui
./utiles/scripts/behav_sim.bat tb_axi_bottleneck_conv1x1
# without gui, skip complie
./utiles/scripts/behav_sim.bat tb_axi_bottleneck_conv1x1 --skip-compile

# Run synthesis simulation
./utiles/scripts/synthesis_sim.bat tb_axi_bottleneck_conv1x1 --gui

```