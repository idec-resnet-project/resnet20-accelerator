################################
# Setup
################################
# PATH
PATH_TASK ?= $(CURDIR)/utiles
PATH_LOG ?= $(CURDIR)/hw/log

# Options
UI ?= batch # batch or gui

# FPGA
BOARD_FILE ?= fpga/zedboard/board_file/board.xml

################################
# Block design
################################
.PHONY: bd_init bd_clean bd_generate_bitstream

bd_clean:
ifeq ($(OS),Windows_NT)
	cmd.exe /d /c call "$(PATH_TASK)/bd_clear.bat"
else
	@echo "Skipping bd_clear on this platform."
endif

bd_init:
ifeq ($(OS),Windows_NT)
	cmd.exe /d /c call "$(PATH_TASK)/bd_init.bat"
else
	@echo "Skipping bd_init on this platform."
endif

bd_open: bd_init
	vivado -mode $(UI) -journal "$(PATH_LOG)/bd.jou" -log "$(PATH_LOG)/bd.log" -source "$(PATH_TASK)/bd_create.tcl" -tclargs "$(BOARD_FILE)"
	${MAKE} bd_clean

bd_generate_bitstream: bd_init
	vivado -mode $(UI) -journal "$(PATH_LOG)/bd_gen_bitstrean.jou" -log "$(PATH_LOG)/bd_gen_bitstrean.log" -source $(PATH_TASK)/bd_generate_bitstream.tcl -tclargs "$(BOARD_FILE)"
	${MAKE} bd_clean

################################
# Vitis
################################
ifeq ($(OS),Windows_NT)
XSCT ?= $(or $(wildcard C:/Xilinx/Vitis/2022.2/bin/xsct.bat),xsct.bat)
else
XSCT ?= xsct
endif

.PHONY: vitis_open
vitis_open:
ifeq ($(OS),Windows_NT)
	cmd.exe /d /c call "$(XSCT)" "$(PATH_TASK)/vitis_open.tcl"
else
	"$(XSCT)" "$(PATH_TASK)/vitis_open.tcl"
endif

vitis_debug:
	vitis -mode $(UI) -journal "$(PATH_LOG)/vitis_debug.jou" -log "$(PATH_LOG)/vitis_debug.log" -source "$(PATH_TASK)/vitis_debug.tcl" -tclargs "$(BOARD_FILE)"

################################
# ALL
################################

all_onboard: bd_generate_bitstream
