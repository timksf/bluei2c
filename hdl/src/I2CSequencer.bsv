// SPDX-License-Identifier: MIT

package I2CSequencer;

import BRAM :: *;
import Connectable :: *;
import FIFOF :: *;
import GetPut :: *;

import I2CTypes :: *;
import I2CRegMaster :: *;

typedef enum {
    I2C_SEQ_WRITE,   //write data to register
    I2C_SEQ_DELAY,   //wait {register, data} ticks, truncated to 16 bits
    I2C_SEQ_END,
    I2C_SEQ_END_ALT  //decodes like END
} I2CSeqOp deriving(Bits, Eq, FShow);

/*
 * One sequence entry, packed as { op, register, data } from the most significant bit. With 8-bit registers and data
 * an entry has 18 bits, so 1024 entries fill one ECP5 DP16KD. A hex file holds one entry per line, for example
 * 0ff01 writes 0x01 to 0xff, 1000a waits 10 ticks and 20000 ends. $readmemh accepts // comments.
 */
typedef struct {
    I2CSeqOp op;
    Bit#(rw) register;
    Bit#(dw) data;
} I2CSeqEntry_t#(numeric type rw, numeric type dw) deriving(Bits, Eq, FShow);

/*
 * Sequence configuration, fixed at elaboration. The phantom widths fix the register (rw) and data (dw) bits of the
 * target and the entry address bits (aw) of the sequence memory, so one configuration value carries everything the
 * hardware needs. A memory exists when there is a ROM image or the memory is writable. A ROM image runs from entry
 * 0 after reset. A writable memory takes store(), so software can change the sequences, and can start with an image.
 */
typedef struct {
    Maybe#(String) rom;           //hex file the memory starts with
    Bool           writable;      //store() writes the memory
    Bit#(7)        device;        //7-bit target address of every WRITE
    Integer        tick_cycles;   //logic clock cycles per DELAY tick, below 2^20
} I2CSeqConfig_t#(numeric type rw, numeric type dw, numeric type aw);

function I2CSeqConfig_t#(rw, dw, aw) i2c_seq_none() = I2CSeqConfig_t {
    rom:         tagged Invalid,
    writable:    False,
    device:      0,
    tick_cycles: 1
};

