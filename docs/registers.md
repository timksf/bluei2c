I2C I2C master with register sequencer

| Address | Register | Register Description | Field | Bits | Access | Reset | Field Description |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0x00 | CONFIG | Bus timing, read sequencing and transfer widths | PRESCALE | [15:00] | RW | 0x7d | Logic clock cycles per quarter SCL period. Latched every cycle. |
|  |  |  | RESTART | [16:16] | RW | 0x0 | Reads use a repeated start between address and data phase. Zero issues STOP and START as SCCB requires. |
|  |  |  | REG16 | [17:17] | RW | 0x0 | Two register address bytes, most significant first. Resets to the sequence configuration width. |
|  |  |  | DATA16 | [18:18] | RW | 0x0 | Two data bytes, most significant first. Resets to the sequence configuration width. |
| 0x04 | ADDRESS | Target device and register | DEVICE | [06:00] | RW | 0x30 | 7-bit device address. Resets to the sequence configuration address. |
|  |  |  | REGISTER | [31:16] | RW | 0x0 | Register address, bits 23:16 only unless REG16. |
| 0x08 | WRITE_DATA | Data for the next write | DATA | [15:00] | RW | 0x0 | Bits 7:0 only unless DATA16. Latched when COMMAND is accepted. |
| 0x0c | COMMAND | Full-word write READ=1 or WRITE=2, SLVERR while busy or while a sequence runs | OP | [01:00] | WO | 0x0 | Full-word writes only. Write 1 for READ or 2 for WRITE. |
| 0x10 | STATUS | Busy, sticky completion flags and pad levels | BUSY | [00:00] | RO | 0x0 | A transfer is outstanding. |
|  |  |  | DONE | [01:01] | W1C | 0x0 | A manual transfer completed. Write one to clear. |
|  |  |  | NACK | [02:02] | W1C | 0x0 | The target did not acknowledge a byte of the last manual transfer. Write one to clear. |
|  |  |  | BUS_ACTIVE | [03:03] | RO | 0x0 | A START was seen and no STOP yet, from any master. |
|  |  |  | LINES | [05:04] | RO | 0x3 | Sampled levels, SCL in bit 4 and SDA in bit 5. Both read one on an idle bus with pull-ups. |
| 0x14 | READ_DATA | Most recent read result | DATA | [15:00] | RO | 0x0 | Valid after a read completes with NACK clear. |
| 0x18 | TRANSFERS | Accepted manual commands | COUNT | [31:00] | RO | 0x0 | Commands accepted since reset. |
| 0x20 | SEQ_STATUS | Boot sequencer state | RUNNING | [00:00] | RO | 0x0 | A sequence is executing. |
|  |  |  | DONE | [01:01] | RO | 0x0 | The last run reached its end. |
|  |  |  | ERROR | [02:02] | RO | 0x0 | The last run stopped at a NACK, POSITION is the failing entry. |
|  |  |  | PRESENT | [03:03] | RC | 0x1 | A sequencer exists. |
|  |  |  | WRITABLE | [04:04] | RC | 0x1 | SEQ_ADDR and SEQ_ENTRY write the sequence memory. |
|  |  |  | POSITION | [31:16] | RO | 0x0 | Entry being executed, or where the last run stopped. |
| 0x24 | SEQ_START | Runs the sequence that starts at the written entry, SLVERR while busy or without a sequencer | ENTRY | [15:00] | WO | 0x0 | Entry address of the sequence. The boot sequence starts at 0, further sequences follow it, each closed by END. |
| 0x28 | SEQ_ADDR | Entry address and operation for the next SEQ_ENTRY write | ADDR | [15:00] | RW | 0x0 | Entry address, incremented by every SEQ_ENTRY write. |
|  |  |  | OP | [17:16] | RW | 0x0 | 0 WRITE, 1 DELAY (ticks in REGISTER and DATA), 2 END. |
| 0x2c | SEQ_ENTRY | Full-word write stores one entry at SEQ_ADDR and increments it, SLVERR while running | ENTRY | [31:00] | WO | 0x0 | REGISTER in bits 31:16 and DATA in bits 15:0, truncated to the configured widths. |

