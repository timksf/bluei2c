// SPDX-License-Identifier: MIT

package I2CRegMaster;

import BuildVector :: *;
import FIFOF :: *;
import GetPut :: *;
import StmtFSM :: *;
import Vector :: *;

import I2CTypes :: *;
import I2CMasterBVI :: *;

//register addresses and data are one or two bytes, sent most significant byte first
typedef struct {
    Bool     read;
    Bit#(7)  device;
    Bit#(16) register;
    Bit#(16) data;      //write data, ignored by reads
    Bool     reg16;     //two register address bytes, otherwise register[7:0]
    Bool     data16;    //two data bytes, otherwise data[7:0]
    Bool     restart;   //reads only: repeated start between the phases instead of STOP and START
} I2CRegRequest_t deriving(Bits, Eq, FShow);

typedef struct {
    Bool     read;
    Bit#(16) data;      //read data, all ones when nothing drives SDA, zero-extended for 8-bit data
    Bool     nack;      //at least one byte of the transfer was not acknowledged
} I2CRegResponse_t deriving(Bits, Eq, FShow);

interface I2CRegMaster_ifc;
    interface Put#(I2CRegRequest_t)  request;
    interface Get#(I2CRegResponse_t) response;
    interface I2CPins_ifc            pins;

    method Bool                      busy;      //a request is outstanding, from put to the response
    method Bool                      bus_active;
    method Bit#(2)                   lines;     //sampled pad levels, SDA in bit 1 and SCL in bit 0
    method Action                    prescale(Bit#(16) v);
endinterface

/*
 * Register access on top of verilog-i2c's i2c_master, with 8- or 16-bit register addresses and data. A write is one
 * START, device, register, data, STOP transfer. A read writes the register address, then reads the data bytes, the
 * last one with NACK and STOP. Between the two phases it
 * issues STOP and START by default, which SCCB devices such as OmniVision cameras require, or a repeated start with restart.
 * i2c_master carries on after a missing ACK and returns 0xff for an unanswered read, so every request completes and
 * the response flags the NACK. A request waits for the closing STOP before it responds.
 */
module mkI2CRegMaster(I2CRegMaster_ifc);
    I2CMasterCore_ifc        i_core   <- mkI2CMasterCore;
    FIFOF#(I2CRegRequest_t)  f_req    <- mkFIFOF1;
    FIFOF#(I2CRegResponse_t) f_rsp    <- mkFIFOF1;
    Reg#(Bool)               rg_nack  <- mkReg(False);
    Reg#(Bit#(16))           rg_data  <- mkReg('hffff);
    Reg#(UInt#(3))           rg_idx   <- mkReg(0);
    Reg#(Bit#(2))            rg_lines <- mkReg('b11);
    PulseWire                pw_clear <- mkPulseWire;

    (* fire_when_enabled, no_implicit_conditions *)
    rule r_nack;
        rg_nack <= !pw_clear && (rg_nack || i_core.missed_ack);
    endrule

    let req = f_req.first;

    //bytes of the write phase: register, then data for writes
    UInt#(3) reg_bytes  = req.reg16 ? 2 : 1;
    UInt#(3) data_bytes = req.data16 ? 2 : 1;
    UInt#(3) wr_bytes   = req.read ? reg_bytes : reg_bytes + data_bytes;
    Vector#(2, Bit#(8)) reg_seq  = req.reg16 ? vec(req.register[15:8], req.register[7:0]) : vec(req.register[7:0], 0);
    Vector#(2, Bit#(8)) data_seq = req.data16 ? vec(req.data[15:8], req.data[7:0]) : vec(req.data[7:0], 0);
    Vector#(4, Bit#(8)) wr_seq   = req.reg16 ? append(reg_seq, data_seq) : cons(reg_seq[0], append(data_seq, vec(0)));

    Stmt transfer = seq
        action
            pw_clear.send;
            rg_data <= 0;
            rg_idx  <= 0;
            i_core.cmd.put(I2CCommand_t {
                address:        req.device,
                start:          True,
                read:           False,
                write:          False,
                write_multiple: True,
                stop:           !(req.read && req.restart)
            });
        endaction
        while(rg_idx < wr_bytes) action
            i_core.write_data.put(I2CByte_t { data: wr_seq[rg_idx], last: rg_idx == wr_bytes - 1 });
            rg_idx <= rg_idx + 1;
        endaction
        if(req.read) seq
            rg_idx <= 0;
            while(rg_idx < data_bytes) seq
                i_core.cmd.put(I2CCommand_t {
                    address:        req.device,
                    start:          rg_idx == 0,
                    read:           True,
                    write:          False,
                    write_multiple: False,
                    stop:           rg_idx == data_bytes - 1
                });
                action
                    let b <- i_core.read_data.get;
                    rg_data <= (rg_data << 8) | zeroExtend(b.data);
                    rg_idx  <= rg_idx + 1;
                endaction
            endseq
        endseq
        //the last byte and the STOP are still on the wire here, busy rises two cycles after a command
        await(i_core.busy);
        await(!i_core.busy);
        action
            f_req.deq;
            f_rsp.enq(I2CRegResponse_t { read: req.read, data: req.read ? rg_data : 'hffff, nack: rg_nack });
        endaction
    endseq;

    FSM i_fsm <- mkFSM(transfer);

    //the implicit condition of f_req.first holds the FSM until a request arrives
    rule r_start;
        let pending = f_req.first;
        i_fsm.start;
    endrule

    interface request  = toPut(f_req);
    interface response = toGet(f_rsp);

    interface I2CPins_ifc pins;
        method scl_out = i_core.pins.scl_out;
        method sda_out = i_core.pins.sda_out;
        method Action lines(Bit#(1) scl, Bit#(1) sda);
            i_core.pins.lines(scl, sda);
            rg_lines <= { sda, scl };
        endmethod
    endinterface

    method Bool busy  = f_req.notEmpty;
    method bus_active = i_core.bus_active;
    method lines      = rg_lines;
    method prescale   = i_core.prescale;
endmodule

endpackage
