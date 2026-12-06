local URL       = "https://raw.githubusercontent.com/dodgedgit/Shift-Proxy/main/ShiftProxy_CGT-1.enc"
local KEY_HEX   = "0298a28efa918e28dff36fa31f09e286a23c7cf0b84dfc268c61acdd5a341c6b"
local NONCE_HEX = "e24ab1747de7eeba5d48e97c"

local MAX_SOURCE_BYTES = 1024 * 1024 -- RunThread source text limit is 1 MiB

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
  return (h:gsub("%x%x", function(cc)
    return string.char(tonumber(cc, 16))
  end))
end

local key, nonce = fromHex(KEY_HEX), fromHex(NONCE_HEX)

if #key ~= 32 or #nonce ~= 12 then
  LogToConsole("`4KEY_HEX must be 64 hex chars and NONCE_HEX must be 24 hex chars")
  return
end

local r = MakeRequest(URL, "GET")

if not r or r.error or r.status ~= 200 then
  LogToConsole("`4Couldn't download the script: HTTP " .. tostring(r and r.status) ..
    " / " .. tostring(r and r.errorMessage or r and r.error or "no response"))
  return
end

if not r.content or #r.content == 0 then
  LogToConsole("`4Downloaded file is empty")
  return
end

local ok, plain = pcall(chacha20_xor, r.content, key, nonce, 1)

if not ok then
  LogToConsole("`4Decryption error: " .. tostring(plain))
  return
end

-- Remove NUL bytes that RunThread rejects (capturing the count for diagnostics)
local cleaned, nul_count = plain:gsub("%z", "")

if nul_count > 0 then
  LogToConsole("`3Warning: Removed " .. tostring(nul_count) .. " NUL bytes from decrypted source.")
end

if #cleaned == 0 then
  LogToConsole("`4Script was empty after NUL removal.")
  return
end

-- Check if the decrypted output is compiled Lua bytecode instead of text
if cleaned:sub(1, 4) == "\27Lua" then
  LogToConsole("`4Error: The decrypted script is Lua bytecode (starts with \\27Lua).")
  LogToConsole("`4RunThread only accepts source text, not compiled bytecode.")
  return
end

if #cleaned > MAX_SOURCE_BYTES then
  LogToConsole("`4Cleaned script is too large for RunThread: " ..
    tostring(#cleaned) .. " bytes (max " .. tostring(MAX_SOURCE_BYTES) .. ")")
  return
end

local queued, threadErr = RunThread(cleaned, "Decrypted Script")

if not queued then
  LogToConsole("`4RunThread failed: " .. tostring(threadErr))
  LogToConsole("`4Cleaned size: " .. tostring(#cleaned) .. " bytes (original: " .. tostring(#plain) .. ")")
  LogToConsole("`4Stop All scripts or restart the client, then run the loader once.")
end