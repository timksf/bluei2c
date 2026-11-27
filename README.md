# bluei2c

A thin Bluespec layer over Alex Forencich's [verilog-i2c](https://github.com/alexforencich/verilog-i2c), which does
all bus-level work. Its `i2c_master` RTL is bound through BVI in `hdl/src/wrap` and used unmodified.

| Package | Constructor | Function |
| --- | --- | --- |
| `I2CMasterBVI` | `mkI2CMasterCore` | `i2c_master` with `Put`/`Get` command and data streams |
| `I2CRegMaster` | `mkI2CRegMaster` | Register read and write requests, 8- or 16-bit registers and data, NACK reporting |
| `I2CSequencer` | `mkI2CSequencer`, `mkI2CBoot` | Register sequences (write, delay, end) from one block RAM, ROM image or writable |
| `I2CCsr` | `i2c_csrs` | [BlueCSR](https://github.com/timksf/bluecsr) register block, [register table](docs/registers.md) |

- Pins (`I2CPins_ifc`) are open drain, so a pad is driven low while `scl_out` or `sda_out` is 0 and the levels
  come back through `lines`
- Reads issue STOP and START between address and data phase as SCCB requires, or a repeated start with `restart`
- A sequence entry is `{op[1:0], register, data}`, one per line in a `$readmemh` file, so `0ff01` writes 0x01 to
  0xff, `1000a` waits 10 ticks and `20000` ends
- Sequences share the memory and `start(entry)` picks one, a ROM image runs from entry 0 after reset

## Use

Include `BlueI2C.mk` in a BSVTools project and `import BlueI2C :: *;`. It adds the sources, BlueCSR and
`i2c_master.v`.

```sh
git submodule update --init --recursive
nix develop ./nix
make -C hdl test        # Icarus Verilog against verilog-i2c's i2c_slave
make -C hdl csr_docs    # regenerate docs/registers.md
```

MIT licensed, as is verilog-i2c.
