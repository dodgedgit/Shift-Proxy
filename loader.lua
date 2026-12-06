--[[ ChaCha20-encrypted script loader (Creative Growtopia Lua API, also works in Bothax).
  1. On your computer/Termux: python3 encrypt_script.py my_script.lua my_script.enc
     This prints a KEY_HEX and NONCE_HEX - paste both below.
  2. Upload my_script.enc to GitHub and put its raw.githubusercontent.com link in URL below.
  3. Run this loader. It downloads the .enc file, decrypts it in memory, and runs it.
  The key lives in this loader file, so whoever has this file can decrypt the .enc file -
  that is true of any client-side encryption, not a flaw specific to this one. ]]--

local URL       = "https://raw.githubusercontent.com/dodgedgit/Shift-Proxy/main/ShiftProxy_CGT-1.enc"
local KEY_HEX   = "ce06576b16d9938089500f600a2e5381e7a7d289ff17df91d593e51800a4ddfc" -- 64 hex chars (32 bytes)
local NONCE_HEX = "0751e118388155f82dcf4918" -- 24 hex chars (12 bytes)

------------------------------------------------------------------ ChaCha20 (verified against a reference implementation)
local function rotl32(x, n)
  x = x & 0xFFFFFFFF
  return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF
end

local function qr(s, a, b, c, d)
  s[a] = (s[a] + s[b]) & 0xFFFFFFFF; s[d] = s[d] ~ s[a]; s[d] = rotl32(s[d], 16)
  s[c] = (s[c] + s[d]) & 0xFFFFFFFF; s[b] = s[b] ~ s[c]; s[b] = rotl32(s[b], 12)
  s[a] = (s[a] + s[b]) & 0xFFFFFFFF; s[d] = s[d] ~ s[a]; s[d] = rotl32(s[d], 8)
  s[c] = (s[c] + s[d]) & 0xFFFFFFFF; s[b] = s[b] ~ s[c]; s[b] = rotl32(s[b], 7)
end

local CONST = {0x61707865, 0x3320646e, 0x79622d32, 0x6b206574}

local function u32le(data, i)
  local b1, b2, b3, b4 = data:byte(i, i + 3)
  return b1 | (b2 << 8) | (b3 << 16) | (b4 << 24)
end

local function le32(w)
  return string.char(w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, (w >> 24) & 0xFF)
end

local function block(key, counter, nonce)
  local state = {}
  for i = 1, 4 do state[i] = CONST[i] end
  for i = 1, 8 do state[4 + i] = u32le(key, (i - 1) * 4 + 1) end
  state[13] = counter
  for i = 1, 3 do state[13 + i] = u32le(nonce, (i - 1) * 4 + 1) end

  local w = {}
  for i = 1, 16 do w[i] = state[i] end
  for _ = 1, 10 do
    qr(w, 1, 5, 9, 13); qr(w, 2, 6, 10, 14); qr(w, 3, 7, 11, 15); qr(w, 4, 8, 12, 16)
    qr(w, 1, 6, 11, 16); qr(w, 2, 7, 12, 13); qr(w, 3, 8, 9, 14); qr(w, 4, 5, 10, 15)
  end

  local out = {}
  for i = 1, 16 do out[i] = le32((w[i] + state[i]) & 0xFFFFFFFF) end
  return table.concat(out)
end

local function chacha20_xor(data, key, nonce, counter)
  counter = counter or 1
  local out, pos, n = {}, 1, #data
  while pos <= n do
    local ks = block(key, counter, nonce)
    local len_ = math.min(64, n - pos + 1)
    local chars = {}
    for i = 1, len_ do
      chars[i] = string.char(data:byte(pos + i - 1) ~ ks:byte(i))
    end
    out[#out + 1] = table.concat(chars)
    pos = pos + 64
    counter = counter + 1
  end
  return table.concat(out)
end

local function fromHex(h)
  return (h:gsub("%x%x", function(cc) return string.char(tonumber(cc, 16)) end))
end

------------------------------------------------------------------ fetch, decrypt, run
local key, nonce = fromHex(KEY_HEX), fromHex(NONCE_HEX)
if #key ~= 32 or #nonce ~= 12 then
  LogToConsole("`4KEY_HEX must be 64 hex chars and NONCE_HEX must be 24 hex chars")
  return
end

local r = MakeRequest(URL, "GET")
if not r or r.status ~= 200 then
  LogToConsole("`4Couldn't download the script: HTTP " .. tostring(r and r.status))
  return
end

local ok, plain = pcall(chacha20_xor, r.content, key, nonce, 1)
if not ok then
  LogToConsole("`4Decryption error: " .. tostring(plain))
  return
end

if type(load) == "function" then
  local fn, err = load(plain)
  if not fn then
    LogToConsole("`4Decrypted script didn't parse (wrong key, or the file wasn't encrypted with this loader): " .. tostring(err))
    return
  end
  fn()
else
  if not RunThread(plain, "Decrypted Script") then
    LogToConsole("`4Couldn't start the decrypted script (too many scripts running?)")
  end
end
