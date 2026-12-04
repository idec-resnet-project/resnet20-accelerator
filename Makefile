################################
# Setup
################################
UART_COM ?= COM3

# PATH
PATH_TASK ?= $(CURDIR)/utiles
PATH_LOG ?= $(CURDIR)/hw/log
XSCT ?= $(or $(wildcard C:/Xilinx/Vitis/2022.2/bin/xsct.bat),xsct.bat)

# Options
UI ?= batch # batch or gui

# FPGA
BOARD_FILE ?= fpga/zedboard/board_file/board.xml

################################
# clean
################################
clean:
	cmd.exe /d /c call "$(PATH_TASK)/clean.bat"

################################
# Block design
################################
.PHONY: bd_init bd_clean bd_generate_bitstream

bd_open: 
	vivado -mode $(UI) -journal "$(PATH_LOG)/bd.jou" -log "$(PATH_LOG)/bd.log" -source "$(PATH_TASK)/bd_create.tcl" -tclargs "$(BOARD_FILE)"
	${MAKE} clean

bd_generate_bitstream: 
	vivado -mode $(UI) -journal "$(PATH_LOG)/bd_gen_bitstrean.jou" -log "$(PATH_LOG)/bd_gen_bitstrean.log" -source $(PATH_TASK)/bd_generate_bitstream.tcl -tclargs "$(BOARD_FILE)"
	${MAKE} clean

################################
# Vitis
################################

.PHONY: vitis_open vitis_debug vitis_boot
vitis_open:
	cmd.exe /d /c call "$(XSCT)" "$(PATH_TASK)/vitis_open.tcl"
	${MAKE} clean

vitis_boot:
	cmd.exe /d /c call "$(XSCT)" "$(PATH_TASK)/vitis_boot.tcl"
	${MAKE} clean

vitis_debug:
	cmd.exe /d /c call "$(PATH_TASK)/uart_open.bat" "$(or $(PORT),$(UART_COM))"
	cmd.exe /d /c call "$(XSCT)" "$(PATH_TASK)/vitis_debug.tcl"
	${MAKE} clean
	
################################
# ALL
################################

all: bd_generate_bitstream vitis_boot vitis_debug
