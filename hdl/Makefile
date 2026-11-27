# SPDX-License-Identifier: MIT

###
# DO NOT CHANGE
###
TOP_MODULE=mkI2CRegMaster
MAIN_MODULE=I2CRegMaster
TESTBENCH_MODULE=mkTestbench
IGNORE_MODULES=mkTestbench mkTestsMainTest
TESTBENCH_FILE=test/Testbench.bsv
TEST_DIR=$(CURDIR)/test

# Initialize
-include .bsv_tools
BSV_TOOLS ?= $(abspath $(CURDIR)/../dep/BSVTools)
VIVADO_ADD_PARAMS := ''
CONSTRAINT_FILES := ''
EXTRA_BSV_LIBS:=
EXTRA_LIBRARIES:=
RUN_FLAGS:=

PROJECT_NAME=BlueI2C

ifeq ($(RUN_TEST),)
RUN_TEST=TestsMainTest
endif

# Default flags
EXTRA_FLAGS=-D "RUN_TEST=$(RUN_TEST)" -D "TESTNAME=mk$(RUN_TEST)"
EXTRA_FLAGS+=-show-schedule -D "BSV_TIMESCALE=1ns/1ps" -aggressive-conditions

###
# User configuration
###

CXX_NO_OPT := 1

VERILOG_SIM := iverilog

SYNTH_TARGET:=
PNR_OPTIONS:=
CONSTRAINT_FILES:=
YOSYS_CUSTOM_COMMANDS:=

# Do not change: Load libraries such as BlueAXI or BlueLib
ifneq ("$(wildcard $(CURDIR)/libraries/*/*.mk)", "")
include $(CURDIR)/libraries/*/*.mk
endif

VERILOGDIR_EXTRAS += $(abspath ../dep/verilog-i2c/rtl/i2c_master.v)

# Do not change: Include base makefile
include $(BSV_TOOLS)/scripts/rules.mk

# The BVI master needs Verilog simulation: register master and sequencers against verilog-i2c's i2c_slave.
bsc_libdir := $(shell $(BSV) -help 2>&1 | sed -n 's/^Bluespec directory: //p')
rtl_dir    := $(abspath ../dep/verilog-i2c/rtl)
lib_path   := +:$(CURDIR)/src:$(CURDIR)/test:$(subst $(SPACE),:,$(EXTRA_BSV_LIBS))
test_build := $(abspath build/test)
doc_build  := $(abspath build/csr-docs)

.PHONY: test csr_docs
test:
	mkdir -p $(test_build)
	$(BSV) -u -verilog -aggressive-conditions -p $(lib_path) -D I2C_TEST_ROM=\"$(CURDIR)/test/seq_rom.hex\" \
		-bdir $(test_build) -vdir $(test_build) -info-dir $(test_build) -g mkTestI2CRegMaster test/TestI2CRegMaster.bsv
	iverilog -g2012 -s test_i2c -y $(rtl_dir) -y $(bsc_libdir)/Verilog -o $(test_build)/test \
		$(test_build)/mkTestI2CRegMaster.v test/test_i2c.v
	vvp $(test_build)/test | grep -v readmemh | tee $(test_build)/run.log
	grep -q '^PASS:' $(test_build)/run.log

# register table of i2c_csrs from BlueCSR
csr_docs:
	mkdir -p $(doc_build)
	$(BSV) -u -verilog -aggressive-conditions -p $(lib_path) -bdir $(doc_build) -vdir $(doc_build) -info-dir $(doc_build) \
		-g mkDocI2C test/DocI2C.bsv
	$(BSV) -verilog -e mkDocI2C -vsim iverilog -p +:$(doc_build) -bdir $(doc_build) -vdir $(doc_build) \
		-vsearch +:$(rtl_dir) -o $(doc_build)/doc
	cd $(doc_build) && ./doc
	cp $(doc_build)/registers.md ../docs/registers.md