function Bool i2c_seq_present(I2CSeqConfig_t#(rw, dw, aw) cfg) = isValid(cfg.rom) || cfg.writable;

interface I2CSequencer_ifc#(numeric type rw, numeric type dw, numeric type aw);
    method Action                    start(UInt#(aw) entry);   //run from this entry, only while not running
    method Action                    store(UInt#(aw) addr, I2CSeqEntry_t#(rw, dw) e);   //only while not running
    interface Get#(I2CRegRequest_t)  request;                  //to the register master
    interface Put#(I2CRegResponse_t) response;                 //always ready, ignored unless a WRITE is outstanding

    method Bool                      running;
    method Bool                      done;                     //the last run reached END
    method Bool                      error;                    //the last run stopped at a NACK
    method UInt#(aw)                 position;                 //entry being executed, or where the last run stopped
endinterface

typedef enum {
    SEQ_IDLE,
    SEQ_FETCH,
    SEQ_DECODE,
    SEQ_I2C,
    SEQ_DELAY
} I2CSeqState deriving(Bits, Eq, FShow);

/*
 * Runs a register sequence from a single-port block RAM. FETCH reads an entry, DECODE issues a WRITE to the
 * register master, loads a DELAY or ends the run. A NACK stops the run with error set, the last entry address ends
 * it like END. Several sequences can share the memory, each closed by END, and start() picks one by its first entry.
 */
module mkI2CSequencerActive#(I2CSeqConfig_t#(rw, dw, aw) cfg)(I2CSequencer_ifc#(rw, dw, aw))
    provisos(
        Bits#(I2CSeqEntry_t#(rw, dw), e_w),
        Add#(rw, a__, 16),
        Add#(dw, b__, 16),
        Add#(c__, TAdd#(rw, dw), TAdd#(16, TAdd#(rw, dw))),
        Add#(16, d__, TAdd#(16, TAdd#(rw, dw)))
    );
    if(cfg.tick_cycles < 1 || cfg.tick_cycles >= 2 ** 20)
        errorM("I2CSequencer: tick_cycles must lie in 1 to 2^20 - 1");

    BRAM_Configure bram_cfg = defaultValue;
    bram_cfg.memorySize = valueOf(TExp#(aw));
    bram_cfg.latency    = 1;
    if(cfg.rom matches tagged Valid .file)
        bram_cfg.loadFormat = tagged Hex file;

    BRAM1Port#(UInt#(aw), I2CSeqEntry_t#(rw, dw)) i_mem <- mkBRAM1Server(bram_cfg);

    FIFOF#(I2CRegRequest_t) f_req      <- mkFIFOF1;
    Reg#(I2CSeqState)       rg_state   <- mkReg(SEQ_IDLE);
    Reg#(UInt#(aw))         rg_pc      <- mkReg(0);
    Reg#(Bool)              rg_done    <- mkReg(False);
    Reg#(Bool)              rg_error   <- mkReg(False);
    Reg#(UInt#(16))         rg_ticks   <- mkReg(0);
    Reg#(UInt#(20))         rg_cycles  <- mkReg(0);

    function Action finish(Bool ok);
        action
            rg_state <= SEQ_IDLE;
            rg_done  <= ok;
            rg_error <= !ok;
        endaction
    endfunction

    function Action advance();
        action
            if(rg_pc == maxBound)
                finish(True);
            else begin
                rg_pc    <= rg_pc + 1;
                rg_state <= SEQ_FETCH;
            end
        endaction
    endfunction

    rule r_fetch (rg_state == SEQ_FETCH);
        i_mem.portA.request.put(BRAMRequest { write: False, responseOnWrite: False, address: rg_pc, datain: ? });
        rg_state <= SEQ_DECODE;
    endrule

    rule r_decode (rg_state == SEQ_DECODE);
        let e <- i_mem.portA.response.get;
        case(e.op)
            I2C_SEQ_WRITE: begin
                f_req.enq(I2CRegRequest_t {
                    read:     False,
                    device:   cfg.device,
                    register: zeroExtend(e.register),
                    data:     zeroExtend(e.data),
                    reg16:    valueOf(rw) > 8,
                    data16:   valueOf(dw) > 8,
                    restart:  False
                });
                rg_state <= SEQ_I2C;
            end
            I2C_SEQ_DELAY: begin
                Bit#(TAdd#(rw, dw))            v    = { e.register, e.data };
                Bit#(TAdd#(16, TAdd#(rw, dw))) wide = zeroExtend(v);
                Bit#(16)                       t    = truncate(wide);
                rg_ticks  <= unpack(t);
                rg_cycles <= 0;
                rg_state  <= SEQ_DELAY;
            end
            default: finish(True);
        endcase
    endrule

    rule r_delay (rg_state == SEQ_DELAY);
        if(rg_ticks == 0)
            advance();
        else if(rg_cycles == fromInteger(cfg.tick_cycles - 1)) begin
            rg_cycles <= 0;
            rg_ticks  <= rg_ticks - 1;
        end else
            rg_cycles <= rg_cycles + 1;
    endrule

    method Action start(UInt#(aw) entry) if(rg_state == SEQ_IDLE);
        rg_pc    <= entry;
        rg_done  <= False;
        rg_error <= False;
        rg_state <= SEQ_FETCH;
    endmethod

    method Action store(UInt#(aw) addr, I2CSeqEntry_t#(rw, dw) e) if(rg_state == SEQ_IDLE);
        if(cfg.writable)
            i_mem.portA.request.put(BRAMRequest { write: True, responseOnWrite: False, address: addr, datain: e });
    endmethod

    interface request = toGet(f_req);

    //always ready, so a caller that routes responses by running() keeps no implicit condition
    interface Put response;
        method Action put(I2CRegResponse_t rsp);
            if(rg_state == SEQ_I2C) begin
                if(rsp.nack)
                    finish(False);
                else
                    advance();
            end
        endmethod
    endinterface

    method Bool running = rg_state != SEQ_IDLE;
    method done         = rg_done;
    method error        = rg_error;
    method position     = rg_pc;
endmodule

//sequencer without memory, never runs
module mkI2CSequencerIdle(I2CSequencer_ifc#(rw, dw, aw));
    method Action start(UInt#(aw) entry);
    endmethod
    method Action store(UInt#(aw) addr, I2CSeqEntry_t#(rw, dw) e);
    endmethod
    interface Get request;
        method ActionValue#(I2CRegRequest_t) get() if(False);
            return ?;
        endmethod
    endinterface
    interface Put response;
        method Action put(I2CRegResponse_t rsp);
        endmethod
    endinterface
    method Bool running  = False;
    method Bool done     = False;
    method Bool error    = False;
    method UInt#(aw) position = 0;
endmodule

module mkI2CSequencer#(I2CSeqConfig_t#(rw, dw, aw) cfg)(I2CSequencer_ifc#(rw, dw, aw))
    provisos(
        Bits#(I2CSeqEntry_t#(rw, dw), e_w),
        Add#(rw, a__, 16),
        Add#(dw, b__, 16),
        Add#(c__, TAdd#(rw, dw), TAdd#(16, TAdd#(rw, dw))),
        Add#(16, d__, TAdd#(16, TAdd#(rw, dw)))
    );
    I2CSequencer_ifc#(rw, dw, aw) i_seq;
    if(i2c_seq_present(cfg))
        i_seq <- mkI2CSequencerActive(cfg);
    else
        i_seq <- mkI2CSequencerIdle;
    return i_seq;
endmodule

interface I2CBoot_ifc;
    interface I2CPins_ifc pins;
    method Bool           done;    //the boot sequence reached END
    method Bool           error;   //it stopped at a NACK
endinterface

/*
 * Register master and sequencer without any register map: the ROM image runs from entry 0 after reset and the
 * module offers nothing but the pins and the outcome. The smallest way to set up a device from a fixed sequence.
 */
module mkI2CBoot#(Integer prescale, I2CSeqConfig_t#(rw, dw, aw) cfg)(I2CBoot_ifc)
    provisos(
        Bits#(I2CSeqEntry_t#(rw, dw), e_w),
        Add#(rw, a__, 16),
        Add#(dw, b__, 16),
        Add#(c__, TAdd#(rw, dw), TAdd#(16, TAdd#(rw, dw))),
        Add#(16, d__, TAdd#(16, TAdd#(rw, dw)))
    );
    I2CRegMaster_ifc              i_master   <- mkI2CRegMaster;
    I2CSequencer_ifc#(rw, dw, aw) i_seq      <- mkI2CSequencer(cfg);
    Reg#(Bool)                    rg_started <- mkReg(False);

    (* fire_when_enabled, no_implicit_conditions *)
    rule r_prescale;
        i_master.prescale(fromInteger(prescale));
    endrule

    rule r_start (!rg_started);
        i_seq.start(0);
        rg_started <= True;
    endrule

    mkConnection(i_seq.request, i_master.request);
    mkConnection(i_master.response, i_seq.response);

    interface pins = i_master.pins;
    method done    = i_seq.done;
    method error   = i_seq.error;
endmodule

endpackage
