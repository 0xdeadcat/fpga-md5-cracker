#!/usr/bin/env python3
"""Host-side control script for FPGA MD5 Cracker.

Cracks raw MD5 hashes (32-char hex strings).

Usage:
    python md5_crack.py <serial_port> crack <md5_hex> [--length N]
    python md5_crack.py <serial_port> monitor [--length N]
    python md5_crack.py <serial_port> stop
    python md5_crack.py <serial_port> status

Options:
    --length N, -l N    Skip to password length N (1-8), skipping shorter lengths

Example:
    python md5_crack.py COM4 crack 5f4dcc3b5aa765d61d8327deb882cf99
    python md5_crack.py COM4 crack 5f4dcc3b5aa765d61d8327deb882cf99 --length 8
    python md5_crack.py COM4 monitor
"""

import sys
import os
import struct
import serial
import time


def key64_to_password(key64):
    """Extract password characters from 64-bit key.

    Key is packed as 8 bytes, MSB first: each byte is one 8-bit ASCII char.
    Trailing NUL bytes are stripped.
    """
    chars = []
    for i in range(8):
        c = (key64 >> (56 - i * 8)) & 0xFF
        if c == 0:
            break
        chars.append(chr(c))
    return ''.join(chars)


def password_to_key64(password):
    """Convert password string to 64-bit key.

    Each character occupies one byte (8 bits), packed MSB first.
    Maximum 8 characters.
    """
    key = 0
    for i, c in enumerate(password[:8]):
        key |= (ord(c) & 0xFF) << (56 - i * 8)
    return key


