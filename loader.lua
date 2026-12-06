local URL       = "https://raw.githubusercontent.com/dodgedgit/Shift-Proxy/main/ShiftProxy_CGT-1.enc"
local KEY_HEX   = "211d6faabcac3f39c38b0d82016f81633008d7e7948482a6fb9387bc145dd50f"
local NONCE_HEX = "4c0e9eb7f930c653ab794b7c"
local MAGIC     = "--SHIFT_OK\n"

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

local function preview(s)
  local p = tostring(s):sub(1, 40):gsub("[^%g ]", "?")
  return p
end

local key, nonce = fromHex(KEY_HEX), fromHex(NONCE_HEX)
<<<<<<< Updated upstream
=======
if #key ~= 32 or #nonce ~= 12 then
  LogToConsole("`4Bad KEY_HEX / NONCE_HEX length (need 64 and 24 hex chars).")
  return
end
>>>>>>> Stashed changes

-- Download
local r = MakeRequest(URL, "GET")
if not r or r.error or r.status ~= 200 then
  LogToConsole("`4Download failed: HTTP " .. tostring(r and r.status))
  return
end

-- The .enc file is hex text
local hex = r.content:gsub("%s", "")
if #hex == 0 or #hex % 2 ~= 0 or hex:find("%X") then
  LogToConsole("`4Downloaded data is not valid hex. Preview: " .. preview(r.content))
  return
end

-- Decrypt
local ok, plain = pcall(chacha20_xor, fromHex(hex), key, nonce, 1)
if not ok then
  LogToConsole("`4Decryption error: " .. tostring(plain))
  return
end

<<<<<<< Updated upstream
-- Remove NUL bytes
local cleaned, nul_count = plain:gsub("%z", "")
if nul_count > 0 then
  LogToConsole("`3Loader: Removed " .. tostring(nul_count) .. " NUL bytes.")
=======
-- Verify magic header (proves key, nonce and download are all correct)
if plain:sub(1, #MAGIC) ~= MAGIC then
  LogToConsole("`4Bad decrypt (wrong key/nonce or stale file). First bytes: " .. preview(plain))
  return
end

if #plain > 1048576 or plain:find("%z") then
  LogToConsole("`4Decrypted script is over 1 MiB or contains NUL bytes.")
  return
end

if plain:sub(#MAGIC + 1, #MAGIC + 4) == "\27Lua" then
  LogToConsole("`4Decrypted file is Lua bytecode; RunThread needs plain text.")
  return
end

LogToConsole("`2Loader: decrypted OK (" .. #plain .. " bytes).")

local queued, threadErr = RunThread(plain, "ShiftProxy")
if not queued then
  LogToConsole("`4RunThread failed: " .. tostring(threadErr))
else
  LogToConsole("`2Loader: script queued to background thread.")
>>>>>>> Stashed changes
end

-- Check if the file is compiled bytecode (which cannot be run by RunThread)
if cleaned:sub(1, 4) == "\27Lua" then
  LogToConsole("`4Error: The decrypted file is Lua bytecode (\\27Lua). RunThread only runs plain text.")
  return
end

-- Inject diagnostics to see if the script actually starts
local diagnostic_start = 'LogToConsole("`2[ShiftProxy] Thread successfully started and is executing.")\n'
local diagnostic_end = '\nLogToConsole("`2[ShiftProxy] Script reached the end of the file.")\n'

-- Combine them safely
local final_source = diagnostic_start .. cleaned .. diagnostic_end

local queued, threadErr = RunThread(final_source, "Decrypted Script")

if not queued then
  LogToConsole("`4RunThread failed: " .. tostring(threadErr))
else
  LogToConsole("`2Loader: Script queued to background thread.")
end