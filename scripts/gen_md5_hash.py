#!/usr/bin/env python3
"""Generate MD5 hashes for testing the FPGA MD5 cracker.

Usage:
    python gen_md5_hash.py <password>
    python gen_md5_hash.py --verify <password> <md5_hex>

Examples:
    python gen_md5_hash.py "password"
    python gen_md5_hash.py "abc"
    python gen_md5_hash.py --verify "password" 5f4dcc3b5aa765d61d8327deb882cf99
"""

import hashlib
import sys


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)

    if sys.argv[1] == "--verify":
        if len(sys.argv) < 4:
            print("Usage: gen_md5_hash.py --verify <password> <md5_hex>")
            sys.exit(1)
        password = sys.argv[2]
        expected = sys.argv[3].strip().lower()
        actual = hashlib.md5(password.encode()).hexdigest()
        if actual == expected:
            print(f"MATCH: MD5(\"{password}\") = {actual}")
        else:
            print(f"MISMATCH!")
            print(f"  Expected: {expected}")
            print(f"  Actual:   {actual}")
            sys.exit(1)
    else:
        password = sys.argv[1]
        md5_hex = hashlib.md5(password.encode()).hexdigest()
        print(f"MD5(\"{password}\") = {md5_hex}")
        print(f"  Use with cracker: python md5_crack.py <port> crack {md5_hex}")


if __name__ == "__main__":
    main()
