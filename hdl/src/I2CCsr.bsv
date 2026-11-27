// SPDX-License-Identifier: MIT

package I2CCsr;

import GetPut :: *;

import BlueCSRCore :: *;

import I2CTypes :: *;
import I2CRegMaster :: *;
import I2CSequencer :: *;

/*
 * Composable register block for one register-access I2C master with an optional boot sequencer, the enclosing design
 * owns csr_regmap_def. Software sets ADDRESS (and WRITE_DATA for writes), writes COMMAND and polls STATUS until DONE.
 * STATUS also shows the sampled pad levels, so a bus held low (missing pull-ups, a stretching target) is visible while
 * BUSY never clears. The sequence configuration sets the CONFIG width defaults and the DEVICE address, and decides
 * whether a sequence memory exists, whether a ROM image runs after reset and whether software can write the memory
 * through SEQ_ADDR and SEQ_ENTRY. Manual commands get SLVERR while a sequence runs.
 */
module [BlueCSRCtx_t#(32, 32)] i2c_csrs#(Integer prescale, I2CSeqConfig_t#(rw, dw, aw) seq_cfg)(I2CPins_ifc)
    provisos(
        Bits#(I2CSeqEntry_t#(rw, dw), e_w),
        Add#(rw, a__, 16),
        Add#(dw, b__, 16),
        Add#(c__, TAdd#(rw, dw), TAdd#(16, TAdd#(rw, dw))),
        Add#(16, d__, TAdd#(16, TAdd#(rw, dw))),
        Add#(aw, f__, 16)
    );
    I2CRegMaster_ifc              i_master   <- mkI2CRegMaster;
    I2CSequencer_ifc#(rw, dw, aw) i_seq      <- mkI2CSequencer(seq_cfg);
    Reg#(Bool)                    rg_started <- mkReg(False);
    Wire#(Bool)                   w_done     <- mkDWire(False);
    Wire#(Bool)                   w_nack     <- mkDWire(False);
    Wire#(Bool)                   w_issued   <- mkDWire(False);

    csr_reg_def('h00, "CONFIG", "Bus timing, read sequencing and transfer widths");
    Reg#(Bit#(16))   rg_prescale <- csr_reg_rw('h00, fromInteger(prescale), 0,  "PRESCALE", "Prescale", "Logic clock cycles per quarter SCL period. Latched every cycle.");
    Reg#(Bool)       rg_restart  <- csr_reg_rw('h00, False,                 16, "RESTART",  "Repeated start", "Reads use a repeated start between address and data phase. Zero issues STOP and START as SCCB requires.");
    Reg#(Bool)       rg_reg16    <- csr_reg_rw('h00, valueOf(rw) > 8,       17, "REG16",    "16-bit register", "Two register address bytes, most significant first. Resets to the sequence configuration width.");
    Reg#(Bool)       rg_data16   <- csr_reg_rw('h00, valueOf(dw) > 8,       18, "DATA16",   "16-bit data", "Two data bytes, most significant first. Resets to the sequence configuration width.");

    csr_reg_def('h04, "ADDRESS", "Target device and register");
    Reg#(Bit#(7))    rg_device   <- csr_reg_rw('h04, seq_cfg.device, 0,  "DEVICE",   "Device",   "7-bit device address. Resets to the sequence configuration address.");
    Reg#(Bit#(16))   rg_register <- csr_reg_rw('h04, 0,              16, "REGISTER", "Register", "Register address, bits 23:16 only unless REG16.");

    csr_reg_def('h08, "WRITE_DATA", "Data for the next write");
    Reg#(Bit#(16))   rg_wdata    <- csr_reg_rw('h08, 0, 0, "DATA", "Write data", "Bits 7:0 only unless DATA16. Latched when COMMAND is accepted.");

    csr_reg_def('h0c, "COMMAND", "Full-word write READ=1 or WRITE=2, SLVERR while busy or while a sequence runs");

    csr_reg_def('h10, "STATUS", "Busy, sticky completion flags and pad levels");
    Reg#(Bool)       rg_busy     <- csr_reg_ro('h10, False, 0, "BUSY", "Busy", "A transfer is outstanding.");
    csr_reg_w1c('h10, False, 1, w_done ? tagged Valid True : tagged Invalid, "DONE", "Done", "A manual transfer completed. Write one to clear.");
    csr_reg_w1c('h10, False, 2, w_nack ? tagged Valid True : tagged Invalid, "NACK", "No ACK", "The target did not acknowledge a byte of the last manual transfer. Write one to clear.");
    Reg#(Bool)       rg_active   <- csr_reg_ro('h10, False, 3, "BUS_ACTIVE", "Bus active", "A START was seen and no STOP yet, from any master.");
    Reg#(Bit#(2))    rg_lines    <- csr_reg_ro('h10, 'b11,  4, "LINES", "Pad levels", "Sampled levels, SCL in bit 4 and SDA in bit 5. Both read one on an idle bus with pull-ups.");

    csr_reg_def('h14, "READ_DATA", "Most recent read result");
    Reg#(Bit#(16))   rg_rdata    <- csr_reg_ro('h14, 0, 0, "DATA", "Read data", "Valid after a read completes with NACK clear.");

    csr_reg_def('h18, "TRANSFERS", "Accepted manual commands");
    let i_count <- csr_reg_counter_ro('h18, UInt#(32)'(0), 0, w_issued, "COUNT", "Transfers", "Commands accepted since reset.");

    function Bool cmd_valid(Bit#(32) data, Bit#(4) strb) = strb == 'hf && (data == 1 || data == 2) && !i_master.busy && !i_seq.running;

    function ActionValue#(BlueCSRResponse_t) exec_cmd(Bit#(32) data, Bit#(4) strb);
        actionvalue
            i_master.request.put(I2CRegRequest_t {
                read:     data == 1,
                device:   rg_device,
                register: rg_register,
                data:     rg_wdata,
                reg16:    rg_reg16,
                data16:   rg_data16,
                restart:  rg_restart
            });
            w_issued <= True;
            return CSR_OKAY;
        endactionvalue
    endfunction

    csr_reg_act_wo('h0c, Bit#(2)'(0), 0, cmd_valid, CSR_SLVERR, exec_cmd, "OP", "Command", "Full-word writes only. Write 1 for READ or 2 for WRITE.");

    //sequencer
    csr_reg_def('h20, "SEQ_STATUS", "Boot sequencer state");
    Reg#(Bool)       rg_seq_run  <- csr_reg_ro('h20, False, 0,  "RUNNING",  "Running", "A sequence is executing.");
    Reg#(Bool)       rg_seq_done <- csr_reg_ro('h20, False, 1,  "DONE",     "Done", "The last run reached its end.");
    Reg#(Bool)       rg_seq_err  <- csr_reg_ro('h20, False, 2,  "ERROR",    "Error", "The last run stopped at a NACK, POSITION is the failing entry.");
    csr_reg_rc('h20, i2c_seq_present(seq_cfg),  3, "PRESENT",  "Present", "A sequencer exists.");
    csr_reg_rc('h20, seq_cfg.writable,          4, "WRITABLE", "Writable", "SEQ_ADDR and SEQ_ENTRY write the sequence memory.");
    Reg#(Bit#(16))   rg_seq_pos  <- csr_reg_ro('h20, 0,     16, "POSITION", "Position", "Entry being executed, or where the last run stopped.");

    function Bool seq_start_valid(Bit#(32) data, Bit#(4) strb) = i2c_seq_present(seq_cfg) && !i_seq.running && !i_master.busy;

    function ActionValue#(BlueCSRResponse_t) exec_seq_start(Bit#(32) data, Bit#(4) strb);
        actionvalue
            Bit#(16) entry = data[15:0];
            i_seq.start(unpack(truncate(entry)));
            return CSR_OKAY;
        endactionvalue
    endfunction

    csr_reg_def('h24, "SEQ_START", "Runs the sequence that starts at the written entry, SLVERR while busy or without a sequencer");
    csr_reg_act_wo('h24, Bit#(16)'(0), 0, seq_start_valid, CSR_SLVERR, exec_seq_start, "ENTRY", "First entry", "Entry address of the sequence. The boot sequence starts at 0, further sequences follow it, each closed by END.");

    if(seq_cfg.writable) begin
        csr_reg_def('h28, "SEQ_ADDR", "Entry address and operation for the next SEQ_ENTRY write");
        Reg#(Bit#(16)) rg_seq_addr <- csr_reg_rw('h28, 0, 0,  "ADDR", "Address", "Entry address, incremented by every SEQ_ENTRY write.");
        Reg#(Bit#(2))  rg_seq_op   <- csr_reg_rw('h28, 0, 16, "OP",   "Operation", "0 WRITE, 1 DELAY (ticks in REGISTER and DATA), 2 END.");

        function Bool entry_valid(Bit#(32) data, Bit#(4) strb) = strb == 'hf && !i_seq.running;

        function ActionValue#(BlueCSRResponse_t) exec_entry(Bit#(32) data, Bit#(4) strb);
            actionvalue
                Bit#(16) reg_bits  = data[31:16];
                Bit#(16) data_bits = data[15:0];
                i_seq.store(unpack(truncate(rg_seq_addr)), I2CSeqEntry_t {
                    op:       unpack(rg_seq_op),
                    register: truncate(reg_bits),
                    data:     truncate(data_bits)
                });
                rg_seq_addr <= rg_seq_addr + 1;
                return CSR_OKAY;
            endactionvalue
        endfunction

        csr_reg_def('h2c, "SEQ_ENTRY", "Full-word write stores one entry at SEQ_ADDR and increments it, SLVERR while running");
        csr_reg_act_wo('h2c, Bit#(32)'(0), 0, entry_valid, CSR_SLVERR, exec_entry, "ENTRY", "Entry", "REGISTER in bits 31:16 and DATA in bits 15:0, truncated to the configured widths.");
    end

    (* fire_when_enabled, no_implicit_conditions *)
    rule r_status;
        rg_busy     <= i_master.busy;
        rg_active   <= i_master.bus_active;
        rg_lines    <= i_master.lines;
        rg_seq_run  <= i_seq.running;
        rg_seq_done <= i_seq.done;
        rg_seq_err  <= i_seq.error;
        rg_seq_pos  <= zeroExtend(pack(i_seq.position));
        i_master.prescale(rg_prescale);
    endrule

    //a ROM image runs once from entry 0 after reset
    rule r_autostart (isValid(seq_cfg.rom) && !rg_started && !i_master.busy);
        i_seq.start(0);
        rg_started <= True;
    endrule

    rule r_seq_request;
        let req <- i_seq.request.get;
        i_master.request.put(req);
    endrule

    //the sequencer owns the master from start to its last response
    rule r_complete;
        let rsp <- i_master.response.get;
        if(i_seq.running)
            i_seq.response.put(rsp);
        else begin
            if(rsp.read) rg_rdata <= rsp.data;
            w_done <= True;
            w_nack <= rsp.nack;
        end
    endrule

    return i_master.pins;
endmodule

endpackage
