`timescale 1ns / 1ps

//i2c_slave with a 256-byte register file, the first one (REG16 = 0) or two (REG16 = 1) bytes of a write set the
//register pointer, later bytes store and advance it, reads advance it, a 16-bit pointer indexes with its low byte
module reg_target #(
    parameter [6:0] ADDRESS = 7'h30,
    parameter       REG16   = 0
) (
    input  wire clk,
    input  wire rst,
    input  wire scl_i,
    input  wire sda_i,
    output wire scl_o,
    output wire sda_o
);
    reg  [7:0] mem [0:255];
    reg  [7:0] rg_pointer = 8'h00;
    reg  [1:0] rg_header  = 2'd0;
    wire [7:0] wr_data;
    wire       wr_valid, wr_last, rd_ready;

    integer i;
    initial begin
        for (i = 0; i < 256; i = i + 1)
            mem[i] = 8'h00;
        mem[8'h0a] = 8'h26;
        mem[8'h0b] = 8'h42;
    end

    i2c_slave #(.FILTER_LEN(2)) i_slave (
        .clk(clk),
        .rst(rst),
        .release_bus(1'b0),
        .s_axis_data_tdata(mem[rg_pointer]),
        .s_axis_data_tvalid(1'b1),
        .s_axis_data_tready(rd_ready),
        .s_axis_data_tlast(1'b0),
        .m_axis_data_tdata(wr_data),
        .m_axis_data_tvalid(wr_valid),
        .m_axis_data_tready(1'b1),
        .m_axis_data_tlast(wr_last),
        .scl_i(scl_i),
        .scl_o(scl_o),
        .scl_t(),
        .sda_i(sda_i),
        .sda_o(sda_o),
        .sda_t(),
        .busy(),
        .bus_address(),
        .bus_addressed(),
        .bus_active(),
        .enable(1'b1),
        .device_address(ADDRESS),
        .device_address_mask(7'h7f)
    );

    always @(posedge clk) begin
        if (wr_valid) begin
            if (rg_header < (REG16 ? 2 : 1)) begin
                rg_pointer <= wr_data;
                rg_header  <= rg_header + 1;
            end else begin
                mem[rg_pointer] <= wr_data;
                rg_pointer      <= rg_pointer + 1;
            end
            if (wr_last)
                rg_header <= 2'd0;
        end else if (rd_ready) begin
            rg_pointer <= rg_pointer + 1;
        end
    end
endmodule

//open-drain bus between mkTestI2CRegMaster, an 8-bit register target at 0x30 and a 16-bit one at 0x3c
module test_i2c;
    reg rg_clk   = 1'b0;
    reg rg_rst_n = 1'b0;

    always #5 rg_clk = ~rg_clk;

    wire m_scl_o, m_sda_o, a_scl_o, a_sda_o, b_scl_o, b_sda_o;
    wire scl = m_scl_o & a_scl_o & b_scl_o;
    wire sda = m_sda_o & a_sda_o & b_sda_o;
    wire finished, passed;

    mkTestI2CRegMaster i_dut (
        .CLK(rg_clk),
        .RST_N(rg_rst_n),
        .scl_out(m_scl_o),
        .sda_out(m_sda_o),
        .scl_in(scl),
        .sda_in(sda),
        .finished(finished),
        .passed(passed)
    );

    reg_target #(.ADDRESS(7'h30), .REG16(0)) i_reg8 (
        .clk(rg_clk), .rst(!rg_rst_n), .scl_i(scl), .sda_i(sda), .scl_o(a_scl_o), .sda_o(a_sda_o)
    );

    reg_target #(.ADDRESS(7'h3c), .REG16(1)) i_reg16 (
        .clk(rg_clk), .rst(!rg_rst_n), .scl_i(scl), .sda_i(sda), .scl_o(b_scl_o), .sda_o(b_sda_o)
    );

    initial begin
        #20 rg_rst_n = 1'b1;
        wait (finished);
        #100;
        $finish;
    end

    initial begin
        #20000000;
        $display("FAIL: timeout");
        $finish;
    end
endmodule
