// SPDX-License-Identifier: MIT

package I2CMasterBVI;

import Clocks :: *;
import GetPut :: *;

import I2CTypes :: *;

interface RawI2CMaster_ifc;
    method Action               cmd(Bit#(7) address, Bool start, Bool read, Bool write, Bool write_multiple, Bool stop);
    method Action               write_data(Bit#(8) data, Bool last);
    method ActionValue#(Bit#(8)) read_data;
    method Bool                 read_last;

    method Bit#(1)              scl_o;
    method Bit#(1)              sda_o;
    method Action               scl_i(Bit#(1) v);
    method Action               sda_i(Bit#(1) v);

    method Bool                 busy;
    method Bool                 bus_control;
    method Bool                 bus_active;
    method Bool                 missed_ack;
    method Action               prescale(Bit#(16) v);
endinterface

import "BVI" i2c_master =
module vMkI2CMaster#(Reset rst_high)(RawI2CMaster_ifc);

    default_clock clk(clk);
    //method resets stay in the enclosing BSV domain, the RTL reset is active high
    default_reset rst();
    input_reset rtl_reset(rst) clocked_by(clk) = rst_high;

    port stop_on_idle = False;

    method cmd(s_axis_cmd_address, s_axis_cmd_start, s_axis_cmd_read, s_axis_cmd_write, s_axis_cmd_write_multiple, s_axis_cmd_stop)
        enable(s_axis_cmd_valid) ready(s_axis_cmd_ready);
    method write_data(s_axis_data_tdata, s_axis_data_tlast) enable(s_axis_data_tvalid) ready(s_axis_data_tready);
    method m_axis_data_tdata read_data() enable(m_axis_data_tready) ready(m_axis_data_tvalid);
    method m_axis_data_tlast read_last() ready(m_axis_data_tvalid);

    method scl_o scl_o;
    method sda_o sda_o;
    method scl_i(scl_i) enable((*inhigh*) EN_scl_i);
    method sda_i(sda_i) enable((*inhigh*) EN_sda_i);

    method busy        busy;
    method bus_control bus_control;
    method bus_active  bus_active;
    method missed_ack  missed_ack;
    method prescale(prescale) enable((*inhigh*) EN_prescale);

    //every output is registered in the RTL
    schedule (read_last, scl_o, sda_o, busy, bus_control, bus_active, missed_ack)
        CF (read_last, scl_o, sda_o, busy, bus_control, bus_active, missed_ack);
    schedule (cmd, write_data, read_data, scl_i, sda_i, prescale)
        CF (read_last, scl_o, sda_o, busy, bus_control, bus_active, missed_ack);
    schedule cmd        C cmd;
    schedule write_data C write_data;
    schedule read_data  C read_data;
    schedule scl_i      C scl_i;
    schedule sda_i      C sda_i;
    schedule prescale   C prescale;
    schedule cmd        CF (write_data, read_data, scl_i, sda_i, prescale);
    schedule write_data CF (read_data, scl_i, sda_i, prescale);
    schedule read_data  CF (scl_i, sda_i, prescale);
    schedule scl_i      CF (sda_i, prescale);
    schedule sda_i      CF prescale;
endmodule

interface I2CMasterCore_ifc;
    interface Put#(I2CCommand_t) cmd;
    interface Put#(I2CByte_t)    write_data;
    interface Get#(I2CByte_t)    read_data;
    interface I2CPins_ifc        pins;

    method Bool                  busy;
    method Bool                  bus_control;
    method Bool                  bus_active;
    method Bool                  missed_ack;   //strobed for one cycle per missing ACK
    method Action                prescale(Bit#(16) v);   //drive every cycle, Fclk / (4 * Fscl)
endinterface

module mkI2CMasterCore(I2CMasterCore_ifc);
    Reset            rst_n <- exposeCurrentReset;
    Reset            rst   <- mkResetInverter(rst_n);
    RawI2CMaster_ifc i_raw <- vMkI2CMaster(rst);

    interface Put cmd;
        method Action put(I2CCommand_t c);
            i_raw.cmd(c.address, c.start, c.read, c.write, c.write_multiple, c.stop);
        endmethod
    endinterface

    interface Put write_data;
        method Action put(I2CByte_t b);
            i_raw.write_data(b.data, b.last);
        endmethod
    endinterface

    interface Get read_data;
        method ActionValue#(I2CByte_t) get;
            let d <- i_raw.read_data;
            return I2CByte_t { data: d, last: i_raw.read_last };
        endmethod
    endinterface

    interface I2CPins_ifc pins;
        method scl_out = i_raw.scl_o;
        method sda_out = i_raw.sda_o;
        method Action lines(Bit#(1) scl, Bit#(1) sda);
            i_raw.scl_i(scl);
            i_raw.sda_i(sda);
        endmethod
    endinterface

    method busy        = i_raw.busy;
    method bus_control = i_raw.bus_control;
    method bus_active  = i_raw.bus_active;
    method missed_ack  = i_raw.missed_ack;
    method prescale    = i_raw.prescale;
endmodule

endpackage
