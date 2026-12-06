#!/usr/bin/env python3
"""
Encrypts a Lua script with ChaCha20, for use with the matching loader.lua.
Run with Termux's python3. Usage:

    python3 encrypt_script.py my_script.lua my_script.enc

It prints a KEY and NONCE (hex) - copy both into loader.lua (KEY_HEX / NONCE_HEX),
upload my_script.enc to GitHub, and use loader.lua's raw link as the one you run
in-game. Keep the key/nonce; without them the .enc file cannot be restored.
"""
import sys, os, struct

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
        chunk = data[pos:pos+64]
        for i, b in enumerate(chunk):
            out[pos+i] = b ^ ks[i]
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

    data = open(in_path, 'rb').read()
    ct = chacha20_xor(data, key, nonce, counter=1)
    open(out_path, 'wb').write(ct)

    print(f"Encrypted {len(data)} bytes -> {out_path} ({len(ct)} bytes)")
    print()
    print("KEY_HEX   =", key.hex())
    print("NONCE_HEX =", nonce.hex())
    print()
    print("Put these two values into loader.lua, upload", out_path, "to GitHub,")
    print("and set loader.lua's URL to that file's raw.githubusercontent.com link.")

if __name__ == '__main__':
    main()