def parse_md5_hash(hex_str):
    """Parse a 32-char hex MD5 hash into 128-bit integer (MSB first).

    The hex string represents the standard MD5 digest byte order.
    We convert it to our internal format: {A_reg, B_reg, C_reg, D_reg}
    where each register is byte-swapped from the digest representation.

    MD5 digest "d41d8cd9..." means bytes d4,1d,8c,d9 which is A in LE.
    So A_reg = 0xd98c1dd4 (byte-swapped).
    """
    hex_str = hex_str.strip().lower()
    if len(hex_str) != 32:
        raise ValueError(f"MD5 hash must be 32 hex characters, got {len(hex_str)}")

    # Parse the 4 x 32-bit words from the digest hex string
    # Each word is 8 hex chars = 4 bytes, but stored little-endian in MD5
    result = 0
    for word_idx in range(4):
        word_hex = hex_str[word_idx * 8:(word_idx + 1) * 8]
        # Digest bytes are in order: byte0, byte1, byte2, byte3
        # But the register value is byte3<<24 | byte2<<16 | byte1<<8 | byte0
        b0 = int(word_hex[0:2], 16)
        b1 = int(word_hex[2:4], 16)
        b2 = int(word_hex[4:6], 16)
        b3 = int(word_hex[6:8], 16)
        reg_val = (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
        result = (result << 32) | reg_val

    return result


def send_target(ser, target_128bit):
    """Send command 0x02 + 16 bytes (128-bit target hash, MSB first)."""
    data = target_128bit.to_bytes(16, 'big')
    ser.write(b'\x02' + data)
    print(f"  Target hash: 0x{target_128bit:032X}")


def send_start(ser):
    """Send command 0x07 to start cracking."""
    ser.write(b'\x07')
    print("  Cracking started!")


def send_stop(ser):
    """Send command 0x03 to stop cracking."""
    ser.write(b'\x03')
    print("  Cracking stopped.")


def send_status(ser):
    """Send command 0x06 to request status."""
    ser.write(b'\x06')


NUM_CORES = 50
CLOCK_MHZ = 80
CYCLES_PER_KEY = 67
COUNTER_MAX = 0x100000000  # 32-bit counter wraps at 4,294,967,296

# Keyspace: 95 printable ASCII characters (0x20..0x7E), passwords 1-8 chars
CHARSET_SIZE = 95
KEYSPACE_BY_LEN = []
_cumul = 0
for _n in range(1, 9):
    _cumul += CHARSET_SIZE ** _n
    KEYSPACE_BY_LEN.append(_cumul)
TOTAL_KEYSPACE = KEYSPACE_BY_LEN[-1]


def format_time(seconds):
    """Format seconds into HH:MM:SS."""
    if seconds < 0 or seconds > 999 * 3600:
        return "--:--:--"
    h = int(seconds) // 3600
    m = (int(seconds) % 3600) // 60
    s = int(seconds) % 60
    return f"{h:02d}:{m:02d}:{s:02d}"


def format_count(n):
    """Format a large number with commas."""
    return f"{n:,}"


def progress_bar(fraction, width=30):
    """Render a progress bar like [######----]."""
    filled = int(fraction * width)
    filled = max(0, min(filled, width))
    return '#' * filled + '-' * (width - filled)


def draw_dashboard(md5_hex, status, elapsed, total_keys,
                   rate, rate_smooth, found_password=None, found_key=None,
                   min_length=1, key_offset=0):
    """Render the live dashboard to stdout using ANSI escape codes."""
    W = 60
    lines = []
    lines.append('=' * W)
    lines.append(f"  FPGA MD5 CRACKER \u2014 {NUM_CORES} cores @ {CLOCK_MHZ} MHz")
    lines.append('=' * W)
    lines.append(f"  Target hash:  {md5_hex}")
    lines.append('-' * W)
    lines.append(f"  Status:       {status}")
    lines.append(f"  Elapsed:      {format_time(elapsed)}")
    lines.append(f"  Keys checked: {format_count(total_keys)}")
    lines.append(f"  Rate:         {format_count(int(rate_smooth))} keys/sec")
    lines.append(f"  Rate:         {rate_smooth / 1e6:.2f} MKeys/sec")
    lines.append('-' * W)
    effective_keys = total_keys + key_offset
    lines.append("  Keyspace coverage:")

    for length in range(1, 9):
        if length < min_length:
            bar = progress_bar(0, 20)
            lines.append(f"    {length}-char:  [{bar}]         \u2014 SKIPPED")
            continue
        cumul = KEYSPACE_BY_LEN[length - 1]
        if effective_keys >= cumul:
            frac = 1.0
            eta_str = "DONE"
        else:
            frac = effective_keys / cumul if cumul > 0 else 0.0
            if rate_smooth > 0:
                remaining = cumul - effective_keys
                eta_sec = remaining / rate_smooth
                eta_str = f"~{format_time(eta_sec)} left"
            else:
                eta_str = "estimating..."
        bar = progress_bar(frac, 20)
        pct = frac * 100
        lines.append(f"    {length}-char:  [{bar}] {pct:5.1f}%  \u2014 {eta_str}")

    lines.append('=' * W)

    if found_password is not None:
        lines.append('')
        lines.append('*' * W)
        lines.append('*' + ' PASSWORD FOUND! '.center(W - 2) + '*')
        lines.append('*' * W)
        if found_key is not None:
            lines.append(f'  64-bit key: 0x{found_key:016X}')
        lines.append(f'  Password:   "{found_password}"')
        lines.append(f'  Time:       {format_time(elapsed)}')
        lines.append(f'  Keys tried: {format_count(total_keys)}')
        lines.append('*' * W)

    sys.stdout.write('\033[H\033[2J')
    sys.stdout.write('\n'.join(lines) + '\n')
    sys.stdout.flush()


def monitor(ser, md5_hex="(unknown)", auto_poll=True,
            key_offset=0, min_length=1):
    """Live-updating monitor with auto-polling status from FPGA."""
    if sys.platform == 'win32':
        os.system('')

    start_time = time.time()
    prev_raw_count = 0
    wraparound_offset = 0
    total_keys = 0
    prev_poll_time = start_time
    prev_poll_keys = 0
    rate_instant = 0.0
    rate_smooth = 0.0
    smoothing = 0.3
    status_text = "RUNNING"
    found_password = None
    found_key = None
    poll_interval = 0.5
    last_poll = 0.0
    buf = b""

    try:
        while True:
            now = time.time()

            if auto_poll and (now - last_poll) >= poll_interval:
                send_status(ser)
                last_poll = now

            data = ser.read(ser.in_waiting or 1)
            if data:
                buf += data

            while b'\n' in buf:
                line, buf = buf.split(b'\n', 1)
                line = line.strip()

                if line.startswith(b'FOUND:'):
                    key_hex = line[6:].decode('ascii')
                    key64 = int(key_hex, 16)
                    found_password = key64_to_password(key64)
                    found_key = key64
                    status_text = "FOUND"
                    elapsed = now - start_time
                    draw_dashboard(md5_hex, status_text,
                                   elapsed, total_keys, rate_instant,
                                   rate_smooth, found_password, found_key,
                                   min_length, key_offset)
                    return found_password

                elif line.startswith(b'STATUS:'):
                    count_hex = line[7:].decode('ascii')
                    raw_count = int(count_hex, 16)

                    if raw_count < prev_raw_count:
                        wraparound_offset += COUNTER_MAX
                    prev_raw_count = raw_count
                    total_keys = wraparound_offset + raw_count

                    dt = now - prev_poll_time
                    if dt > 0.05:
                        dk = total_keys - prev_poll_keys
                        rate_instant = dk / dt
                        if rate_smooth == 0.0:
                            rate_smooth = rate_instant
                        else:
                            rate_smooth = smoothing * rate_instant + (1 - smoothing) * rate_smooth
                        prev_poll_time = now
                        prev_poll_keys = total_keys

                elif line == b'OK':
                    pass

            elapsed = now - start_time
            draw_dashboard(md5_hex, status_text, elapsed,
                           total_keys, rate_instant, rate_smooth,
                           found_password, found_key,
                           min_length, key_offset)

            time.sleep(0.05)

    except KeyboardInterrupt:
        elapsed = time.time() - start_time
        status_text = "STOPPED (Ctrl+C)"
        draw_dashboard(md5_hex, status_text, elapsed,
                       total_keys, rate_instant, rate_smooth,
                       min_length=min_length, key_offset=key_offset)
        print(f"\n  Session summary:")
        print(f"    Elapsed:      {format_time(elapsed)}")
        print(f"    Keys checked: {format_count(total_keys)}")
        print(f"    Avg rate:     {total_keys / elapsed:,.0f} keys/sec" if elapsed > 0 else "")
        print()
        raise


def cmd_crack(ser, md5_hex, min_length=1):
    """Set up and start cracking a hash."""
    target = parse_md5_hash(md5_hex)

    key_offset = 0
    if min_length > 1:
        key_offset = KEYSPACE_BY_LEN[min_length - 2]

    print(f"Cracking MD5: {md5_hex}")
    print(f"  Target (internal): 0x{target:032X}")
    print(f"  Mode: base-95 password enumeration (lengths {min_length}-8)")
    print(f"  Cores: {NUM_CORES} @ {CLOCK_MHZ} MHz")
    if min_length > 1:
        print(f"  Skipping lengths 1-{min_length - 1} ({format_count(key_offset)} keys)")
    print()

    send_target(ser, target)
    time.sleep(0.05)

    send_start(ser)

    time.sleep(0.2)
    monitor(ser, md5_hex=md5_hex,
            key_offset=key_offset, min_length=min_length)


def parse_length_arg(args):
    """Parse --length N or -l N from argument list."""
    min_length = 1
    remaining = []
    i = 0
    while i < len(args):
        if args[i] in ('--length', '-l'):
            if i + 1 >= len(args):
                print("Error: --length requires a value (1-8)")
                sys.exit(1)
            try:
                min_length = int(args[i + 1])
            except ValueError:
                print(f"Error: invalid length '{args[i + 1]}', must be 1-8")
                sys.exit(1)
            if min_length < 1 or min_length > 8:
                print(f"Error: length must be 1-8, got {min_length}")
                sys.exit(1)
            i += 2
        else:
            remaining.append(args[i])
            i += 1
    return min_length, remaining


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)

    port = sys.argv[1]
    cmd = sys.argv[2]
    min_length, extra_args = parse_length_arg(sys.argv[3:])

    ser = serial.Serial(port, 115200, timeout=0.1)
    time.sleep(0.1)

    try:
        if cmd == "crack":
            if len(extra_args) < 1:
                print("Usage: md5_crack.py <port> crack <32-char-md5-hex> [--length N]")
                sys.exit(1)
            md5_hex = extra_args[0]
            cmd_crack(ser, md5_hex, min_length=min_length)

        elif cmd == "monitor":
            key_offset = KEYSPACE_BY_LEN[min_length - 2] if min_length > 1 else 0
            monitor(ser, key_offset=key_offset, min_length=min_length)

        elif cmd == "stop":
            send_stop(ser)

        elif cmd == "status":
            send_status(ser)
            time.sleep(0.2)
            data = ser.read(ser.in_waiting or 64)
            if data:
                print(data.decode('ascii', errors='replace').strip())

        elif cmd == "test":
            import hashlib
            print("Running self-tests...")

            # Test parse_md5_hash
            h = "d41d8cd98f00b204e9800998ecf8427e"
            val = parse_md5_hash(h)
            print(f"  parse_md5_hash('{h}') = 0x{val:032X}")

            # Test key conversion roundtrip
            for pw in ["a", "abc", "password", " ", "!@#$%"]:
                k = password_to_key64(pw)
                pw_back = key64_to_password(k)
                print(f"  '{pw}' -> 0x{k:016X} -> '{pw_back}'")
                assert pw_back == pw, f"Roundtrip failed: '{pw}' -> '{pw_back}'"

            # Test hashlib cross-check
            for pw in ["", "a", "abc", "password"]:
                md5 = hashlib.md5(pw.encode()).hexdigest()
                val = parse_md5_hash(md5)
                print(f"  MD5('{pw}') = {md5} -> 0x{val:032X}")

            print("Self-tests passed!")

        else:
            print(f"Unknown command: {cmd}")
            print(__doc__)
            sys.exit(1)

    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        ser.close()


if __name__ == "__main__":
    main()
