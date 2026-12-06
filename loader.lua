local URL       = "https://raw.githubusercontent.com/dodgedgit/Shift-Proxy/main/ShiftProxy_CGT-1.enc"
local KEY_HEX   = "0298a28efa918e28dff36fa31f09e286a23c7cf0b84dfc268c61acdd5a341c6b"
local NONCE_HEX = "e24ab1747de7eeba5d48e97c"
local MAX_SOURCE_BYTES = 1024 * 1024

-- (ChaCha20 functions unchanged – paste your existing rotl32, qr, CONST, u32le, le32, block, chacha20_xor, fromHex here)

local key, nonce = fromHex(KEY_HEX), fromHex(NONCE_HEX)
if #key ~= 32 or #nonce ~= 12 then
    LogToConsole("`4KEY_HEX must be 64 hex chars and NONCE_HEX must be 24 hex chars")
    return
end

local r = MakeRequest(URL, "GET")
if not r or r.error or r.status ~= 200 then
    LogToConsole("`4Download failed: " .. tostring(r and r.status) .. " / " .. tostring(r and r.errorMessage))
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

-- Remove NUL bytes that RunThread rejects
local cleaned = plain:gsub("%z", "")

if #cleaned == 0 then
    LogToConsole("`4Script was empty after NUL removal.")
    return
end

if #cleaned > MAX_SOURCE_BYTES then
    LogToConsole("`4Cleaned script too large: " .. tostring(#cleaned) .. " bytes")
    return
end

local queued, threadErr = RunThread(cleaned, "Decrypted Script")
if not queued then
    LogToConsole("`4RunThread failed: " .. tostring(threadErr))
    LogToConsole("`4Cleaned size: " .. tostring(#cleaned) .. " bytes (original: " .. tostring(#plain) .. ")")
end