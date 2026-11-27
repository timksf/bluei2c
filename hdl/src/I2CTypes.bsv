// SPDX-License-Identifier: MIT

package I2CTypes;

//one i2c_master command, see the command description in verilog-i2c/rtl/i2c_master.v
typedef struct {
    Bit#(7) address;
    Bool    start;
    Bool    read;
    Bool    write;
    Bool    write_multiple;
    Bool    stop;
} I2CCommand_t deriving(Bits, Eq, FShow);

typedef struct {
    Bit#(8) data;
    Bool    last;
} I2CByte_t deriving(Bits, Eq, FShow);

/*
 * Open-drain pads. A line is pulled low while its out() is 0 and released otherwise, so a board top connects
 * out() to a tristate buffer with the output tied to 0 and the enable driven by ~out(). The input methods take the
 * pad levels every cycle.
 */
(* always_ready, always_enabled *)
interface I2CPins_ifc;
    method Bit#(1) scl_out;
    method Bit#(1) sda_out;
    (* prefix="" *)
    method Action  lines((* port="scl_in" *) Bit#(1) scl, (* port="sda_in" *) Bit#(1) sda);
endinterface

endpackage
