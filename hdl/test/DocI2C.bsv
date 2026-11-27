// SPDX-License-Identifier: MIT

package DocI2C;

import BlueCSRCore :: *;
import BlueCSRExport :: *;

import BlueI2C :: *;

//8-bit registers and data, 1024 writable entries starting from a ROM image, 100 kHz SCL at 50 MHz
I2CSeqConfig_t#(8, 8, 10) cfg_doc = I2CSeqConfig_t {
    rom:         tagged Valid "boot.hex",
    writable:    True,
    device:      'h30,
    tick_cycles: 50000
};

module [BlueCSRCtx_t#(32, 32)] doc_i2c_csrs(I2CPins_ifc);
    csr_regmap_def("I2C", "I2C master with register sequencer");
    I2CPins_ifc i_pins <- i2c_csrs(125, cfg_doc);

    //idle bus, only the map matters
    (* fire_when_enabled, no_implicit_conditions *)
    rule r_lines;
        i_pins.lines(1, 1);
    endrule

    return i_pins;
endmodule

(* synthesize *)
module [Module] mkDocI2C(Empty);
    RegMapDoc_t#(32) doc <- doc_blue_csr_markdown(doc_i2c_csrs);

    rule r_write;
        File fh <- $fopen("registers.md", "w");
        $fwrite(fh, "%s\n", doc.reg_defs);
        $fclose(fh);
        $display("registers.md written");
        $finish(0);
    endrule
endmodule

endpackage
