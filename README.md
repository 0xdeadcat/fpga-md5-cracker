# FPGA MD5 Cracker

Brute-force raw MD5 hash cracker on a Zybo Z7-20 (XC7Z020). 50 parallel MD5 cores running at 80 MHz, ~60M hashes/sec total.

## Architecture

- **Target:** Zybo Z7-20 (XC7Z020CLG400-1)
- **Clock:** 80 MHz (MMCM from 125 MHz crystal)
- **Cores:** 50 parallel MD5 crack engines
- **Interface:** PS7 UART over USB (115200 8N1)
- **Enumeration:** Base-95 printable ASCII (0x20-0x7E), passwords 1-8 characters

Each core implements the full MD5 algorithm (RFC 1321) in 66 clock cycles: 1 init + 64 rounds + 1 finalize. Cores enumerate passwords in interleaved fashion (core N starts at digit N, increments by 50).

## Performance

| Password Length | Keyspace | Time to Exhaust |
|-----------------|----------|-----------------|
| 1-4 chars | ~82M | < 2 sec |
| 5 chars | 7.7B | ~2 min |
| 6 chars | 735B | ~3.4 hr |
| 7 chars | 69.8T | ~13.5 days |
| 8 chars | 6.6P | ~3.5 years |

## UART Protocol

```
Host -> FPGA:
  0x02 + 16 bytes    Set target MD5 hash (128-bit, MSB first)
  0x03               Stop cracking
  0x06               Request status
  0x07               Start cracking

FPGA -> Host:
  OK\r\n                         Ready
  STATUS:XXXXXXXX\r\n            32-bit key counter (hex)
  FOUND:XXXXXXXXXXXXXXXX\r\n     64-bit password value (hex)
```

## Usage

### Generate a test hash
```
python scripts/gen_md5_hash.py "password"
# MD5("password") = 5f4dcc3b5aa765d61d8327deb882cf99
```

### Crack a hash
```
python scripts/md5_crack.py COM9 crack 5f4dcc3b5aa765d61d8327deb882cf99
```

### Skip short passwords
```
python scripts/md5_crack.py COM9 crack 5f4dcc3b5aa765d61d8327deb882cf99 --length 6
```

### Monitor / Stop
```
python scripts/md5_crack.py COM9 monitor
python scripts/md5_crack.py COM9 stop
```

### Verify a hash
```
python scripts/gen_md5_hash.py --verify "password" 5f4dcc3b5aa765d61d8327deb882cf99
```

## Building

### Prerequisites
- Xilinx Vivado 2019.1
- Xilinx SDK 2019.1
- Zybo Z7-20 connected via USB-JTAG

### Build and flash
```
build_and_flash.bat
```

This runs all 5 steps: Vivado synthesis/implementation, HWH generation, FSBL build, BOOT.BIN creation, and QSPI programming. Takes ~15-20 minutes.

After flashing, set JP5 to QSPI (pins 2-3) and power cycle.

### Simulation
Testbenches verify the MD5 core against RFC 1321 vectors and the crack engine against known passwords.

## File Structure

```
src/
  md5/md5_core.v           MD5 hash engine (66 cycles/hash)
  md5/md5_crack_engine.v   Per-core wrapper (base-95 enumeration + padding)
  md5_cracker_top.v        Top-level (50 cores, UART, match arbitrator)
  uart/                    AXI UART bridge (shared with DES project)
sim/
  tb_md5_core.v            Core testbench (RFC 1321 vectors)
  tb_md5_crack_engine.v    Engine testbench (search verification)
scripts/
  md5_crack.py             Host control script with live dashboard
  gen_md5_hash.py          Hash generator / verifier
constraints/
  zybo_z7.xdc              Pin constraints for Zybo Z7-20
build_vivado.tcl           Vivado synthesis/implementation script
build_fsbl.tcl             FSBL build script
gen_hdf.tcl                Hardware handoff generation
boot.bif                   Boot image format for BOOT.BIN
build_and_flash.bat        One-click build and QSPI flash
```

## Scope

This cracker handles **raw unsalted MD5 hashes only** - the 32-character hex strings produced by `hashlib.md5()`. Common in legacy web applications, database dumps, and CTF challenges.

It does **not** handle iterated/salted variants like `$1$` (MD5-crypt), `$5$` (SHA-256-crypt), `$6$` (SHA-512-crypt), bcrypt, or scrypt.

## Resource Utilization

| Resource | Used | Available | Utilization |
|----------|------|-----------|-------------|
| Slice LUTs | ~40,800 | 53,200 | ~77% |
| Slice Registers | ~21,400 | 106,400 | ~20% |
| DSP48E1 | 0 | 220 | 0% |
| Block RAM | 0 | 140 | 0% |
