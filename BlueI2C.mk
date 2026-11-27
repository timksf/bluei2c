# SPDX-License-Identifier: MIT
# BSVTools library integration for BlueI2C.
ifndef BLUEI2C_MK_INCLUDED
BLUEI2C_MK_INCLUDED := 1

BLUEI2C_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
BLUEI2C_SRC  := $(BLUEI2C_ROOT)/hdl/src

# Prefer the project's libraries, falling back to bundled dependencies.
BLUEI2C_BLUECSR_MK := $(firstword $(wildcard $(CURDIR)/libraries/*/BlueCSR.mk) $(BLUEI2C_ROOT)/dep/bluecsr/BlueCSR.mk)
include $(BLUEI2C_BLUECSR_MK)
BLUEI2C_RTL := $(firstword $(wildcard $(CURDIR)/libraries/verilog-i2c/rtl) $(BLUEI2C_ROOT)/dep/verilog-i2c/rtl)

EXTRA_BSV_LIBS    += $(BLUEI2C_SRC) $(BLUEI2C_SRC)/wrap
VERILOGDIR_EXTRAS += $(BLUEI2C_RTL)/i2c_master.v

$(info Adding BlueI2C from $(BLUEI2C_SRC))

endif
