// SPDX-License-Identifier: MIT

package TestI2CRegMaster;

import FIFOF :: *;
import GetPut :: *;
import StmtFSM :: *;

import BlueI2C :: *;

`ifndef I2C_TEST_ROM
`define I2C_TEST_ROM "seq_rom.hex"
`endif

interface TestI2CRegMaster_ifc;
    (* prefix="" *)
    interface I2CPins_ifc pins;
    (* always_ready *)
    method Bool finished;
    (* always_ready *)
    method Bool passed;
endinterface

//test ROM cycles per DELAY tick
Integer c_TICK = 100;

/*
 * Drives mkI2CRegMaster and three sequencers against test_i2c.v, where verilog-i2c's i2c_slave answers at 0x30 with
 * 8-bit registers and at 0x3c with 16-bit registers. Both register files hold 0x26 at 0x0a and 0x42 at 0x0b, like
 * the OV2640 sensor bank product ID. Covers SCCB and repeated-start reads, 16-bit data, writes with read-back, an
 * absent device, a ROM sequence with a delay, a second ROM sequence started by its entry address, a stored 16-bit
 * register sequence and a sequence that hits a NACK.
 */
(* synthesize *)
module mkTestI2CRegMaster(TestI2CRegMaster_ifc);
    I2CSeqConfig_t#(8, 8, 4)  cfg_rom    = I2CSeqConfig_t { rom: tagged Valid `I2C_TEST_ROM, writable: False, device: 'h30, tick_cycles: c_TICK };
    I2CSeqConfig_t#(8, 8, 4)  cfg_absent = I2CSeqConfig_t { rom: tagged Valid `I2C_TEST_ROM, writable: False, device: 'h21, tick_cycles: c_TICK };
    I2CSeqConfig_t#(16, 8, 4) cfg_csr    = I2CSeqConfig_t { rom: tagged Invalid, writable: True, device: 'h3c, tick_cycles: c_TICK };

    I2CRegMaster_ifc            i_master    <- mkI2CRegMaster;
    I2CSequencer_ifc#(8, 8, 4)  i_rom       <- mkI2CSequencer(cfg_rom);
    I2CSequencer_ifc#(8, 8, 4)  i_absent    <- mkI2CSequencer(cfg_absent);
    I2CSequencer_ifc#(16, 8, 4) i_csr       <- mkI2CSequencer(cfg_csr);
    FIFOF#(I2CRegResponse_t)    f_rsp       <- mkFIFOF;
    Reg#(Bool)                  rg_finished <- mkReg(False);
    Reg#(UInt#(8))              rg_errors   <- mkReg(0);
    Reg#(UInt#(32))             rg_cycle    <- mkReg(0);
    Reg#(UInt#(32))             rg_t0       <- mkReg(0);

    (* fire_when_enabled, no_implicit_conditions *)
    rule r_tick;
        i_master.prescale(16);
        rg_cycle <= rg_cycle + 1;
    endrule

    //at most one sequencer runs at a time, it owns the master until its last response
    rule r_rom_req;
        let r <- i_rom.request.get;
        i_master.request.put(r);
    endrule

    rule r_absent_req;
        let r <- i_absent.request.get;
        i_master.request.put(r);
    endrule

    rule r_csr_req;
        let r <- i_csr.request.get;
        i_master.request.put(r);
    endrule

    rule r_route;
        let rsp <- i_master.response.get;
        if(i_rom.running)
            i_rom.response.put(rsp);
        else if(i_absent.running)
            i_absent.response.put(rsp);
        else if(i_csr.running)
            i_csr.response.put(rsp);
        else
            f_rsp.enq(rsp);
    endrule

    function Action request(Bool read, Bit#(7) device, Bit#(16) register, Bit#(16) data, Bool reg16, Bool data16, Bool restart) =
        i_master.request.put(I2CRegRequest_t {
            read:     read,
            device:   device,
            register: register,
            data:     data,
            reg16:    reg16,
            data16:   data16,
            restart:  restart
        });

    function Action read8(Bit#(7) device, Bit#(16) register, Bool reg16) = request(True, device, register, 0, reg16, False, False);

    function Action check_cond(String label, Bool ok);
        action
            $display("%s %s", ok ? "ok  " : "FAIL", label);
            if(!ok) rg_errors <= rg_errors + 1;
        endaction
    endfunction

    function Action check(String label, Bit#(16) data, Bool nack);
        action
            let rsp = f_rsp.first;
            f_rsp.deq;
            Bool ok = rsp.data == data && rsp.nack == nack;
            $display("%s %s: data=0x%04x nack=%0d", ok ? "ok  " : "FAIL", label, rsp.data, rsp.nack);
            if(!ok) rg_errors <= rg_errors + 1;
        endaction
    endfunction

    function Action store(UInt#(4) addr, I2CSeqOp op, Bit#(16) register, Bit#(8) data) =
        i_csr.store(addr, I2CSeqEntry_t { op: op, register: register, data: data });

    Stmt test = seq
        //register master
        read8('h30, 'h0a, False);
        check("sccb read 0x0a", 'h26, False);
        request(True, 'h30, 'h0b, 0, False, False, True);
        check("restart read 0x0b", 'h42, False);
        request(True, 'h30, 'h0a, 0, False, True, False);
        check("16-bit data read 0x0a", 'h2642, False);
        request(False, 'h30, 'h40, 'hbeef, False, True, False);
        check("16-bit data write 0x40", 'hffff, False);
        request(True, 'h30, 'h40, 0, False, True, False);
        check("16-bit data read back 0x40", 'hbeef, False);
        read8('h3c, 'h300b, True);
        check("16-bit register read 0x300b", 'h42, False);
        read8('h21, 'h0a, False);
        check("absent device", 'h00ff, True);

        //fixed sequence: 0xff, 0x12 twice around a 5-tick delay, 0x20
        action
            rg_t0 <= rg_cycle;
            i_rom.start(0);
        endaction
        await(!i_rom.running);
        check_cond("rom sequence done", i_rom.done && !i_rom.error);
        check_cond("rom sequence delay", rg_cycle - rg_t0 >= fromInteger(5 * c_TICK));
        read8('h30, 'h12, False);
        check("rom wrote 0x12", 'h40, False);
        read8('h30, 'h20, False);
        check("rom wrote 0x20", 'h33, False);

        //the second sequence of the ROM starts at entry 6
        i_rom.start(6);
        await(!i_rom.running);
        check_cond("second rom sequence done", i_rom.done && !i_rom.error && i_rom.position == 7);
        read8('h30, 'h21, False);
        check("second sequence wrote 0x21", 'h77, False);

        //stored sequence on 16-bit registers
        store(0, I2C_SEQ_WRITE, 'h3008, 'h82);
        store(1, I2C_SEQ_WRITE, 'h3031, 'h5a);
        store(2, I2C_SEQ_END,   0,       0);
        i_csr.start(0);
        await(!i_csr.running);
        check_cond("stored sequence done", i_csr.done && !i_csr.error);
        read8('h3c, 'h3031, True);
        check("stored sequence wrote 0x3031", 'h5a, False);

        //a NACK stops the run at its first entry
        i_absent.start(0);
        await(!i_absent.running);
        check_cond("absent device stops sequence", i_absent.error && !i_absent.done && i_absent.position == 0);

        read8('h30, 'h0a, False);
        check("read after sequences", 'h26, False);
        action
            $display("%s: %0d errors", rg_errors == 0 ? "PASS" : "FAIL", rg_errors);
            rg_finished <= True;
        endaction
    endseq;

    mkAutoFSM(test);

    interface pins     = i_master.pins;
    method   finished  = rg_finished;
    method   passed    = rg_errors == 0;
endmodule

endpackage
