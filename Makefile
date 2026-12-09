################################
# Setup
################################
UART_COM ?= COM7

# PATH
PATH_TASK ?= $(CURDIR)/utiles
PATH_LOG ?= $(CURDIR)/resnet20-accelerator/hw/log

# Options
UI ?= batch # batch or gui

# FPGA
BOARD_FILE ?= lib/fpga/zedboard/board_file/board.xml

################################
# clean
################################
clean_pre:
	cmd.exe /d /c call "$(PATH_TASK)/clean_pre.bat"

clean_post:
	cmd.exe /d /c call "$(PATH_TASK)/clean_post.bat"

output:
	cmd.exe /d /c call "$(PATH_TASK)/output.bat"


################################
# Block design
################################
.PHONY: bd_init bd_clean bd_generate_bitstream

bd_open: clean_pre
	vivado -mode gui -journal "$(PATH_LOG)/bd.jou" -log "$(PATH_LOG)/bd.log" -source "$(PATH_TASK)/bd_create.tcl" -tclargs "$(BOARD_FILE)"
	${MAKE} clean_post

bd_generate_bitstream: clean_pre
	vivado -mode $(UI) -journal "$(PATH_LOG)/bd_gen_bitstrean.jou" -log "$(PATH_LOG)/bd_gen_bitstrean.log" -source $(PATH_TASK)/bd_generate_bitstream.tcl -tclargs "$(BOARD_FILE)"
	${MAKE} clean_post

################################
# Vitis
################################

.PHONY: vitis_open vitis_debug vitis_boot
vitis_open: clean_pre
	cmd.exe /d /c call xsct.bat "$(PATH_TASK)/vitis_open.tcl"
	${MAKE} clean_post

vitis_boot: clean_pre
	cmd.exe /d /c call xsct.bat "$(PATH_TASK)/vitis_boot.tcl"
	${MAKE} clean_post

vitis_debug: clean_pre
	cmd.exe /d /c call "$(PATH_TASK)/uart_open.bat" "$(or $(PORT),$(UART_COM))"
	cmd.exe /d /c call xsct.bat "$(PATH_TASK)/vitis_debug.tcl"
	${MAKE} clean_post
	
################################
# ALL
################################

.PHONY: all
all:
	$(MAKE) bd_generate_bitstream
	$(MAKE) vitis_boot
	$(MAKE) vitis_debug
