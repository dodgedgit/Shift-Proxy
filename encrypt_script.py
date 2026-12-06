#!/usr/bin/env python3
"""
Encrypts a Lua script with ChaCha20 and writes it as HEX TEXT.

Usage:
    python3 encrypt_script.py my_script.lua my_script.enc [key_hex] [nonce_hex]

Prints KEY_HEX / NONCE_HEX. Put them in loader.lua, upload the .enc to GitHub.
A magic header is prepended so the loader can verify decryption worked.
"""
import sys, os, struct

MAGIC = b"--SHIFT_OK\n"

def rotl32(x, n):
    x &= 0xFFFFFFFF
    return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF

def quarter_round(s, a, b, c, d):
    s[a] = (s[a] + s[b]) & 0xFFFFFFFF; s[d] ^= s[a]; s[d] = rotl32(s[d], 16)
    s[c] = (s[c] + s[d]) & 0xFFFFFFFF; s[b] ^= s[c]; s[b] = rotl32(s[b], 12)
    s[a] = (s[a] + s[b]) & 0xFFFFFFFF; s[d] ^= s[a]; s[d] = rotl32(s[d], 8)
    s[c] = (s[c] + s[d]) & 0xFFFFFFFF; s[b] ^= s[c]; s[b] = rotl32(s[b], 7)

CONST = (0x61707865, 0x3320646e, 0x79622d32, 0x6b206574)

def chacha20_block(key32, counter, nonce12):
    key_words = struct.unpack('<8I', key32)
    nonce_words = struct.unpack('<3I', nonce12)
    state = list(CONST) + list(key_words) + [counter] + list(nonce_words)
    w = state[:]
    for _ in range(10):
        quarter_round(w, 0, 4, 8, 12)
        quarter_round(w, 1, 5, 9, 13)
        quarter_round(w, 2, 6, 10, 14)
        quarter_round(w, 3, 7, 11, 15)
        quarter_round(w, 0, 5, 10, 15)
        quarter_round(w, 1, 6, 11, 12)
        quarter_round(w, 2, 7, 8, 13)
        quarter_round(w, 3, 4, 9, 14)
    out = [(w[i] + state[i]) & 0xFFFFFFFF for i in range(16)]
    return struct.pack('<16I', *out)

def chacha20_xor(data, key32, nonce12, counter=1):
    out = bytearray(len(data))
    pos, blk = 0, counter
    while pos < len(data):
        ks = chacha20_block(key32, blk, nonce12)
        chunk = data[pos:pos + 64]
        for i, b in enumerate(chunk):
            out[pos + i] = b ^ ks[i]
        pos += 64
        blk += 1
    return bytes(out)

def main():
    if len(sys.argv) < 3:
        print("Usage: python3 encrypt_script.py <input.lua> <output.enc> [key_hex] [nonce_hex]")
        sys.exit(1)
    in_path, out_path = sys.argv[1], sys.argv[2]
    key = bytes.fromhex(sys.argv[3]) if len(sys.argv) > 3 else os.urandom(32)
    nonce = bytes.fromhex(sys.argv[4]) if len(sys.argv) > 4 else os.urandom(12)
    assert len(key) == 32, "key must be 32 bytes (64 hex chars)"
    assert len(nonce) == 12, "nonce must be 12 bytes (24 hex chars)"

    src = open(in_path, 'rb').read()
    if b"\x00" in src:
        print(f"WARNING: source contains {src.count(b'\x00')} NUL bytes - RunThread will reject it.")
    if len(src) > 1024 * 1024 - len(MAGIC):
        print("WARNING: source is over 1 MiB - RunThread will reject it.")

    data = MAGIC + src
    ct = chacha20_xor(data, key, nonce, counter=1)

    # Self-test: decrypt and compare before writing anything
    assert chacha20_xor(ct, key, nonce, counter=1) == data, "round-trip failed"

    with open(out_path, 'w') as f:
        f.write(ct.hex())

    print(f"Encrypted {len(src)} bytes -> {out_path} ({len(ct.hex())} hex chars)")
    print()
    print('KEY_HEX   = "%s"' % key.hex())
    print('NONCE_HEX = "%s"' % nonce.hex())
    print()
    print("Put these into loader.lua and upload", out_path, "to GitHub.")

if __name__ == '__main__':
    main()
