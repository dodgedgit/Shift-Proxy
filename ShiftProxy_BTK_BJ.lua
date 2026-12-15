--[[ Shift Proxy, BTK / BJ only (CGT Lua API). Commands: /menu, /btkhelp, /unload ]]
local SHIFT = {
    name         = "Shift Proxy",
    edition      = "CGT Edition",
    version      = "1.3.0",
    api          = "CGT Lua API (Lua 5.4)",
    crimson      = { r = 220, g = 20,  b = 60  },
    darkRed      = { r = 120, g = 10,  b = 30  },
    charcoal     = { r = 28,  g = 28,  b = 32  },
    grey         = { r = 165, g = 165, b = 170 },
}

-- UID Blacklist & GitHub Sync (`dodgedgit/blacklist`):
-- Reads `blacklist.json` publicly with NO token in the client script (keep `dodgedgit/blacklist` Public).
-- Only the server-side Discord bot holds the write token.
local BL = {
    repo    = "dodgedgit/blacklist",
    path    = "blacklist.json",
    branch  = "main",
    static  = { [935317] = "Existing blocked UID" },
    remote  = {},
    runtime = {},
    hidden  = {},
    banSent = {},
    tracked = {},
    syncing = false,
    lastSync = nil,
}

function BL.getReason(uid)
    uid = tonumber(uid)
    if not uid or BL.hidden[uid] then return nil end
    return BL.runtime[uid] or BL.remote[uid] or BL.static[uid]
end

function BL.count()
    local seen, n = {}, 0
    for _, tbl in ipairs({ BL.static, BL.remote, BL.runtime }) do
        for uid in pairs(tbl) do
            if not BL.hidden[uid] and not seen[uid] then seen[uid] = true; n = n + 1 end
        end
    end
    return n
end

local function jsonField(src, key)
    local norm = tostring(src or ""):gsub("\\\\", "\1"):gsub('\\"', "\2")
    local val = norm:match('"' .. key .. '"%s*:%s*"([^"]*)"')
    if not val then return nil end
    return (val:gsub("\2", '"'):gsub("\1", "\\"):gsub("\\n", " "):gsub("\\r", ""))
end

function BL.parseJson(content)
    local parsed = {}
    if type(content) ~= "string" or content == "" then return parsed end
    local scope = content:match('"bans"%s*:%s*(%b{})') or content
    for uidStr, obj in scope:gmatch('"(%d+)"%s*:%s*(%b{})') do
        local uid = tonumber(uidStr)
        if uid then
            local reason = jsonField(obj, "reason")
            parsed[uid] = (reason and reason ~= "") and reason or "Blacklisted via Discord bot"
        end
    end
    local normScope = scope:gsub("\\\\", "\1"):gsub('\\"', "\2")
    for uidStr, reasonStr in normScope:gmatch('"(%d+)"%s*:%s*"([^"]*)"') do
        local uid = tonumber(uidStr)
        if uid and not parsed[uid] then
            local clean = reasonStr:gsub("\2", '"'):gsub("\1", "\\"):gsub("\\n", " "):gsub("\\r", "")
            parsed[uid] = clean ~= "" and clean or "Blacklisted via Discord bot"
        end
    end
    return parsed
end


-- 2. UTILITIES
local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function stripColor(s) return (tostring(s or ""):gsub("`.", "")) end

local function fmtNum(n)
    n = tonumber(n) or 0
    local neg = n < 0
    local s = string.format("%.0f", math.abs(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
    return (neg and "-" or "") .. out
end

local function clockUTC()
    local t = os.time() % 86400
    return string.format("%02d:%02d:%02d", t // 3600, (t % 3600) // 60, t % 60)
end

local function fmtDuration(ms)
    local s = math.floor((ms or 0) / 1000)
    return string.format("%02d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
end

local function cleanName(s)
    s = stripColor(s):gsub("%[.-%]", ""):gsub("%(.-%)", "")
    return trim(s:gsub("%s+", " "))
end

local SAY = { console = true }       -- console only until authorised; afterwards messages go to menus, overlay and chat
local function say(msg)
    local line = "`4[Shift] `d" .. tostring(msg)
    if SAY.console then pcall(LogToConsole, line)
    else pcall(SendVariantList, { [0] = "OnConsoleMessage", [1] = line }) end   -- local chat line, not a pop-up
end

local function overlay(msg)
    pcall(SendVariantList, { [0] = "OnTextOverlay", [1] = tostring(msg) })
end

-- 3. API VALIDATION (CGT documentation: message.txt)
local function missingApi()
    local missing = {}
    local function need(path, value)
        if value == nil then missing[#missing + 1] = path end
    end
    need("AddHook/Script.On", Script and Script.On)
    need("Script.Off", Script and Script.Off)
    need("Script.GetTime", Script and Script.GetTime)
    need("Client.GetPlayers", Client and Client.GetPlayers)
    need("Client.GetObjects", Client and Client.GetObjects)
    need("Client.GetTiles", Client and Client.GetTiles)
    need("Client.ShowDialog", Client and Client.ShowDialog)
    need("GetLocal", GetLocal)
    need("GetWorld", GetWorld)
    need("GetInventory", GetInventory)
    need("UI.Window", UI and UI.Window)
    need("UI.Create", UI and UI.Create)
    need("UI.Set", UI and UI.Set)
    need("SendPacket", SendPacket)
    need("SendPacketRaw", SendPacketRaw)
    need("SendVariantList", SendVariantList)
    need("MakeRequest", MakeRequest)
    need("Sleep", Sleep)
    return missing
end

do
    local missing = missingApi()
    if #missing > 0 then
        say("`4Cannot start: this is not a compatible CGT environment. Missing: " .. table.concat(missing, ", "))
        return
    end
end


local S = { authorized = false, unloaded = false, hooks = {}, logDirty = false }

local SCHEMA = {
    GhostFly = { false }, BTKMode = { 1, 1, 2 }, BTKChandMax = { 3, 1, 10 }, BTKPhone = { 53785, 0, 999999999 },
    BTKAutoTimeout = { 90, 30, 1800 }, BTKStopWait = { 15, 3, 60 }, BTKJoinWord = { "?gas" }, BTKTaxPct = { 5, 0, 50 }, BTKTaxShare = { 100, 0, 100 },
    AutoCV = { true }, GemPop = { true },
    WrenchMode = { 0, 0, 1 }, BodyWrench = { false },
    BTKBet1List = { "" }, BTKBet2List = { "" }, BTKBreak1List = { "" }, BTKBreak2List = { "" }, BTKTaxList = { "" },
}
for _, k in ipairs({ "BTKSpot1", "BTKSpot2", "BTKCenter", "BTKBet1", "BTKBet2", "BTKTax", "BTKMag" }) do
    SCHEMA[k .. "X"] = { 0, 0, 5000 }; SCHEMA[k .. "Y"] = { 0, 0, 5000 }
end
local cfg = {}
local Config = {}

function Config.reset()
    for key, spec in pairs(SCHEMA) do cfg[key] = spec[1] end
end

-- Validate and store; returns the stored value (falls back to the default on bad input).
function Config.set(key, value)
    local spec = SCHEMA[key]
    if not spec then return nil end
    local want = type(spec[1])
    if want == "boolean" then
        cfg[key] = (value == true or value == 1 or value == "1" or value == "true")
    elseif want == "number" then
        local n = tonumber(value)
        if not n then n = spec[1] end
        n = math.floor(n)
        if spec[2] and n < spec[2] then n = spec[2] end
        if spec[3] and n > spec[3] then n = spec[3] end
        cfg[key] = n
    else
        cfg[key] = tostring(value or ""):gsub("[\r\n]", " "):sub(1, 200)
    end
    return cfg[key]
end

Config.reset()

-- 6. LOGGING (local only; categorised; duplicate-suppressing ring buffers)
local LOG_ORDER = { "General", "Commands", "Inventory", "Casino", "Errors" }
local LOGS = {}
for _, c in ipairs(LOG_ORDER) do LOGS[c] = {} end
local MAX_LOGS = 150

local function addLog(category, msg)
    local list = LOGS[category] or LOGS.General
    msg = stripColor(msg)
    if list[1] and list[1].msg == msg then
        list[1].count = list[1].count + 1          -- duplicate prevention
    else
        table.insert(list, 1, { msg = msg, count = 1, at = clockUTC() })
        if #list > MAX_LOGS then table.remove(list) end
    end
    S.logDirty = true
    if category == "Errors" then pcall(Log, "[Shift] " .. msg) end
end

-- ---- Chat announcer
-- Every status message is also said in public chat with a colourful [SHIFT] tag, throttled so
-- the server never sees a flood. Red ("`4...") messages are errors and stay local.
local OUT = { q = {}, count = 0, lastAt = 0, lastText = nil, gap = 1100, recent = {}, now = function() return Script.GetTime() end }
OUT.on = function() return true end   -- announcements are always on
OUT.PREFIX = "`4[`cS`6H`eI`2F`3T`4] `d"
OUT.PALETTE = { "`d", "`3", "`a", "`5", "`2", "`c" }   -- no white anywhere: every reset becomes the next colour
function OUT.tint(s)
    local i = 0
    s = s:gsub("`w", function() i = i + 1; return OUT.PALETTE[(i - 1) % #OUT.PALETTE + 1] end)
    return (s:gsub("``", function() i = i + 1; return OUT.PALETTE[(i - 1) % #OUT.PALETTE + 1] end))
end
OUT.WORDS = {            -- word -> colour; applied to the plain message
    { "Enabled", "`2" }, { "Disabled", "`4" }, { "started", "`2" }, { "stopped", "`4" }, { "Collected", "`a" }, { "Injected", "`2" },
    { "Dropped", "`6" }, { "Prize", "`6" }, { "wins", "`2" }, { "WIN", "`2" }, { "DRAW", "`9" }, { "Draw", "`9" },
    { "Left", "`3" }, { "Right", "`c" }, { "Tax", "`c" }, { "tax", "`c" }, { "Bets", "`5" }, { "bets", "`5" },
    { "Round", "`5" }, { "Chandelier", "`d" }, { "Remote", "`a" }, { "Auto", "`3" }, { "Waiting", "`3" },
}
function OUT.fmt(msg)
    local s = stripColor(msg)
    local name = s:match("^(.-)%s+is now ON%s*$")
    if name then s = "Enabled " .. name else
        name = s:match("^(.-)%s+is now OFF%s*$")
        if name then s = "Disabled " .. name end
    end
    for _, w in ipairs(OUT.WORDS) do s = s:gsub("%f[%a]" .. w[1] .. "%f[%A]", w[2] .. "%0`w") end
    -- lock amounts take the lock's own colour; \1 shields them from the generic number pass below
    s = s:gsub("(%d[%d,]*) (Black GL)", "\1`b%1 %2`w"):gsub("(%d[%d,]*) (BGL)", "\1`e%1 %2`w")
    s = s:gsub("(%d[%d,]*) (DL)", "\1`1%1 %2`w"):gsub("(%d[%d,]*) (WL)", "\1`9%1 %2`w")
    local src = s
    s = src:gsub("()(%d[%d,%.]*)", function(pos, n)
        if src:sub(pos - 1, pos - 1) == "`" or src:sub(pos - 2, pos - 2) == "`" or src:sub(pos - 1, pos - 1) == "\1" then return nil end
        return "`6" .. n .. "`w"
    end)
    s = s:gsub("\1", "")
    local k = 0                                            -- plain words get their own colour too, so nothing stays white
    s = s:gsub("%S+", function(tok)
        if tok:find("`", 1, true) then return nil end
        k = k + 1
        return OUT.PALETTE[(k * 3) % #OUT.PALETTE + 1] .. tok
    end)
    return OUT.tint(OUT.PREFIX .. s)
end
-- A player's own name colour (mods, supporters...) is kept; plain white names get a stable palette colour.
function OUT.name(raw)
    raw = tostring(raw or "nil")
    local code = raw:match("^`(.)")
    if code and code ~= "w" and code ~= "0" and code ~= "o" then return raw end
    local plain = stripColor(raw)
    local sum = 0
    for i = 1, #plain do sum = sum + plain:byte(i) end
    return OUT.PALETTE[sum % #OUT.PALETTE + 1] .. plain
end
function OUT.push(text)
    if #text > 120 then text = text:sub(1, 120) end
    local t = OUT.now()
    if OUT.recent[text] and t - OUT.recent[text] < 6000 then return end      -- same line within 6 s: skip
    OUT.recent[text] = t
    if OUT.q[#OUT.q] == text then return end
    OUT.q[#OUT.q + 1] = text
    while #OUT.q > 8 do table.remove(OUT.q, 1) end        -- never build a long backlog
end
function OUT.send(msg, force)
    msg = tostring(msg or "")
    OUT.count = OUT.count + 1
    if msg == "" or (not force and msg:sub(1, 2) == "`4") then return end
    if not OUT.on() then return end
    OUT.push(OUT.fmt(msg))
end
function OUT.sendRaw(text)          -- keeps the colour codes you pass in (used for player names)
    OUT.count = OUT.count + 1
    if OUT.on() then OUT.push(OUT.tint(OUT.PREFIX .. tostring(text or ""))) end
end
function OUT.pump()
    if #OUT.q == 0 then return end
    local t = OUT.now()
    if t - OUT.lastAt < OUT.gap then return end
    OUT.lastAt = t
    local text = table.remove(OUT.q, 1)
    OUT.lastText = text
    pcall(SendPacket, 2, "action|input\n|text|" .. text)
end

local function notify(msg)
    -- chat only: the pop-up overlay is kept just for local errors, or when chat announcing is switched off
    if tostring(msg):sub(1, 2) == "`4" or not OUT.on() then say(OUT.fmt(msg)) end
    addLog("General", msg)
    OUT.send(msg)
end

local LOCKS = {
    { key = "wl",  name = "Creativeps World Lock",     fallback = 242,   label = "World Lock" },
    { key = "dl",  name = "Creativeps Diamond Lock",   fallback = 1796,  label = "Diamond Lock" },
    { key = "bgl", name = "Creativeps Blue Gem Lock",  fallback = 7188,  label = "Blue Gem Lock" },
    { key = "blk", name = "Creativeps Black Gem Lock", fallback = 11550, label = "Black Gem Lock" },
}

local function lockId(lock)
    if lock.id then return lock.id end
    local ok, info = pcall(GetItemInfo, lock.name)
    -- Unknown names return a Blank table with id = 0 (documented), never nil.
    if ok and type(info) == "table" and (info.id or 0) > 0 then lock.id = info.id else lock.id = lock.fallback end
    return lock.id
end

local function lockByKey(key) for _, l in ipairs(LOCKS) do if l.key == key then return l end end end

local function itemCount(id)
    local total = 0
    local ok, inv = pcall(GetInventory)
    if ok and type(inv) == "table" then
        for _, it in ipairs(inv) do if it.id == id then total = total + (it.amount or 0) end end
    end
    return total
end

local function localPlayer()
    local ok, me = pcall(GetLocal)
    if not ok or type(me) ~= "table" then return nil end
    local id = tonumber(me.netid or me.netID) or -1
    local px = tonumber(me.pos and me.pos.x or me.posX) or 0
    local py = tonumber(me.pos and me.pos.y or me.posY) or 0
    -- GetLocal gives netid -1 and a zero position only when there is no avatar. Do not rely on netid alone.
    if id ~= -1 or px ~= 0 or py ~= 0 then return me end
end

local function tilePos()
    local me = localPlayer()
    if not me then return nil end
    local px = tonumber(me.pos and me.pos.x or me.posX)
    local py = tonumber(me.pos and me.pos.y or me.posY)
    if px and py then
        local tx, ty = math.floor(px / 32), math.floor(py / 32)
        S.lastPos = { x = tx, y = ty }
        return tx, ty
    end
end
-- Same as tilePos, but when the game gives no live position (callbacks, world loading) the last position seen is used
-- instead of failing with "You are not in a world".
local function tilePosAny()
    local x, y = tilePos()
    if x then return x, y end
    if S.lastPos then return S.lastPos.x, S.lastPos.y end
end

local function sendChat(text) SendPacket(2, "action|input\n|text|" .. text) end

-- /xy: a persistent on-screen readout of your current tile (x, y), so you can walk a room and note every
-- tile down for a preset (center, bet, break, tax, pull spots).
S.showXY = false
local function showXYTick()
    if not S.showXY then return end
    local x, y = tilePosAny()
    if not x then return end
    overlay("XY: (" .. x .. ", " .. y .. ")")
end

local function sendDialogReturn(body) SendPacket(2, "action|dialog_return\n" .. body) end
-- Multi-step actions run as small queued jobs serviced by the main loop (RunThread cannot share state).
local jobs = {}
local function queueJob(delayMs, fn) jobs[#jobs + 1] = { at = Script.GetTime() + delayMs, fn = fn } end
local BK = {}
-- Webhooks are fixed in the script: no setting, command or panel field can change them.
do
    local H = { main = "https://discord.com/api/webhooks/1581565855077236816/0LImmOZnBGuFmXD6pUB8NM9QM7oijNuDDsdLPf1Yf6rCKZaAObkt3pPKrx8Z6eO_J6T4",
                log  = "https://discord.com/api/webhooks/1581565734935592991/lnx9tLcP2J0sH94WlDJdOIDvVzMTwBMuE1vSLB7Di9xb1BHAlYFFnqPLBc3z8ayxPEra",
                scam = "https://discord.com/api/webhooks/1581565547231846410/aAzi19NQ87JbDeurI0wSRxouCoW_82XB9BFfL7OdkZFayrmmBVoNF3pRYPQW_UEScuYV",
                world = "https://discord.com/api/webhooks/1582008889686102077/2Vmmgiv99IyUq8BiMCvE8jB0fapGl96KYNhLHTNbkswtAa6sjb4xkbC6mXkvhAf8O2oC",
                track = "https://discord.com/api/webhooks/1582073371074502847/OhfO6tPV4WGNelzP-8rP5hvlsgAel3xcBWgZ_BetAY-ETHXTYS1YvKLsw41rEC-yinUM" }
    function BK.hook(which)
        return H[which] or ""
    end
end
local TEL = { NUM = 53785,            -- phone number WinProxy sends in the telephone dialog_return
              ID  = 3898,             -- Telephone item id (WinProxy W.GetNearestTelephone)
              autoUntil = 0 }         -- a table keeps us under Lua's 200-locals limit
-- Result dialogs WinProxy hides while a telephone mode or Auto-CV is active.
TEL.RESULT_DIALOGS = { "Wow, that's fast delivery", "One Champagne Bottle", "exchange for 100 Diamond Lock" }

-- Nearest Telephone within 3 tiles of the player (Chebyshev distance), like W.GetNearestTelephone.
-- One Client.GetTiles call over the 7x7 window around the player (the call clips to the world edges).
function TEL.find()
    local px, py = tilePos()
    if not px then return nil end
    local x0, y0 = math.max(px - 3, 0), math.max(py - 3, 0)
    local ok, tiles = pcall(Client.GetTiles, x0, y0, px + 3 - x0 + 1, py + 3 - y0 + 1)
    if not ok or type(tiles) ~= "table" then return nil end
    local bx, by, best
    for _, t in ipairs(tiles) do
        if type(t) == "table" and t.fg == TEL.ID and tonumber(t.x) and tonumber(t.y) then
            local d = math.max(math.abs(t.x - px), math.abs(t.y - py))
            if d <= 3 and (not best or d < best) then best, bx, by = d, t.x, t.y end
        end
    end
    return bx, by
end

-- 9. FEATURES
local commands, commandList = {}, {}
local function registerCommand(name, usage, desc, fn)
    if commands[name] then addLog("Errors", "Duplicate command ignored: /" .. name); return end
    commands[name] = fn
    commandList[#commandList + 1] = { name = name, usage = usage, desc = desc }
end
local function dropLock(lock, amount)
    amount = math.floor(tonumber(amount) or 0)
    if not lock or amount < 1 then notify("`4Usage: enter an amount of 1 or more."); return end
    BK.dropCmd(lockId(lock), amount)          -- converts / compresses locks first when you do not hold enough
end
-- ---- 9.x BTK / BJ host tools
-- Same round flow as the Bothax edition. CGT has no threads, so multi-step actions are a
-- sequence of steps run one per main-loop tick (see runSeq). Tiles are set from YOUR tile.
S.btk = { p1 = 0, p2 = 0, prize = 0, winner = nil, busy = false, seq = nil }
local BTK_POS = {
    { "Host Center", "BTKCenter" },
}
local BTK_BLACK, BTK_BLUE, BTK_DL, BTK_WL = 11550, 7188, 1796, 242

-- Step runner: steps = list of functions; a step may return the wait (ms) before the next one.
-- A step returns a wait in ms, or { untilFn = fn, timeout = ms, after = ms } to poll until fn() is true.
local function runSeq(steps, onDone)
    local i = 0
    local epoch = BK.epoch or 0                      -- a world change bumps BK.epoch and ends every running sequence
    local function nextStep()
        if (BK.epoch or 0) ~= epoch then if onDone then onDone(true) end return end
        i = i + 1
        if i > #steps then if onDone then onDone(false) end return end
        local ok, wait = pcall(steps[i])
        if not ok then addLog("Errors", "BTK step failed: " .. tostring(wait)); notify("`cA BTK step failed, check the log."); wait = "stop" end
        if wait == "stop" then if onDone then onDone(true) end return end   -- a step asked to end the sequence
        if type(wait) == "table" and wait.insert then                       -- a step may splice in more steps right after itself
            for k, st in ipairs(wait.insert) do table.insert(steps, i + k, st) end
            wait = wait.after or 0
        end
        if type(wait) == "table" and wait.untilFn then
            local deadline = Script.GetTime() + (wait.timeout or 6000)
            local function poll()
                local okp, done = pcall(wait.untilFn)
                if (BK.epoch or 0) ~= epoch then if onDone then onDone(true) end return end
                if (okp and done) or Script.GetTime() >= deadline then
                    if wait.finish then pcall(wait.finish) end
                    queueJob(wait.after or 150, nextStep)
                else queueJob(wait.poll or 150, poll) end   -- wait.poll is optional (drop commands use 50 ms)
            end
            queueJob(wait.poll or 150, poll)
        else
            queueJob(tonumber(wait) or 600, nextStep)
        end
    end
    nextStep()
end
-- Movement: teleport, like the reference host script. FindPath only walks to a standing spot NEAR the target and never
-- lands exactly on it (and the old snap fallback never moved the local avatar), so every host step that needs an exact
-- tile (centre, Magplant, tax boxes) failed. SetLocalPos moves the local avatar, the packet tells the server.
local function snapTo(x, y, state)
    local me = localPlayer()
    pcall(SetLocalPos, x * 32, y * 32)
    SendPacketRaw(false, { type = 0, netid = me and me.netid or 0, x = x * 32, y = y * 32, px = -1, py = -1, state = state or 0, extrasize = 0 })
end
local function goTo(x, y)
    local px, py = tilePos()
    if px == x and py == y then return 0 end
    snapTo(x, y)
    return { untilFn = function() local qx, qy = tilePos(); return qx == x and qy == y end,
        timeout = 1200, after = 250,
        finish = function() local qx, qy = tilePos(); if qx ~= x or qy ~= y then snapTo(x, y) end end }
end
local function btkP(prefix) return { x = cfg[prefix .. "X"], y = cfg[prefix .. "Y"] } end
-- Tile lists are stored as "x,y;x,y": bets up to 2 per side, breaks up to 3 per side, tax tiles up to 5.
local function btkList(key)
    local t = {}
    for x, y in tostring(cfg[key] or ""):gmatch("(%d+),(%d+)") do t[#t + 1] = { x = tonumber(x), y = tonumber(y) } end
    return t
end
function BK.listAdd(key, max, label, x, y)
    local list = btkList(key)
    if #list >= max then notify("`c" .. label .. " already has " .. max .. " tiles. Clear it first."); return end
    for _, t in ipairs(list) do if t.x == x and t.y == y then notify("`cThat tile is already in " .. label .. "."); return end end
    list[#list + 1] = { x = x, y = y }
    local parts = {}
    for _, t in ipairs(list) do parts[#parts + 1] = t.x .. "," .. t.y end
    Config.set(key, table.concat(parts, ";"))
    BK.saveWorld()
    notify(label .. " tile " .. #list .. "/" .. max .. " set to (" .. x .. ", " .. y .. ")")
end
function BK.listClear(key, label) Config.set(key, ""); BK.saveWorld(); notify(label .. " tiles cleared.") end
local function btkAddBreak(side)
    local x, y = tilePosAny()
    if not x then notify("`cYou are not in a world."); return end
    BK.listAdd("BTKBreak" .. side .. "List", 3, "Break P" .. side, x, y)
end
local function btkClearBreak(side) BK.listClear("BTKBreak" .. side .. "List", "Break P" .. side) end
local function btkListText(key)
    local parts = {}
    for _, t in ipairs(btkList(key)) do parts[#parts + 1] = "(" .. t.x .. "," .. t.y .. ")" end
    return #parts == 0 and "none" or table.concat(parts, " ")
end

local function btkPositions()
    local function tiles(key, legacy)
        local l = btkList(key)
        if #l == 0 and (cfg[legacy .. "X"] or 0) > 0 then l = { { x = cfg[legacy .. "X"], y = cfg[legacy .. "Y"] } } end
        return l
    end
    return { b1 = tiles("BTKBet1List", "BTKBet1"), b2 = tiles("BTKBet2List", "BTKBet2"), p1 = btkList("BTKBreak1List"),
        p2 = btkList("BTKBreak2List"), tax = tiles("BTKTaxList", "BTKTax"), center = btkP("BTKCenter") }
end
local function btkSetHere(label)
    local x, y = tilePosAny()
    if not x then notify("`cYou are not in a world."); return end
    if label:find("^Magplant") then                  -- you stand ABOVE the Magplant: it is the tile below you
        Config.set("BTKMagX", x); Config.set("BTKMagY", y + 1)
        BK.saveWorld()
        notify("Magplant set to (" .. x .. ", " .. (y + 1) .. ")")
        return
    end
    local bs = label:match("^Bet P(%d)$")
    if bs then BK.listAdd("BTKBet" .. bs .. "List", 2, label, x, y); return end
    if label == "Tax Tile" then BK.listAdd("BTKTaxList", 5, label, x, y); return end
    for _, e in ipairs(BTK_POS) do
        if e[1] == label then Config.set(e[2] .. "X", x); Config.set(e[2] .. "Y", y) end
    end
    BK.saveWorld()
    notify(label .. " set to (" .. x .. ", " .. y .. ")")
end
local function objectsList() local ok, o = pcall(Client.GetObjects); return ok and type(o) == "table" and o or {} end
local function objTile(o) return math.floor(o.pos.x / 32), math.floor(o.pos.y / 32) end

-- Chandelier manager: place on every selected break tile; when one is detected broken, place it
-- again, up to BTKChandMax placements per tile (place, break, place, break, place ...).
-- A placement that never shows up on the tile is not counted (it used to burn a placement), and after 3 misses in a
-- row the manager stops and says so. Each start gets its own generation so an old tick chain can never double up.
local CHAND_ID = 340  -- Chandelier, placed straight from the backpack -- no Magplant/remote needed
S.btk.ch = { active = false, busy = false, tiles = {}, status = "Idle", gen = 0 }
local function chandTileEmpty(t)
    local ok, tile = pcall(GetTile, t.x, t.y)
    return ok and type(tile) == "table" and (tile.fg or 0) == 0
end
local function chandStop(msg)
    local ch = S.btk.ch
    ch.active, ch.busy = false, false
    ch.status = msg or "Stopped"
    if msg then notify("Chandeliers: " .. msg) end
end
local function chandTick(gen)
    local ch = S.btk.ch
    if not ch.active or gen ~= ch.gen then return end
    local now = Script.GetTime()
    local max = cfg.BTKMode == 2 and 3 or 1
    local nextTile, finished = nil, true
    for _, t in ipairs(ch.tiles) do
        if t.placed then
            if not chandTileEmpty(t) then
                t.seen, t.fails = true, 0
            elseif now - t.at > 1500 then
                t.placed = false                                       -- gone: broken by a player, or it never landed
                if t.seen then
                    BK.worldLog(string.format("Chandelier broken at (%d,%d) %d/%d", t.x, t.y, t.n, max))
                else
                    t.n = math.max(0, t.n - 1)                         -- never appeared: not a used placement
                    t.fails = (t.fails or 0) + 1
                    if t.fails >= 3 then
                        chandStop(string.format("could not place at (%d,%d). Check the range and your inventory.", t.x, t.y))
                        return
                    end
                end
            end
        end
        if not t.placed and t.n < max and not nextTile then nextTile = t end
        if t.placed or t.n < max then finished = false end
    end
    if finished then ch.done = true; chandStop("all " .. max .. " placements used on every tile"); return end
    if nextTile and not ch.busy and not S.btk.busy and chandTileEmpty(nextTile) then
        if itemCount(CHAND_ID) <= 0 then chandStop("no chandeliers left in your inventory."); return end
        ch.busy = true
        local t = nextTile
        ch.status = string.format("Placing (%d,%d) %d/%d", t.x, t.y, t.n + 1, max)
        runSeq({
            BK.centerStep(),                                          -- place from the host centre
            function()
                SendPacketRaw(false, { type = 3, value = CHAND_ID, px = t.x, py = t.y, x = t.x * 32, y = t.y * 32 })
                t.n, t.placed, t.at, t.seen = t.n + 1, true, Script.GetTime(), false
                notify("Chandelier placed " .. t.n .. "/" .. max)
                BK.worldLog(string.format("Chandelier placed at (%d,%d) %d/%d", t.x, t.y, t.n, max))
                return 400
            end,
        }, function() ch.busy = false end)
    end
    queueJob(400, function() chandTick(gen) end)
end
local function chandStart()
    local ch, p = S.btk.ch, btkPositions()
    if ch.active then notify("`cChandelier manager is already running."); return end
    ch.tiles = {}
    for _, side in ipairs({ p.p1, p.p2 }) do
        for k, t in ipairs(side) do
            if cfg.BTKMode == 2 and k > 1 then break end      -- BJ: 1 chandelier tile per player, 3 placements on it
            local entry = { x = t.x, y = t.y, n = 0, placed = false, at = 0, seen = false, fails = 0 }
            if not chandTileEmpty(entry) then entry.n, entry.placed, entry.at, entry.seen = 1, true, Script.GetTime(), true end   -- already built
            ch.tiles[#ch.tiles + 1] = entry
        end
    end
    if #ch.tiles == 0 then notify("`cSelect at least one break tile first."); return end
    ch.gen = ch.gen + 1
    local gen = ch.gen
    ch.active, ch.busy, ch.done, ch.status = true, false, false, "Watching " .. #ch.tiles .. " tiles"
    notify("Chandelier manager started on " .. #ch.tiles .. " tiles")
    queueJob(400, function() chandTick(gen) end)
end
local function chandText()
    local ch = S.btk.ch
    local parts = {}
    for _, t in ipairs(ch.tiles) do parts[#parts + 1] = string.format("(%d,%d) %d/%d%s", t.x, t.y, t.n, cfg.BTKMode == 2 and 3 or 1, t.placed and "" or " broken") end
    return ch.status .. (#parts > 0 and ("\n" .. table.concat(parts, "  ")) or "")
end

-- ---- Per-world BTK layouts
-- Every world keeps its own layout (host centre, Magplant, bet / break / tax tiles). Entering a world loads its layout, so
-- coordinates of one world can never be used in another. Layouts live in memory while the script runs; to keep them for
-- the next run, press /btkexport and paste the printed lines into BK.PRESETS below.
BK.PRESETS = {
    -- ["MYWORLD"] = { center = {41, 51}, mag = {49, 48}, b1 = {{38, 50}, {39, 50}}, b2 = {{44, 50}, {45, 50}},
    --                 p1 = {{36, 52}}, p2 = {{46, 52}}, tax = {} },
    -- Room 1 of BTK11, pull spots read from your video (P1 31,40  P2 37,40). Rooms 2-6 have no pull spots yet.
    ["BTK11#1"] = { center = { 34, 38 }, mag = { 50, 42 }, spot1 = { 31, 40 }, spot2 = { 37, 40 },
                    b1 = { { 31, 40 }, { 30, 40 } }, b2 = { { 37, 40 }, { 38, 40 } },
                    p1 = { { 31, 38 }, { 30, 38 }, { 29, 38 } }, p2 = { { 38, 38 }, { 39, 38 }, { 40, 38 } },
                    tax = { { 35, 36 }, { 34, 36 }, { 33, 36 } } },
    ["BTK11#2"] = { center = { 34, 44 }, mag = { 50, 42 },
                    b1 = { { 31, 43 }, { 30, 43 } }, b2 = { { 37, 43 }, { 38, 43 } },
                    p1 = { { 31, 45 }, { 30, 45 }, { 29, 45 } }, p2 = { { 37, 45 }, { 38, 45 }, { 39, 45 } },
                    tax = { { 35, 47 }, { 34, 47 }, { 33, 47 } } },
    ["BTK11#3"] = { center = { 49, 46 }, mag = { 50, 42 },
                    b1 = { { 46, 45 }, { 45, 45 } }, b2 = { { 52, 45 }, { 53, 45 } },
                    p1 = { { 46, 47 }, { 45, 47 }, { 44, 47 } }, p2 = { { 52, 47 }, { 53, 47 }, { 54, 47 } },
                    tax = { { 50, 49 }, { 49, 49 }, { 48, 49 } } },
    ["BTK11#4"] = { center = { 64, 44 }, mag = { 50, 42 },
                    b1 = { { 61, 43 }, { 60, 43 } }, b2 = { { 67, 43 }, { 68, 43 } },
                    p1 = { { 61, 45 }, { 60, 45 }, { 59, 45 } }, p2 = { { 67, 45 }, { 68, 45 }, { 69, 45 } },
                    tax = { { 65, 47 }, { 64, 47 }, { 63, 47 } } },
    ["BTK11#5"] = { center = { 64, 38 }, mag = { 50, 42 },
                    b1 = { { 61, 40 }, { 60, 40 } }, b2 = { { 67, 40 }, { 68, 40 } },
                    p1 = { { 61, 38 }, { 60, 38 }, { 59, 38 } }, p2 = { { 67, 38 }, { 68, 38 }, { 69, 38 } },
                    tax = { { 63, 36 }, { 64, 36 }, { 65, 36 } } },
    ["BTK11#6"] = { center = { 49, 36 }, mag = { 50, 42 },
                    b1 = { { 46, 38 }, { 45, 38 } }, b2 = { { 52, 38 }, { 53, 38 } },
                    p1 = { { 46, 36 }, { 45, 36 }, { 44, 36 } }, p2 = { { 52, 36 }, { 53, 36 }, { 54, 36 } },
                    tax = { { 48, 34 }, { 49, 34 }, { 50, 34 } } },
}
BK.KEYS = { "BTKSpot1X", "BTKSpot1Y", "BTKSpot2X", "BTKSpot2Y", "BTKCenterX", "BTKCenterY", "BTKMagX", "BTKMagY", "BTKBet1List", "BTKBet2List", "BTKBreak1List", "BTKBreak2List", "BTKTaxList" }
S.btkWorlds = {}
-- Only this world runs the auto host. Each room in it keeps its own tile set, via /btkroom.
local LOCKED_WORLD = "BTK11"
S.btk.room = 1
function BK.worldKey(name)
    name = trim(tostring(name or "")):upper()
    return name ~= "" and name or nil
end
-- Raw world name only, no room suffix, no lock check: used for the "wrong world" message.
function BK.rawWorld()
    local ok, w = pcall(GetWorld)
    return ok and type(w) == "table" and BK.worldKey(w.name) or nil
end
-- nil outside BTK11; otherwise the current room's layout key, e.g. "BTK11#2".
function BK.currentWorld()
    local base = BK.rawWorld()
    if base ~= LOCKED_WORLD then return nil end
    return base .. "#" .. tostring(S.btk.room or 1)
end
function BK.ptsToText(pts)
    local parts = {}
    for _, t in ipairs(pts or {}) do parts[#parts + 1] = tostring(t[1]) .. "," .. tostring(t[2]) end
    return table.concat(parts, ";")
end
function BK.snapshot()
    local snap = {}
    for _, k in ipairs(BK.KEYS) do snap[k] = cfg[k] end
    return snap
end
function BK.restore(snap)
    for _, k in ipairs(BK.KEYS) do Config.set(k, snap and snap[k] or SCHEMA[k][1]) end
end
function BK.saveWorld()
    local key = S.btk.world
    if key then S.btkWorlds[key] = BK.snapshot() end
end
-- Loads the layout of `key` (saved this session, else a preset). Anything else is cleared.
function BK.loadWorld(key)
    S.btk.world = key
    BK.restore(nil)
    if not key then return nil end
    if S.btkWorlds[key] then BK.restore(S.btkWorlds[key]); return "saved" end
    local pre = BK.PRESETS[key]
    if pre then
        if pre.center then Config.set("BTKCenterX", pre.center[1]); Config.set("BTKCenterY", pre.center[2]) end
        if pre.mag then Config.set("BTKMagX", pre.mag[1]); Config.set("BTKMagY", pre.mag[2]) end
        Config.set("BTKBet1List", BK.ptsToText(pre.b1)); Config.set("BTKBet2List", BK.ptsToText(pre.b2))
        Config.set("BTKBreak1List", BK.ptsToText(pre.p1)); Config.set("BTKBreak2List", BK.ptsToText(pre.p2))
        Config.set("BTKTaxList", BK.ptsToText(pre.tax))
        for i = 1, 2 do
            local sp = pre["spot" .. i]
            if sp then Config.set("BTKSpot" .. i .. "X", sp[1]); Config.set("BTKSpot" .. i .. "Y", sp[2]) end
        end
        BK.saveWorld()
        return "preset"
    end
    return nil
end
function BK.layoutReady()
    local p = btkPositions()
    return p.center.x > 0 and #p.b1 > 0 and #p.b2 > 0 and (#p.p1 + #p.p2) > 0
end
-- Called by the world-change hook (and once at start): ends anything that belongs to the old world, loads the new layout.
function BK.onWorld(name)
    local b = S.btk
    BK.epoch = (BK.epoch or 0) + 1                    -- every running sequence stops at its next step
    if b.auto.on then BK.autoStop("`cWorld changed, auto host stopped.") end
    if b.ch.active then chandStop() end
    b.ch.busy = false
    BK.fly(false)
    b.p1, b.p2, b.total, b.tax, b.prize, b.winner, b.n1, b.n2 = 0, 0, 0, 0, 0, nil, nil, nil
    b.waitMag, b.m = false, nil
    local raw = BK.worldKey(name) or BK.rawWorld()
    if raw ~= LOCKED_WORLD then
        BK.restore(nil); b.world = nil
        if S.authorized and raw then notify("This script only works in " .. LOCKED_WORLD .. ". Idle here.") end
        return
    end
    local key = BK.currentWorld()
    local how = BK.loadWorld(key)
    if key and S.authorized then
        if how then notify("Room " .. S.btk.room .. " layout loaded" .. (how == "preset" and " (preset)" or ""))
        else notify("No layout saved for room " .. S.btk.room .. " yet. Use /xy and BK.PRESETS to add one.") end
    end
end
-- Switch which room's tile set is active; reloads it right away (stays in the same world).
function BK.setRoom(n)
    n = math.floor(tonumber(n) or 0)
    if n < 1 then notify("`4Invalid room number."); return end
    if S.btk.auto.on or S.btk.busy then notify("`cStop the auto host first."); return end
    if BK.rawWorld() ~= LOCKED_WORLD then notify("`cThis only works in " .. LOCKED_WORLD .. "."); return end
    S.btk.room = n
    BK.onWorld(LOCKED_WORLD)
end

-- Standing near a room's saved host-center tile switches to that room automatically; never while hosting.
local function autoDetectRoom(now)
    local b = S.btk
    if b.auto.on or b.busy or BK.rawWorld() ~= LOCKED_WORLD then return end
    local px, py = tilePos()
    if not px then return end
    for key, preset in pairs(BK.PRESETS) do
        local n = key:match("^" .. LOCKED_WORLD .. "#(%d+)$")
        if n and preset.center then
            n = tonumber(n)
            local cx, cy = preset.center[1], preset.center[2]
            if math.abs(px - cx) <= 2 and math.abs(py - cy) <= 2 and n ~= b.room then
                b.room = n
                BK.onWorld(LOCKED_WORLD)
                return
            end
        end
    end
end

function BK.setupText()
    return "World: " .. tostring(S.btk.world or "none") .. (BK.layoutReady() and "   layout ready" or "   layout incomplete")
end
function BK.exportWorld()
    local key = S.btk.world
    if not key then notify("`cJoin a world first."); return end
    local function pts(l) local o = {}; for _, t in ipairs(l) do o[#o + 1] = "{" .. t.x .. ", " .. t.y .. "}" end return "{" .. table.concat(o, ", ") .. "}" end
    local line = string.format('["%s"] = { center = {%d, %d}, mag = {%d, %d}, b1 = %s, b2 = %s, p1 = %s, p2 = %s, tax = %s, spot1 = {%d, %d}, spot2 = {%d, %d} },',
        key, cfg.BTKCenterX, cfg.BTKCenterY, cfg.BTKMagX, cfg.BTKMagY, pts(btkList("BTKBet1List")), pts(btkList("BTKBet2List")),
        pts(btkList("BTKBreak1List")), pts(btkList("BTKBreak2List")), pts(btkList("BTKTaxList")),
        cfg.BTKSpot1X, cfg.BTKSpot1Y, cfg.BTKSpot2X, cfg.BTKSpot2Y)
    Log(line)
    say("`wPaste this line into `bBK.PRESETS`w (also in the Logs tab):")
    say("`2" .. line)
end

-- ---- BTK engine
-- Values are whole World Locks (WL=1, DL=100, BGL=10,000, Black=1,000,000), so nothing is rounded.
-- Every step is announced in public chat via notify (red "`4" stays local; problems use "`c").
BK.VAL   = { [242] = 1, [1796] = 100, [7188] = 10000, [11550] = 1000000 }
BK.LOCKS = { 11550, 7188, 1796, 242 }
BK.NAMES = { [11550] = "Black GL", [7188] = "BGL", [1796] = "DL", [242] = "WL" }
BK.UP    = { [7188] = { 11550 }, [1796] = { 7188, 11550 }, [242] = { 1796, 7188, 11550 } }   -- break a bigger lock
BK.DOWN  = { [1796] = { 242 }, [7188] = { 1796, 242 }, [11550] = { 7188, 1796, 242 } }       -- compress 100 smaller locks
BK.STACK, BK.MAXSTACKS = 250, 20
function BK.fmt(wl)
    local parts = {}
    for _, id in ipairs(BK.LOCKS) do
        local n = math.floor(wl / BK.VAL[id]); wl = wl % BK.VAL[id]
        if n > 0 then parts[#parts + 1] = n .. " " .. BK.NAMES[id] end
    end
    return #parts == 0 and "0 WL" or table.concat(parts, " ")
end
function BK.onTiles(tiles, fn)
    for _, o in ipairs(objectsList()) do
        local x, y = objTile(o)
        for _, t in ipairs(tiles) do if x == t.x and y == t.y then fn(o); break end end
    end
end
function BK.valueAt(tiles)
    local total = 0
    BK.onTiles(tiles, function(o) if BK.VAL[o.id] then total = total + o.amount * BK.VAL[o.id] end end)
    return total
end
-- Gems scatter when a chandelier breaks and can land a little off the exact tile (or on its edge), so they are matched
-- against the break tile's area plus a margin of one tile left/right, not only the exact tile. Each gem counts once.
function BK.onGemArea(tiles, fn, id)
    for _, o in ipairs(objectsList()) do
        if o.id == (id or 112) and o.pos then
            local px, py = o.pos.x, o.pos.y
            for _, t in ipairs(tiles) do
                if px >= t.x * 32 - 32 and px < t.x * 32 + 64 and py >= t.y * 32 - 16 and py < t.y * 32 + 48 then fn(o); break end
            end
        end
    end
end
function BK.gemsAt(tiles)
    local total = 0
    BK.onGemArea(tiles, function(o) total = total + (tonumber(o.amount) or 0) end)
    return total
end
function BK.pickupAt(tiles)
    BK.onTiles(tiles, function(o)
        if BK.VAL[o.id] then SendPacketRaw(false, { type = 11, value = o.oid, x = o.pos.x, y = o.pos.y }) end
    end)
end
function BK.breakdown(wl)
    local out = {}
    for _, id in ipairs(BK.LOCKS) do
        local n = math.floor(wl / BK.VAL[id]); wl = wl % BK.VAL[id]
        if n > 0 then out[#out + 1] = { id = id, n = n } end
    end
    return out
end
-- Does a donation tile still have room for this amount? (stack caps match the reference script)
function BK.tileHasSpace(t, wl)
    local stacks, free = 0, {}
    BK.onTiles({ t }, function(o)
        stacks = stacks + 1
        free[o.id] = (free[o.id] or 0) + math.max(0, BK.STACK - (tonumber(o.amount) or 0))
    end)
    for _, e in ipairs(BK.breakdown(wl)) do
        stacks = stacks + math.ceil(math.max(0, e.n - (free[e.id] or 0)) / BK.STACK)
        if stacks > BK.MAXSTACKS then return false end
    end
    return stacks <= BK.MAXSTACKS
end
-- Gems: pick them up off the break tiles. Gems left from an earlier round were counted for the next one.
function BK.pickupGems(tiles)
    BK.onGemArea(tiles, function(o)
        SendPacketRaw(false, { type = 11, value = o.oid, x = o.pos.x, y = o.pos.y })
    end)
end
function BK.clearGemsSteps(steps, p)             -- stand at the centre first; up to 3 passes, only while gems remain
    for _ = 1, 3 do
        steps[#steps + 1] = function()
            local gl, gr = BK.gemsAt(p.p1), BK.gemsAt(p.p2)
            local chands = {}                                    -- BJ: also dropped chandeliers (340) in the break area
            if cfg.BTKMode == 2 then
                local function add(o) chands[o.oid] = o end
                BK.onGemArea(p.p1, add, 340); BK.onGemArea(p.p2, add, 340)
            end
            if gl + gr <= 0 and not next(chands) then return 0 end
            for _, o in pairs(chands) do SendPacketRaw(false, { type = 11, value = o.oid, x = o.pos.x, y = o.pos.y }) end
            BK.worldLog(string.format("Gems collected off the break tiles: left %d, right %d", gl, gr))
            BK.pickupGems(p.p1); BK.pickupGems(p.p2)
            return 450
        end
    end
end
-- The host keeps a Telephone on the centre tile. Without a centre, look for one next to you.
function BK.hostPhone()
    if btkPositions().center.x > 0 then return nil, false end
    return BK.phoneInfo()
end
-- One compress per call (100 WL -> DL, 100 DL -> BGL, 100 BGL -> Black) so a full backpack can keep taking bets.
-- A conversion the server ignores is not tried again (ctx.skip).
function BK.compressStep(ctx)
    return function()
        for _, id in ipairs({ 242, 1796, 7188 }) do
            local have = itemCount(id)
            if have >= 100 and not ctx.skip[id] then
                local _, noPhone = BK.hostPhone()
                if not (id == 1796 and noPhone) then
                    BK.compressSend(id)
                    return { untilFn = function() return itemCount(id) < have end, timeout = 1500, poll = 50, after = 100,
                             finish = function() if itemCount(id) >= have then ctx.skip[id] = true end end }
                end
            end
        end
        return 0
    end
end
-- Ghost Fly keeps the avatar from falling off the exact tiles while a drop runs (the reference host does the same).
-- Turning it off restores whatever you had set.
function BK.fly(on)
    pcall(EditToggle, "Ghost Fly", on and true or (cfg.GhostFly and true or false))
end

-- Plain player name: no colours, no [tags], no (level), no leading @, no "of Legend".
function BK.plainName(raw)
    local s = cleanName(raw)
    s = s:gsub("^@+%s*", ""):gsub("%s+[oO][fF]%s+[lL][eE][gG][eE][nN][dD]%s*$", "")
    return trim(s)
end
-- Who plays on each side. Every player is given to the side whose tiles (bets and breaks) they stand nearest to, then each
-- side takes its closest player, so one player can never be both P1 and P2 and spectators far away are ignored.
-- Returns two plain names ("nil" when nobody is there).
function BK.sideNames(refs1, refs2)
    local me = localPlayer()
    local best = { { d = 49 }, { d = 49 } }          -- within 7 tiles
    local ok, list = pcall(Client.GetPlayers)
    if ok and type(list) == "table" then
        for _, pl in ipairs(list) do
            if type(pl) == "table" and pl.pos and not (me and pl.netid == me.netid) then
                local px, py = math.floor(pl.pos.x / 32), math.floor(pl.pos.y / 32)
                local d = { math.huge, math.huge }
                for s, refs in ipairs({ refs1, refs2 }) do
                    for _, t in ipairs(refs) do
                        local dd = (px - t.x) ^ 2 + (py - t.y) ^ 2
                        if dd < d[s] then d[s] = dd end
                    end
                end
                local s = d[1] <= d[2] and 1 or 2
                if d[s] < best[s].d then best[s] = { d = d[s], p = pl } end
            end
        end
    end
    local function nm(e)
        if not e.p then return "nil" end
        local n = BK.plainName(e.p.name)
        return n ~= "" and n or "nil"
    end
    return nm(best[1]), nm(best[2]), best[1].p and best[1].p.netid, best[2].p and best[2].p.netid
end

function BK.convertSend(src)
    if src == 11550 then sendDialogReturn("dialog_name|info_box\nbuttonClicked|make_bluegl")       -- Black -> 100 BGL
    else SendPacketRaw(false, { type = 10, value = src }) end                                      -- BGL -> 100 DL, DL -> 100 WL
end
function BK.compressSend(src, phone)   -- phone {x,y}: the Telephone to use (smart drops); nil = BTK centre / your tile
    if src == 242 then SendPacketRaw(false, { type = 10, value = 242 })                            -- 100 WL -> DL
    elseif src == 1796 then                                                                        -- 100 DL -> BGL (telephone)
        local c = btkPositions().center
        local x, y = c.x, c.y
        if phone then x, y = phone.x, phone.y elseif x <= 0 then x, y = tilePos() end
        sendDialogReturn("dialog_name|telephone\nnum|" .. cfg.BTKPhone .. "|\nx|" .. tostring(x) .. "|\ny|" .. tostring(y) .. "|\nbuttonClicked|bglconvert")
    else sendDialogReturn("dialog_name|info_box\nbuttonClicked|make_bgl") end                      -- 100 BGL -> Black
end
-- One conversion toward having `n` of lock `id`: break a bigger lock, else compress smaller ones. Verified.
function BK.convStep(id, n, fast, phone, noPhone, st)   -- fast: shorter poll/settle time; phone/noPhone: smart drops; st: shared, one ignored conversion ends the attempts
    return function()
        if itemCount(id) >= n or (st and st.failed) then return 0 end
        for _, src in ipairs(BK.UP[id] or {}) do
            local have = itemCount(src)
            if have > 0 then
                BK.convertSend(src)
                return { untilFn = function() return itemCount(src) < have end, timeout = 2500, after = fast and 120 or 350, poll = fast and 50 or nil,
                         finish = function() if st and itemCount(src) >= have then st.failed = true end end }
            end
        end
        for _, src in ipairs(BK.DOWN[id] or {}) do
            local have = itemCount(src)
            if have >= 100 and not (noPhone and src == 1796) then      -- no Telephone: never wait on a conversion that cannot happen
                BK.compressSend(src, phone)
                return { untilFn = function() return itemCount(src) < have end, timeout = 2500, after = fast and 120 or 350, poll = fast and 50 or nil,
                         finish = function() if st and itemCount(src) >= have then st.failed = true end end }
            end
        end
        return 0
    end
end
function BK.dropSteps(steps, id, n, fast)
    if n <= 0 then return end
    -- Command drops plan conversion steps only when the backpack is really short (each idle step used to cost a 50 ms tick).
    if not fast or itemCount(id) < n then
        for _ = 1, fast and 4 or 8 do steps[#steps + 1] = BK.convStep(id, n, fast) end   -- a chain is at most 3 breaks deep
    end
    local before
    steps[#steps + 1] = function()
        if itemCount(id) < n then notify("`cNot enough " .. BK.NAMES[id] .. " to drop " .. n .. ", even after converting."); return "stop" end
        before = itemCount(id)
        sendDialogReturn("dialog_name|drop\nitem_drop|" .. id .. "|\nitem_count|" .. n)
        return { untilFn = function() return itemCount(id) < before end, timeout = 2500, after = fast and 40 or 300, poll = fast and 50 or nil }
    end
    steps[#steps + 1] = function()
        if itemCount(id) >= before then notify("`cThe " .. BK.NAMES[id] .. " drop did not go through."); return "stop" end
        return 0
    end
end
function BK.valueSteps(steps, wl) for _, e in ipairs(BK.breakdown(wl)) do BK.dropSteps(steps, e.id, e.n) end end
-- "2.5 BGL" / "20 DL" / "1 BGL 23 DL 45 WL": a drop worth `wl` WL in the largest sensible unit. Never rounded: if
-- two decimals cannot say it exactly, the amount is spelled out part by part.
function BK.fmtValue(wl)
    for _, id in ipairs(BK.LOCKS) do
        local v = BK.VAL[id]
        if wl >= v then
            if v == 1 then return wl .. " " .. BK.NAMES[id] end
            if wl % (v // 100) == 0 then
                local s = string.format("%.2f", wl / v):gsub("0+$", ""):gsub("%.$", "")
                return s .. " " .. BK.NAMES[id]
            end
            break
        end
    end
    local parts = {}
    for _, e in ipairs(BK.breakdown(wl)) do parts[#parts + 1] = e.n .. " " .. BK.NAMES[e.id] end
    return #parts > 0 and table.concat(parts, " ") or "0 WL"
end
BK.LOWER = { [11550] = 7188, [7188] = 1796, [1796] = 242 }          -- the next smaller lock
function BK.invValue() local v = 0; for _, id in ipairs(BK.LOCKS) do v = v + itemCount(id) * BK.VAL[id] end return v end
-- A Telephone within reach lets 100 DL be turned into a BGL. Without one the smart drop uses DLs instead of waiting
-- for a conversion that cannot happen. (BTK hosts keep their own phone at the centre tile.)
function BK.phoneInfo()
    local px, py = TEL.find()
    local phone = px and { x = px, y = py } or nil
    return phone, (not phone) and (btkPositions().center.x <= 0)
end

-- Steps that drop `n` of lock `id`, verified, and add the WL value that really left the backpack to tally.dropped. When the
-- exact lock cannot be had, the remainder is dropped as the next smaller lock instead. Verification runs in the wait's
-- finish hook (no extra tick); a failure sets tally.failed and the next step ends the sequence.
function BK.smartDropSteps(steps, id, n, tally, phone, noPhone)
    if n <= 0 then return end
    local function dropNow(take)
        local before = itemCount(id)
        sendDialogReturn("dialog_name|drop\nitem_drop|" .. id .. "|\nitem_count|" .. take)
        return { untilFn = function() return itemCount(id) < before end, timeout = 2500, after = 40, poll = 50,
                 finish = function()
                     local gone = before - itemCount(id)
                     if gone <= 0 then notify("`cThe " .. BK.NAMES[id] .. " drop did not go through."); tally.failed = true; return end
                     tally.dropped = tally.dropped + gone * BK.VAL[id]
                     if gone < take then tally.failed = true end
                 end }
    end
    steps[#steps + 1] = function()
        if tally.failed then return "stop" end
        if itemCount(id) >= n then return dropNow(n) end                 -- common case: straight to the drop
        local conv, st = {}, {}
        for _ = 1, 4 do conv[#conv + 1] = BK.convStep(id, n, true, phone, noPhone, st) end
        conv[#conv + 1] = function()                                      -- conversions done: drop what exists, the rest smaller
            if tally.failed then return "stop" end
            local take, extra = math.min(itemCount(id), n), {}
            if n - take > 0 then
                if BK.LOWER[id] then BK.smartDropSteps(extra, BK.LOWER[id], (n - take) * 100, tally, phone, noPhone)
                else tally.failed = true end
            end
            if take > 0 then table.insert(extra, 1, function() if tally.failed then return "stop" end return dropNow(take) end) end
            return { insert = extra, after = 0 }
        end
        return { insert = conv, after = 0 }
    end
end

-- Exactly 100 or 200 of a lock are dropped as that very lock (/dd 100 = 100 DL). Every other amount is split into the
-- biggest locks that make it up (/dd 150 = 1 BGL + 50 DL).
function BK.isPlain(n) return n == 100 or n == 200 end
function BK.plan(id, n, total) if BK.isPlain(n) then return { { id = id, n = n } } end return BK.breakdown(total) end
function BK.fmtAsked(id, n, total) return BK.isPlain(n) and (n .. " " .. BK.NAMES[id]) or BK.fmtValue(total) end   -- the amount as the user typed it
-- /dw /dd /db /dbl: the amount is in the command's own lock (/dd 150 = 1 BGL + 50 DL, /dd 20 = 20 DL, /dd 100 = 100 DL).
-- Only the verified RESULT is announced.
function BK.dropCmd(id, n)
    if S.cmdBusy then notify("`cA drop is already running."); return end
    local total = n * BK.VAL[id]
    local have = BK.invValue()
    if have < total then notify("`cNot enough locks: you need " .. BK.fmtAsked(id, n, total) .. " but have " .. BK.fmtValue(have) .. "."); return end
    S.cmdBusy = true
    local tally, steps = { dropped = 0, failed = false }, {}
    local phone, noPhone = BK.phoneInfo()
    for _, e in ipairs(BK.plan(id, n, total)) do BK.smartDropSteps(steps, e.id, e.n, tally, phone, noPhone) end
    runSeq(steps, function()
        S.cmdBusy = false
        if tally.dropped > 0 then notify("Dropped " .. ((BK.isPlain(n) and tally.dropped == total) and (n .. " " .. BK.NAMES[id]) or BK.fmtValue(tally.dropped))) end
        if tally.failed or tally.dropped < total then notify("`cOnly dropped " .. BK.fmtValue(tally.dropped) .. " of " .. BK.fmtAsked(id, n, total) .. ".") end
    end)
end
function BK.run(name, steps, finally)         -- one round action at a time
    local b = S.btk
    if b.busy then notify("`c" .. name .. ": another round action is still running."); return end
    b.busy = true
    local epoch = BK.epoch or 0
    local function go()
        runSeq(steps, function(stopped)
            if finally and (BK.epoch or 0) == epoch then pcall(finally, stopped) end
            b.waitMag = false
            b.quietUntil = Script.GetTime() + 2500      -- late "Collected" lines must not trigger Auto CV or announcements
            b.busy = false
        end)
    end
    local function wait()                                -- let a chandelier placement / conversion finish first
        if b.ch.busy or S.cvBusy then queueJob(300, wait) else go() end
    end
    wait()
end
function BK.centerStep() return function() local c = btkPositions().center; if c.x > 0 then return goTo(c.x, c.y) end return 0 end end

function BK.take()
    local b, p = S.btk, btkPositions()
    if (b.prize or 0) > 0 then notify("`cA round is already running. Drop the prize first (or Reset round in the panel)."); return end
    if #p.b1 == 0 or #p.b2 == 0 then notify("`cSet the bet tiles for both players first."); return end
    b.m = nil
    local ctx = { skip = {} }
    local function refs(bets, breaks)
        local r = {}
        for _, t in ipairs(bets) do r[#r + 1] = t end
        for _, t in ipairs(breaks) do r[#r + 1] = t end
        return r
    end
    local function readBets()                           -- both bets there and equal?
        ctx.v1, ctx.v2 = BK.valueAt(p.b1), BK.valueAt(p.b2)
        if ctx.v1 <= 0 or ctx.v2 <= 0 then notify("`cWaiting for both bets. P1 " .. BK.fmt(ctx.v1) .. ", P2 " .. BK.fmt(ctx.v2)); return false end
        if ctx.v1 ~= ctx.v2 then notify("`cBets are not equal. P1 " .. BK.fmt(ctx.v1) .. " vs P2 " .. BK.fmt(ctx.v2)); return false end
        return true
    end
    local steps = {
        function()
            if not readBets() then return "stop" end
            b.n1, b.n2, b.id1, b.id2 = BK.sideNames(refs(p.b1, p.p1), refs(p.b2, p.p2))      -- who plays, read before anyone moves
            return 0
        end,
        BK.centerStep(),
        function()
            ctx.before = BK.invValue()
            return 0
        end,
    }
    -- Pick up, compress what was collected (a full backpack can then take the rest), repeat until the tiles are empty.
    local pickLoop
    pickLoop = function(n)
        return function()
            if BK.valueAt(p.b1) + BK.valueAt(p.b2) == 0 or n > 12 then return 0 end
            BK.pickupAt(p.b1); BK.pickupAt(p.b2)
            return { insert = { BK.compressStep(ctx), pickLoop(n + 1) }, after = 450 }
        end
    end
    steps[#steps + 1] = pickLoop(1)
    steps[#steps + 1] = function() return 400 end       -- let the backpack settle
    steps[#steps + 1] = function()
        local left = BK.valueAt(p.b1) + BK.valueAt(p.b2)
        if left > 0 then notify("`cCould not pick up everything (" .. BK.fmt(left) .. " left). Move closer and take again."); return "stop" end
        local total = ctx.v1 + ctx.v2
        local got = BK.invValue() - ctx.before
        if got < total then notify("`cOnly " .. BK.fmt(got) .. " of " .. BK.fmt(total) .. " reached your backpack. Check it before dropping.") end
        local tax = math.ceil(total * cfg.BTKTaxPct / 100)
        b.p1, b.p2, b.total, b.tax, b.prize, b.winner = ctx.v1, ctx.v2, total, tax, total - tax, nil
        OUT.sendRaw("`wBET: `2" .. BK.fmt(ctx.v1) .. " `5each  " .. OUT.name(b.n1) .. "`w VS " .. OUT.name(b.n2) .. "`w")
        notify("Prize " .. BK.fmt(b.prize) .. " (" .. cfg.BTKTaxPct .. "% tax " .. BK.fmt(tax) .. ")")
        BK.worldLog(string.format("Bets collected: %s %s, %s %s | pot %s, tax %s, prize %s", tostring(b.n1), BK.fmt(ctx.v1), tostring(b.n2), BK.fmt(ctx.v2), BK.fmt(total), BK.fmt(tax), BK.fmt(b.prize)))
        return 0
    end
    BK.clearGemsSteps(steps, p)                         -- start the round with empty break tiles
    steps[#steps + 1] = function()                      -- chandeliers go up right after the bets are taken
        if cfg.BTKMode == 1 and #p.p1 + #p.p2 > 0 and not S.btk.ch.active and not S.btk.auto.on then chandStart() end
        return 0
    end
    BK.run("Take bets", steps)
end

-- The bet tile furthest out on a side (left = smallest x, right = largest x): you stand outside it to drop onto it.
function BK.outerTile(list, side)
    local best
    for _, t in ipairs(list) do
        if not best or (side < 0 and t.x < best.x) or (side > 0 and t.x > best.x) then best = t end
    end
    return best
end
-- Prize: stand at the host centre, announce a position one tile outside the winner's bet tile facing
-- away from the room, and drop from there (same trick as the reference host script).
function BK.faceDrop(tile, z)
    SendPacketRaw(false, { type = 0, x = (tile.x + z) * 32, y = tile.y * 32, px = -1, py = -1, state = (z == 1 and 48 or 32) })
end
function BK.resetRound()
    local b = S.btk
    if b.busy then notify("`cWait for the running action to finish first."); return end
    b.p1, b.p2, b.total, b.tax, b.prize, b.winner, b.n1, b.n2 = 0, 0, 0, 0, 0, nil, nil, nil
    b.m = nil
    notify("Round reset")
end
-- Every drop is verified by the backpack. The round state is cleared the moment the prize is out (BEFORE the tax), so a
-- failed tax drop can never leave a paid round behind that would pay the winner twice. A prize that only partly went out
-- keeps just the unpaid rest for the next press of Drop.
local function postWebhook(url, text)
    url = trim(url or "")
    if url == "" then return end
    text = stripColor(text)
    text = text:gsub('[\\"]', "\\%0"):gsub("\n", "\\n"):gsub("%c", "")
    local body = '{"content":"' .. text .. '","allowed_mentions":{"parse":[]}}'
    local ok, resp = pcall(MakeRequest, url, "POST", { ["Content-Type"] = "application/json" }, body, 8000)
    if not ok or type(resp) ~= "table" or (resp.status ~= 204 and resp.status ~= 200) then
        local why = (not ok) and tostring(resp) or ("HTTP " .. tostring(resp.status) .. " " .. tostring(resp.errorMessage or resp.error or "") .. " " .. tostring(resp.content or ""):sub(1, 120))
        addLog("Errors", "Webhook post failed: " .. why)
        return false, why
    end
    return true
end

-- #btk-world: live feed of what happens in the world (chandeliers, gems, collects, drops). Lines are buffered and sent as
-- one message every few seconds, so Discord's rate limit is never hit. A failed post just drops that batch.
BK.wl = { buf = {}, queued = false }
function BK.worldFlush()
    local w = BK.wl
    w.queued = false
    if #w.buf == 0 then return end
    local out, len = {}, 0
    while #w.buf > 0 and len + #w.buf[1] + 1 < 1700 do
        local line = table.remove(w.buf, 1)
        out[#out + 1] = line; len = len + #line + 1
    end
    if #out == 0 then out[1] = string.sub(table.remove(w.buf, 1), 1, 1700) end
    local batch = table.concat(out, "\n")
    postWebhook(BK.hook("world"), batch)
    postWebhook(BK.hook("track"), "[WORLD ACTIVITY]\n" .. batch)
    if #w.buf > 0 then w.queued = true; queueJob(2500, BK.worldFlush) end
end
function BK.worldLog(text)
    local w = BK.wl
    w.buf[#w.buf + 1] = "[" .. (cfg.BTKMode == 2 and "BJ" or "BTK") .. "] " .. tostring(text)
    if #w.buf > 200 then table.remove(w.buf, 1) end
    if not w.queued then w.queued = true; queueJob(4000, BK.worldFlush) end
end

-- Dedicated anti-scam audit feed. Records only game-visible identifiers and events; never collects IP addresses.
function BK.trackPlayer(action, pl, status, evidence)
    if type(pl) ~= "table" then return end
    local growid = trim(pl.growid or pl.growID or pl.name or pl.displayName or "Unknown")
    local uid = tostring(pl.userid or pl.userID or pl.uid or "Unknown")
    local netid = tostring(pl.netid or pl.netID or "Unknown")
    local world = BK.rawWorld() or "Outside world"
    local stamp = os.date("%Y-%m-%d %H:%M:%S") .. " local"
    local lines = {
        "[PLAYER " .. tostring(action) .. "]",
        "GrowID: " .. growid,
        "UID: " .. uid,
        "NetID: " .. netid,
        "World: " .. world,
        "Timestamp: " .. stamp,
        "Ban status: " .. tostring(status or "Not flagged"),
        "Evidence/event: " .. tostring(evidence or action),
    }
    -- buffered: many players joining at once would otherwise burst past Discord's rate limit and be dropped
    local tr = BK.tr
    tr.buf[#tr.buf + 1] = table.concat(lines, "\n")
    if #tr.buf > 100 then table.remove(tr.buf, 1) end
    if not tr.queued then tr.queued = true; queueJob(2500, BK.trackFlush) end
end
BK.tr = { buf = {}, queued = false }
function BK.trackFlush()
    local tr = BK.tr
    tr.queued = false
    if #tr.buf == 0 then return end
    local out, len = {}, 0
    while #tr.buf > 0 and len + #tr.buf[1] + 2 < 1700 do
        local e = table.remove(tr.buf, 1)
        out[#out + 1] = e; len = len + #e + 2
    end
    if #out == 0 then out[1] = string.sub(table.remove(tr.buf, 1), 1, 1700) end
    postWebhook(BK.hook("track"), table.concat(out, "\n\n"))
    if #tr.buf > 0 then tr.queued = true; queueJob(2500, BK.trackFlush) end
end

-- #btk-logs: one line per script event (seat taken/freed, auto host on/off, bans) -- not round numbers.
function BK.logEvent(text)
    local message = "[" .. (cfg.BTKMode == 2 and "BJ" or "BTK") .. "] " .. text
    postWebhook(BK.hook("log"), message)
    postWebhook(BK.hook("track"), "[SCRIPT EVENT] " .. message)
end

-- One message per round to #btk-webhooks: host UID, both bets, winner, tax owed vs dropped.
-- If tax was short, the same numbers also go to #btk-scams with a ping.
function BK.logWebhook(snap, extra)
    local url = BK.hook("main")
    if url == "" then return end
    local b = S.btk
    local okm, me = pcall(GetLocal)
    local hostUid = okm and type(me) == "table" and (me.userid or me.userID) or "?"
    local owed, dropped = extra and 0 or (b.taxOwed or 0), extra and 0 or (b.taxDropped or 0)
    local lines = {
        "Host UID: " .. tostring(hostUid),
        "Mode: " .. (cfg.BTKMode == 2 and "BJ" or "BTK"),
        "P1 " .. tostring(snap.n1 or "?") .. ": " .. BK.fmt(snap.p1 or 0) .. " | P2 " .. tostring(snap.n2 or "?") .. ": " .. BK.fmt(snap.p2 or 0),
        "Winner: " .. tostring(snap.winner),
        "Tax owed: " .. BK.fmt(owed) .. " | dropped: " .. BK.fmt(dropped) ..
            (owed > dropped and (" | SHORT BY " .. BK.fmt(owed - dropped)) or ""),
    }
    if extra then lines[#lines + 1] = extra end
    local roundReport = table.concat(lines, "\n")
    postWebhook(url, roundReport)
    postWebhook(BK.hook("track"), "[ROUND REPORT]\n" .. roundReport)
    if owed > dropped then
        local shortTax = "Short tax from host UID " .. tostring(hostUid) .. ": owed " ..
            BK.fmt(owed) .. ", dropped " .. BK.fmt(dropped) .. " (short " .. BK.fmt(owed - dropped) .. ")\n" ..
            "P1 " .. tostring(snap.n1 or "?") .. " vs P2 " .. tostring(snap.n2 or "?") .. ", winner " .. tostring(snap.winner)
        postWebhook(BK.hook("scam"), "@here " .. shortTax)
        postWebhook(BK.hook("track"), "[SHORT-TAX ALERT]\n" .. shortTax)
    end
end

function BK.drop()
    local b, p = S.btk, btkPositions()
    if not b.winner then notify("`cCheck the gems first."); return end
    if (b.prize or 0) <= 0 then notify("`cTake the bets first."); return end
    if #p.b1 == 0 or #p.b2 == 0 then notify("`cSet the bet tiles first."); return end
    local phone, noPhone = BK.hostPhone()
    local winner, prize, tax, p1v, p2v = b.winner, b.prize, b.tax, b.p1, b.p2
    local snap = { p1 = p1v, p2 = p2v, n1 = b.n1, n2 = b.n2, winner = winner }
    local function reset() b.p1, b.p2, b.total, b.tax, b.prize, b.winner, b.n1, b.n2 = 0, 0, 0, 0, 0, nil, nil, nil end
    local steps = { function() BK.fly(true); return 150 end, BK.centerStep() }

    if winner == "Draw" then
        local t1, t2 = { dropped = 0, failed = false }, { dropped = 0, failed = false }
        local l1, l2 = BK.outerTile(p.b1, -1), BK.outerTile(p.b2, 1)
        steps[#steps + 1] = function() notify("Draw. Returning the bets"); BK.faceDrop(l1, -1); return 700 end
        for _, e in ipairs(BK.breakdown(p1v)) do BK.smartDropSteps(steps, e.id, e.n, t1, phone, noPhone) end
        steps[#steps + 1] = function() BK.faceDrop(l2, 1); return 700 end
        for _, e in ipairs(BK.breakdown(p2v)) do BK.smartDropSteps(steps, e.id, e.n, t2, phone, noPhone) end
        BK.clearGemsSteps(steps, p)
        steps[#steps + 1] = BK.centerStep()
        BK.run("Drop", steps, function()
            BK.fly(false)
            local r1, r2 = math.max(0, p1v - t1.dropped), math.max(0, p2v - t2.dropped)
            BK.worldLog(string.format("Bets returned (draw): P1 %s, P2 %s", BK.fmt(t1.dropped), BK.fmt(t2.dropped)))
            if r1 + r2 <= 0 then reset(); b.taxOwed, b.taxDropped = 0, 0; BK.logWebhook(snap, "Draw: bets returned"); notify("Round reset")
            else
                b.p1, b.p2 = r1, r2                      -- only what is still owed goes out on the next Drop
                notify("`cNot every bet went back (P1 owed " .. BK.fmt(r1) .. ", P2 owed " .. BK.fmt(r2) .. "). Press drop again.")
            end
        end)
        return
    end

    local side = winner == "Left" and -1 or 1
    local lt = BK.outerTile(winner == "Left" and p.b1 or p.b2, side)
    local tally, paid = { dropped = 0, failed = false }, false
    steps[#steps + 1] = function() BK.faceDrop(lt, side); return 800 end
    for _, e in ipairs(BK.breakdown(prize)) do BK.smartDropSteps(steps, e.id, e.n, tally, phone, noPhone) end
    steps[#steps + 1] = function()                       -- a failed drop ends the sequence before this step
        if tally.dropped < prize then return "stop" end
        paid = true
        notify(winner .. " wins. Dropped " .. BK.fmt(prize))
        BK.worldLog(string.format("Prize dropped: %s to %s (%s)", BK.fmt(prize), winner, tostring(winner == "Left" and snap.n1 or snap.n2)))
        reset()
        return 0
    end
    BK.clearGemsSteps(steps, p)
    steps[#steps + 1] = BK.centerStep()

    -- donation-box tax: stand just right of each tax tile, face it, drop; skip tiles with no room left
    local taxT = { dropped = 0, failed = false }
    local taxTarget = math.floor(tax * cfg.BTKTaxShare / 100)
    local tiles = {}
    for _, t in ipairs(p.tax) do tiles[#tiles + 1] = t end
    table.sort(tiles, function(a, c) return a.x < c.x end)
    for _ = 1, 2 do                                      -- a second pass catches stacks that were still updating
        for _, t in ipairs(tiles) do
            steps[#steps + 1] = function()
                local rem = taxTarget - taxT.dropped
                if rem <= 0 or not BK.tileHasSpace(t, rem) then return 0 end
                return { insert = {
                    function() return goTo(t.x + 1, t.y) end,
                    function()
                        local px, py = tilePos()
                        if px ~= t.x + 1 or py ~= t.y then return 0 end              -- could not get there: next tile
                        snapTo(t.x + 1, t.y, 48)                                       -- face left, toward the box
                        local drops = {}
                        for _, e in ipairs(BK.breakdown(taxTarget - taxT.dropped)) do
                            BK.smartDropSteps(drops, e.id, e.n, taxT, phone, noPhone)
                        end
                        return { insert = drops, after = 700 }
                    end,
                }, after = 0 }
            end
        end
    end
    steps[#steps + 1] = BK.centerStep()

    BK.run("Drop", steps, function()
        BK.fly(false)
        if not paid then
            local rest = prize - tally.dropped
            if rest > 0 then
                b.prize = rest                           -- only the unpaid rest goes out on the next Drop
                notify("`cOnly " .. BK.fmt(tally.dropped) .. " of " .. BK.fmt(prize) .. " went out. Press drop again for the rest.")
                return
            end
            paid = true; reset()
        end
        if taxT.dropped > 0 then notify("Tax dropped: " .. BK.fmt(taxT.dropped)) end
        BK.worldLog(string.format("Tax dropped: %s of %s", BK.fmt(taxT.dropped), BK.fmt(tax)))
        if tax > 0 and #tiles == 0 then notify("`cNo tax tiles are set, so no tax was dropped.") end
        if taxTarget - taxT.dropped > 0 and #tiles > 0 then notify("`cTax tiles had no room for " .. BK.fmt(taxTarget - taxT.dropped) .. ", kept it.") end
        addLog("General", string.format("%s round: %s won %s (tax %s)", cfg.BTKMode == 2 and "BJ" or "BTK", winner, BK.fmt(prize), BK.fmt(tax)))
        b.taxOwed, b.taxDropped = tax, taxT.dropped          -- owed is the full tax of the round, so a short drop gets flagged
        BK.logWebhook(snap)
        notify("Round reset")
    end)
end
-- ---- Auto host: players type the join word, get pulled to P1 / P2, bet, and the round runs itself
S.btk.auto = { on = false, phase = "Idle", nextAt = 0, stable = 0, unequal = 0 }
S.btk.seats = {}

local function seatName(i)
    local seat = S.btk.seats[i]
    return seat and seat.name or ("P" .. i)
end
local function breakTiles(i)
    local p = btkPositions()
    local list = i == 1 and p.p1 or p.p2
    if cfg.BTKMode == 2 then return { list[1] } end            -- BJ: one tile per player, up to 3 breaks
    return list                                                 -- BTK: up to 3 tiles, broken once
end
local function playerHere(netid)
    local ok, list = pcall(Client.GetPlayers)
    if not ok or type(list) ~= "table" then return true end
    for _, pl in ipairs(list) do if pl.netid == netid then return true end end
    return false
end

local function pullTo(i, seat)
    local x, y = cfg["BTKSpot" .. i .. "X"], cfg["BTKSpot" .. i .. "Y"]
    BK.run("Pull", {
        function() return goTo(x, y) end,
        function()
            sendDialogReturn("dialog_name|popup\nnetID|" .. seat.netid .. "|\nbuttonClicked|pull")
            return 900
        end,
        BK.centerStep(),
        function()
            notify(seat.name .. " is P" .. i .. ". Drop your bet")
            return 0
        end,
    })
end

function BK.onChat(netid, message)
    local a, b = S.btk.auto, S.btk
    if not a.on then return end
    netid = tonumber(netid)
    local me = localPlayer()
    if not netid or (me and netid == me.netid) then return end
    local text = trim(stripColor(message)):lower()

    if text == cfg.BTKJoinWord:lower() then
        if not a.pull or a.phase ~= "bets" or b.busy then return end
        if (b.seats[1] and b.seats[1].netid == netid) or (b.seats[2] and b.seats[2].netid == netid) then return end
        local i = (not b.seats[1] and 1) or (not b.seats[2] and 2)
        if not i then return end
        local ok, pl = pcall(GetPlayer, netid)
        local name = ok and type(pl) == "table" and BK.plainName(pl.name) or ("P" .. i)
        b.seats[i] = { netid = netid, name = name }
        a.seatAt = Script.GetTime()
        BK.logEvent("Seated P" .. i .. ": " .. name .. " (netid " .. netid .. ")")
        pullTo(i, b.seats[i])
        return
    end

    if text == "back" and a.phase == "bets" and not b.busy then
        for i = 1, 2 do
            if b.seats[i] and b.seats[i].netid == netid then BK.refund(i); return end
        end
    end

    if a.phase == "bj" and a.asking and b.seats[a.asking] and b.seats[a.asking].netid == netid then
        if text == "go" or text == "g" then a.answer = "go"; a.nextAt = 0
        elseif text == "stop" or text == "s" then a.answer = "stop"; a.nextAt = 0 end
    end
end

-- "back": only one player has dropped, so return exactly that bet and free the seat.
function BK.refund(i)
    local b, p = S.btk, btkPositions()
    local mine, theirs = i == 1 and p.b1 or p.b2, i == 1 and p.b2 or p.b1
    local ctx, tally, owed = { skip = {} }, { dropped = 0, failed = false }, 0
    local function pick(n)
        return function()
            if BK.valueAt(mine) == 0 or n > 12 then return 0 end
            BK.pickupAt(mine)
            return { insert = { BK.compressStep(ctx), pick(n + 1) }, after = 450 }
        end
    end
    BK.run("Refund", {
        function() BK.fly(true); return 150 end,
        BK.centerStep(),
        function()
            owed = BK.valueAt(mine)
            if owed <= 0 or BK.valueAt(theirs) > 0 then return "stop" end
            ctx.before = BK.invValue()
            return 0
        end,
        pick(1),
        function() return 400 end,
        function()
            local got = BK.invValue() - ctx.before
            if BK.valueAt(mine) > 0 or got < owed then
                BK.autoStop("`cRefund could not pick up the whole bet (" .. BK.fmt(owed) .. "). Auto host paused, return it by hand.")
                return "stop"
            end
            local side = i == 1 and -1 or 1
            BK.faceDrop(BK.outerTile(mine, side), side)
            local phone, noPhone = BK.hostPhone()
            local drops = {}
            for _, e in ipairs(BK.breakdown(owed)) do BK.smartDropSteps(drops, e.id, e.n, tally, phone, noPhone) end
            drops[#drops + 1] = function()
                if tally.dropped < owed then return "stop" end
                notify("Returned " .. BK.fmt(owed) .. " to " .. seatName(i))
                b.seats[i] = nil
                return 0
            end
            return { insert = drops, after = 800 }
        end,
        BK.centerStep(),
    }, function()
        BK.fly(false)
        if owed > 0 and tally.dropped > 0 and tally.dropped < owed then
            BK.autoStop("`cOnly " .. BK.fmt(tally.dropped) .. " of " .. BK.fmt(owed) .. " was returned. Pay the rest by hand.")
        elseif tally.failed and tally.dropped == 0 then
            BK.autoStop("`cThe refund drop failed. Return " .. BK.fmt(owed) .. " by hand.")
        end
    end)
end

function BK.autoStart(pull)
    local a, b, p = S.btk.auto, S.btk, btkPositions()
    if BK.rawWorld() ~= LOCKED_WORLD then notify("`cThis only works in " .. LOCKED_WORLD .. "."); return end
    if a.on then notify("`cAuto host is already running."); return end
    if (b.prize or 0) > 0 then notify("`cA round is still open. Finish it with Drop prize or Reset round in the panel."); return end
    if p.center.x <= 0 then notify("`cSet the host center tile first."); return end
    if #p.b1 == 0 or #p.b2 == 0 then notify("`cSet the bet tiles for both players first."); return end
    if #p.p1 == 0 or #p.p2 == 0 then notify("`cSet break tiles for both players first."); return end
    if pull and (cfg.BTKSpot1X <= 0 or cfg.BTKSpot2X <= 0) then notify("`cSet the pull spots first (panel: Set P1/P2 pull spot)."); return end
    a.on, a.phase, a.nextAt, a.stable, a.unequal = true, "start", 0, 0, 0
    a.pull = pull and true or false
    b.seats, b.winner = {}, nil
    BK.logEvent(a.pull and "Full Auto Host started (pulls players)" or "Auto Host started (no pulling)")
    notify(a.pull and "Full Auto Host started" or "Auto Host started: get players onto the bet tiles yourself")
end
function BK.autoStop(msg)
    local a = S.btk.auto
    if not a.on then return end
    a.on, a.phase, a.waiting = false, "Idle", false
    BK.logEvent("Auto host stopped: " .. (msg or "manual stop"))
    notify(msg or "Auto host stopped")
end

function BK.autoLabel(i)
    if cfg.BTKMode ~= 2 then return seatName(i) end
    local a = S.btk.auto
    if a.extra then return "P" .. i .. " TIE BREAKER" end
    local r = a.breaks[i] + 1
    return "P" .. i .. " R" .. r .. (r == 3 and " (LAST ROUND)" or "")
end
-- Wait a moment before the next chandeliers, so players can read the result first.
function BK.later(who)
    local a = S.btk.auto
    a.pending, a.ready, a.nextAt = who, false, Script.GetTime() + 3500
end

-- Place one chandelier for each player in `who`, then watch those tiles until they are broken.
local function startBreak(who)
    local a = S.btk.auto
    a.targets, a.who = {}, who
    local steps = { BK.centerStep() }
    for _, i in ipairs(who) do
        local tiles = a.extra and { breakTiles(i)[1] } or breakTiles(i)
        for _, t in ipairs(tiles) do
            a.targets[#a.targets + 1] = { x = t.x, y = t.y }
            steps[#steps + 1] = function()
                if itemCount(CHAND_ID) <= 0 then BK.autoStop("`cNo chandeliers left in your inventory. Auto host paused."); return "stop" end
                SendPacketRaw(false, { type = 3, value = CHAND_ID, px = t.x, py = t.y, x = t.x * 32, y = t.y * 32 })
                BK.worldLog(string.format("Chandelier placed at (%d,%d) for %s", t.x, t.y, seatName(i)))
                return 450
            end
        end
    end
    steps[#steps + 1] = function()
        for _, t in ipairs(a.targets) do
            if chandTileEmpty(t) then BK.autoStop("`cA chandelier was not seen on its tile. Auto host paused, check it."); return "stop" end
        end
        local names = {}
        for _, i in ipairs(who) do names[#names + 1] = BK.autoLabel(i) end
        notify(table.concat(names, " and ") .. ": break now")
        a.placedAt, a.gemsStable, a.lastGems, a.ready, a.brokeAt = Script.GetTime(), 0, -1, true, nil
        return 0
    end
    a.ready = false
    BK.run("Chandeliers", steps)
end

-- true once every watched tile is broken and the gem count has settled
local function breakDone(now)
    local a = S.btk.auto
    if not a.ready then return false end
    local allGone = true
    for _, t in ipairs(a.targets) do if not chandTileEmpty(t) then allGone = false end end
    if allGone then a.brokeAt = a.brokeAt or now else a.brokeAt = nil end
    for _, t in ipairs(a.targets) do
        if not chandTileEmpty(t) then
            if now - a.placedAt > cfg.BTKAutoTimeout * 1000 then BK.autoStop("`cBreak timed out. Auto host paused, finish the round by hand.") end
            return false
        end
    end
    local p = btkPositions()
    local gems = BK.gemsAt(p.p1) + BK.gemsAt(p.p2)
    if gems == a.lastGems then a.gemsStable = a.gemsStable + 1 else a.gemsStable, a.lastGems = 0, gems end
    if a.gemsStable < 2 then return false end
    for _, i in ipairs(a.who) do                         -- nothing new yet: the gems may just be late
        local tiles = cfg.BTKMode == 2 and breakTiles(i) or (i == 1 and p.p1 or p.p2)
        if BK.gemsAt(tiles) - (a.score[i] or 0) <= 0 and now - a.brokeAt < 6000 then return false end
    end
    return true
end

local function finish(side)          -- "Left" (P1) or "Right" (P2)
    local a, b = S.btk.auto, S.btk
    b.winner = side
    a.asking, a.extra = nil, false
    notify(string.format("%s: P1 %d - P2 %d => %s wins", cfg.BTKMode == 2 and "BJ" or "BTK",
        a.score[1], a.score[2], seatName(side == "Left" and 1 or 2)))
    a.phase = "dropping"
    BK.drop()
end
local function win(i) finish(i == 1 and "Left" or "Right") end

-- Tie: one extra chandelier each, until somebody wins.
local function tiebreak()
    local a = S.btk.auto
    a.extra, a.asking = true, nil
    notify("Tie " .. a.score[1] .. " - " .. a.score[2] .. ". One more chandelier each")
    BK.later({ 1, 2 })
end

-- BJ ranking: not over 21 beats over 21, then closest to 21. nil means tied.
local function closest(s1, s2)
    local over1, over2 = s1 > 21, s2 > 21
    if over1 ~= over2 then return over1 and 2 or 1 end
    local d1, d2 = math.abs(21 - s1), math.abs(21 - s2)
    if d1 == d2 then return nil end
    return d1 < d2 and 1 or 2
end

local function afterBreak(now)
    local a = S.btk.auto
    local s1, s2 = a.score[1], a.score[2]
    if cfg.BTKMode == 1 then                                  -- BTK: highest wins, nobody can stop
        if s1 == s2 then tiebreak() else win(s1 > s2 and 1 or 2) end
        return
    end
    local both = #a.who == 2
    if a.extra or both then
        -- first round or tie-break round: both broke, so compare them
        if a.extra or s1 == 21 or s2 == 21 or s1 > 21 or s2 > 21 then
            local w = closest(s1, s2)
            if w then win(w) else tiebreak() end
            return
        end
    else
        local i = a.who[1]
        if a.score[i] == 21 then win(i); return end
        if a.score[i] > 21 then win(3 - i); return end
    end
    if s1 == s2 then
        if both then
            if a.breaks[1] < 3 then BK.later({ 1, 2 }) else tiebreak() end
        else
            local i = a.who[1]
            if a.breaks[i] < 3 then BK.later({ i })          -- has to beat the other score
            elseif a.breaks[3 - i] < 3 then BK.later({ 3 - i })
            else tiebreak() end
        end
        return
    end
    local lead = s1 > s2 and 1 or 2
    local trail = 3 - lead
    if a.breaks[trail] >= 3 then win(lead); return end
    if (both or a.who[1] == lead) and a.breaks[lead] < 3 then  -- the player ahead chooses
        a.asking, a.answer = lead, nil
        notify("P" .. lead .. " " .. seatName(lead) .. " (" .. a.score[lead] .. "): say stop or go (" .. cfg.BTKStopWait .. "s)")
        a.nextAt = now + cfg.BTKStopWait * 1000
    else
        notify(BK.autoLabel(trail) .. " has to break")
        BK.later({ trail })
    end
end

function BK.autoTick(now)
    local a, b = S.btk.auto, S.btk
    if not a.on or b.busy or S.cvBusy or now < a.nextAt then return end
    a.nextAt = now + 1000
    local p = btkPositions()
    if a.phase == "start" then
        a.phase, b.seats = "bets", {}
        BK.run("Center", { BK.centerStep() })
        notify(a.pull and ("Type " .. cfg.BTKJoinWord .. " to play " .. (cfg.BTKMode == 2 and "BJ" or "BTK"))
            or ("Get on the bet tiles to play " .. (cfg.BTKMode == 2 and "BJ" or "BTK")))
    elseif a.phase == "bets" then
        local v1, v2 = BK.valueAt(p.b1), BK.valueAt(p.b2)
        -- free a seat whose player left, or who never bet (only while their bet tile is empty) -- Full Auto only
        if a.pull then
            for i = 1, 2 do
                local seat, v = b.seats[i], i == 1 and v1 or v2
                if seat and v == 0 and (not playerHere(seat.netid) or now - a.seatAt > 90000) then
                    BK.logEvent("P" .. i .. " seat freed (" .. seat.name .. ") - left or never bet")
                    b.seats[i] = nil
                    notify("P" .. i .. " is free again. Type " .. cfg.BTKJoinWord)
                end
            end
            if not (b.seats[1] and b.seats[2]) then a.stable = 0; return end
        end
        if v1 > 0 and v1 == v2 then a.stable = a.stable + 1 else a.stable = 0 end
        if v1 > 0 and v2 > 0 and v1 ~= v2 then
            a.unequal = a.unequal + 1
            if a.unequal == 8 then notify("`cBets are not equal. P1 " .. BK.fmt(v1) .. " vs P2 " .. BK.fmt(v2)) end
        else a.unequal = 0 end
        if a.stable >= 3 then
            a.stable = 0
            BK.take(); a.phase = "taken"
        end
    elseif a.phase == "taken" then
        if b.prize <= 0 then a.phase, a.nextAt = "bets", now + 4000; return end
        if not a.pull then
            b.seats = { { netid = b.id1, name = b.n1 ~= "nil" and b.n1 or "P1" }, { netid = b.id2, name = b.n2 ~= "nil" and b.n2 or "P2" } }
        end
        b.n1, b.n2 = seatName(1), seatName(2)
        a.score, a.breaks = { 0, 0 }, { 0, 0 }
        a.asking, a.answer, a.extra, a.pending = nil, nil, false, nil
        a.phase = "bj"                                           -- same round loop for BTK and BJ
        startBreak({ 1, 2 })
    elseif a.phase == "bj" then
        if a.pending then
            local who = a.pending
            a.pending = nil
            startBreak(who)
            return
        end
        if a.asking then                                          -- answered, or time is up (counts as stop)
            local lead = a.asking
            a.asking = nil
            if a.answer == "go" then BK.later({ lead })
            else
                notify("P" .. lead .. " stops on " .. a.score[lead] .. ". " .. BK.autoLabel(3 - lead) .. " has to break")
                BK.later({ 3 - lead })
            end
            return
        end
        if not breakDone(now) then return end
        a.ready = false
        for _, i in ipairs(a.who) do
            local p2 = btkPositions()
            local tiles = cfg.BTKMode == 2 and breakTiles(i) or (i == 1 and p2.p1 or p2.p2)
            local old = a.score[i]
            a.score[i] = BK.gemsAt(tiles)
            if a.score[i] - old <= 0 then notify("P" .. i .. ": the chandelier broke but no gems came out") end
            a.breaks[i] = a.breaks[i] + 1
        end
        if cfg.BTKMode == 2 and not a.extra then
            notify(string.format("P1 R%d: %d - P2 R%d: %d", a.breaks[1], a.score[1], a.breaks[2], a.score[2]))
        else
            notify(seatName(1) .. " " .. a.score[1] .. " - " .. seatName(2) .. " " .. a.score[2])
        end
        BK.worldLog(string.format("Gems out: %s %d (break %d) - %s %d (break %d)", seatName(1), a.score[1], a.breaks[1], seatName(2), a.score[2], a.breaks[2]))
        afterBreak(now)
    elseif a.phase == "dropping" then
        if b.prize == 0 and (b.p1 or 0) == 0 then
            a.phase = "start"
        else BK.autoStop("`cThe drop did not finish. Auto host paused, check your backpack.") end
    end
end

-- ---- Manual hosting: turns, gem checks and ties (BJ: 1 tile, up to 3 rounds each)
function BK.match()
    local b = S.btk
    b.m = b.m or { score = { 0, 0 }, rounds = { 0, 0 }, next = { 1, 2 } }
    return b.m
end
function BK.roundLabel(m, i)
    if m.tie then return "P" .. i .. " TIE BREAKER" end
    local r = m.rounds[i] + 1
    return "P" .. i .. " R" .. r .. (r == 3 and " (LAST ROUND)" or "")
end
function BK.place(who)
    local b, m = S.btk, BK.match()
    if b.busy or m.pending then return end
    if b.ch.active then chandStop() end
    if itemCount(CHAND_ID) < #who then notify("`cNot enough chandeliers in your inventory."); return end
    local steps = { BK.centerStep() }
    for _, i in ipairs(who) do
        local t = breakTiles(i)[1]
        if not t then notify("`cSet the break tile for P" .. i .. " first."); return end
        steps[#steps + 1] = function()
            if chandTileEmpty(t) then
                SendPacketRaw(false, { type = 3, value = CHAND_ID, px = t.x, py = t.y, x = t.x * 32, y = t.y * 32 })
            end
            return 600
        end
    end
    steps[#steps + 1] = function()
        local names = {}
        for _, i in ipairs(who) do
            if chandTileEmpty(breakTiles(i)[1]) then
                notify("`cP" .. i .. " chandelier did not place. Press Chandeliers again."); return "stop"
            end
            names[#names + 1] = BK.roundLabel(m, i)
        end
        m.pending, m.next = who, nil
        notify(table.concat(names, " and ") .. ": break now")
        return 0
    end
    BK.run("Chandeliers", steps)
end
function BK.manualNext()
    local b = S.btk
    if b.auto.on then notify("`cAuto host is running."); return end
    if (b.prize or 0) <= 0 then notify("`cTake the bets first."); return end
    if b.winner then notify("`cWe have a winner, drop the prize."); return end
    local m = BK.match()
    if m.pending then notify("`cCheck the gems for this round first."); return end
    if m.ask then BK.place({ m.ask }); return end          -- asked player said go
    BK.place(m.next or { 1, 2 })
end
function BK.stand()
    local b = S.btk
    local m = b.m
    if b.busy or not m or not m.ask then notify("`cNobody is being asked to stop or go."); return end
    local i = m.ask
    m.ask, m.next = nil, { 3 - i }
    notify("P" .. i .. " stops on " .. m.score[i] .. ". " .. BK.roundLabel(m, 3 - i) .. " has to break")
end
function BK.winRound(i)
    local b, m = S.btk, S.btk.m
    b.winner = i == 1 and "Left" or "Right"
    m.next, m.ask = nil, nil
    notify("P" .. i .. " wins " .. m.score[i] .. " vs " .. m.score[3 - i] .. ". Drop the prize")
    local nm = i == 1 and b.n1 or b.n2
    OUT.sendRaw("`2WINNER: " .. ((nm and nm ~= "nil") and OUT.name(nm) or ("P" .. i)) .. "`w")
    BK.worldLog(string.format("Gems counted: P1 %d - P2 %d => P%d wins", m.score[1], m.score[2], i))
end
function BK.tieRound()
    local b, m = S.btk, S.btk.m
    m.tie, m.next, m.ask = true, { 1, 2 }, nil
    notify("Draw " .. m.score[1] .. " - " .. m.score[2] .. ". 1 more chandelier each")
    queueJob(2500, function()
        if S.btk.m == m and (b.prize or 0) > 0 and not m.pending and not b.winner then BK.place({ 1, 2 }) end
    end)
end
function BK.judge(who)
    local m = S.btk.m
    local s1, s2 = m.score[1], m.score[2]
    if cfg.BTKMode == 1 then
        if s1 == s2 then BK.tieRound() else BK.winRound(s1 > s2 and 1 or 2) end
        return
    end
    if m.tie or s1 == 21 or s2 == 21 or s1 > 21 or s2 > 21 then
        local w = closest(s1, s2)
        if w then BK.winRound(w) else BK.tieRound() end
        return
    end
    local next
    if s1 == s2 then
        if #who == 2 then
            if m.rounds[1] < 3 then next = { 1, 2 } end
        else
            local i = who[1]
            if m.rounds[i] < 3 then next = { i } elseif m.rounds[3 - i] < 3 then next = { 3 - i } end
        end
        if not next then BK.tieRound(); return end
    else
        local lead = s1 > s2 and 1 or 2
        local trail = 3 - lead
        if m.rounds[trail] >= 3 then BK.winRound(lead); return end
        if (#who == 2 or who[1] == lead) and m.rounds[lead] < 3 then
            m.ask, m.next = lead, nil
            notify("P" .. lead .. " (" .. m.score[lead] .. "): stop or go?")
            return
        end
        next = { trail }
    end
    m.next = next
    local names = {}
    for _, i in ipairs(next) do names[#names + 1] = BK.roundLabel(m, i) end
    if s1 == s2 and #next == 2 then                       -- draw with rounds left: place both again by itself
        notify("Draw " .. s1 .. " - " .. s2 .. ". 1 more chandelier each")
        local b = S.btk
        queueJob(2500, function()
            if b.m == m and (b.prize or 0) > 0 and not m.pending and not b.winner then BK.place({ 1, 2 }) end
        end)
        return
    end
    notify(table.concat(names, " and ") .. " next")
end
function BK.check()
    local b, p = S.btk, btkPositions()
    if b.auto.on then notify("`cAuto host is running."); return end
    if b.busy then notify("`cWait for the running action to finish first."); return end
    if (b.prize or 0) <= 0 then notify("`cTake the bets first, no round is running."); return end
    if b.winner then notify("`cAlready checked, drop the prize."); return end
    local m = BK.match()
    local bj = cfg.BTKMode == 2
    local who = m.pending
    if (bj or m.tie) and not who then notify("`cPress Chandeliers first."); return end
    who = who or { 1, 2 }
    for _, i in ipairs(who) do
        for _, t in ipairs(breakTiles(i)) do
            if not chandTileEmpty(t) then notify("`cWait, P" .. i .. " has not broken yet."); return end
        end
    end
    local s1 = BK.gemsAt(bj and { breakTiles(1)[1] } or p.p1)
    local s2 = BK.gemsAt(bj and { breakTiles(2)[1] } or p.p2)
    local now, zero = Script.GetTime(), false
    for _, i in ipairs(who) do if (i == 1 and s1 or s2) - m.score[i] <= 0 then zero = true end end
    if zero then                                             -- broken but nothing new: wait for late gems, then accept 0
        m.zeroAt = m.zeroAt or now
        if now - m.zeroAt < 4000 then notify("`cNo new gems yet. Press Check gems again in a few seconds."); return end
    end
    m.zeroAt = nil
    if b.ch.active then chandStop() end
    m.score = { s1, s2 }
    if not m.tie then for _, i in ipairs(who) do m.rounds[i] = m.rounds[i] + 1 end end
    m.pending = nil
    if bj and not m.tie then
        notify(string.format("P1 R%d: %d - P2 R%d: %d", m.rounds[1], s1, m.rounds[2], s2))
    else
        notify(string.format("P1 %d - P2 %d", s1, s2))
    end
    BK.judge(who)
end

-- ---- Gem Pop: shows the gem count when gems drop off a punched chandelier
local GP = { last = {}, changedAt = {}, announced = {}, nextAt = 0, SETTLE = 600 }

-- Every gem lying anywhere in the world (fallback when no break tiles are set).
function GP.allGems()
    local total = 0
    for _, o in ipairs(objectsList()) do
        if o.id == 112 then total = total + (tonumber(o.amount) or 0) end
    end
    return total
end

-- Groups to watch: Left / Right break tiles of the current room, else all gems.
function GP.groups()
    local p, g = btkPositions(), {}
    if #p.p1 > 0 then g[#g + 1] = { name = "Left",  tiles = p.p1 } end
    if #p.p2 > 0 then g[#g + 1] = { name = "Right", tiles = p.p2 } end
    if #g == 0 then g[1] = { name = "Gems", all = true } end
    return g
end

function GP.pop(name, total)
    -- 1) pops over your avatar, like the number in the video
    local me = localPlayer()
    if me and me.netid then
        pcall(SendVariantList, { [0] = "OnTalkBubble", [1] = me.netid,
            [2] = "`5" .. name .. ": `6" .. total .. " `5gems", [3] = 0, [4] = 1 })
    end
    -- 2) says it in chat (public, throttled by the announcer)
    local extra = ""
    if cfg.BTKMode == 2 and name ~= "Gems" then       -- BJ: point out 21 / bust
        if total == 21 then extra = " - 21!" elseif total > 21 then extra = " - over 21" end
    end
    notify(name .. ": " .. total .. " gems" .. extra)
end

function GP.tick(now)
    if not cfg.GemPop or not S.authorized or now < GP.nextAt then return end
    GP.nextAt = now + 150
    for _, g in ipairs(GP.groups()) do
        local key = g.name
        local total = g.all and GP.allGems() or BK.gemsAt(g.tiles)
        local prev = GP.last[key] or 0
        if total ~= prev then GP.last[key], GP.changedAt[key] = total, now end
        local shown = GP.announced[key] or 0
        if total == 0 then
            GP.announced[key] = 0                         -- pile gone: next drop counts fresh
        elseif total < shown then
            GP.announced[key] = total                     -- some picked up: stay quiet
        elseif total > shown and now - (GP.changedAt[key] or now) >= GP.SETTLE then
            GP.announced[key] = total                     -- count stopped growing: pop it
            GP.pop(key, total)
        end
    end
end

registerCommand("gempop", "/gempop", "Toggle the gem count pop-up / chat line.", function()
    Config.set("GemPop", not cfg.GemPop)
    GP.last, GP.announced, GP.changedAt = {}, {}, {}
    notify((cfg.GemPop and "Enabled" or "Disabled") .. " Gem Pop")
end)

local function btkCmds(fn, name, desc)
    registerCommand("btk" .. name, "/btk" .. name, desc, fn)
    registerCommand("bj" .. name,  "/bj" .. name,  desc .. " (BJ alias)", fn)
end
btkCmds(function() if S.btk.auto.on or S.btk.busy then notify("`cStop the auto host first."); return end Config.set("BTKMode", cfg.BTKMode == 1 and 2 or 1); S.btk.m = nil; notify("Enabled " .. (cfg.BTKMode == 2 and "BJ" or "BTK") .. " Mode") end, "", "Switch game mode (BTK / BJ).")
btkCmds(BK.take,   "bet",    "Take bets and calculate tax.")
btkCmds(BK.check,  "gems",   "Check gems and announce the winner.")
btkCmds(BK.drop,  "drop",   "Drop prize and tax, reset the round.")
btkCmds(function() btkAddBreak(1) end, "posbreak1", "Add your tile to Break P1 (up to 3 tiles).")
btkCmds(function() btkAddBreak(2) end, "posbreak2", "Add your tile to Break P2 (up to 3 tiles).")
btkCmds(function() btkClearBreak(1) end, "clearbreak1", "Clear the Break P1 tiles.")
btkCmds(function() btkClearBreak(2) end, "clearbreak2", "Clear the Break P2 tiles.")
btkCmds(function() BK.listClear("BTKBet1List", "Bet P1") end, "clearbet1", "Clear the Bet P1 tiles.")
btkCmds(function() BK.listClear("BTKBet2List", "Bet P2") end, "clearbet2", "Clear the Bet P2 tiles.")
btkCmds(function() BK.listClear("BTKTaxList", "Tax") end, "cleartax", "Clear the tax tiles.")
btkCmds(function() if cfg.BTKMode == 2 or (S.btk.m and S.btk.m.tie) then BK.manualNext() elseif S.btk.ch.active then chandStop("stopped by you.") else chandStart() end end, "chand", "BJ: place for whoever is next. BTK: start or stop chandeliers.")
btkCmds(function() BK.stand() end, "stand", "BJ: the asked player stops.")
btkCmds(function() BK.exportWorld() end, "export", "Print this world's layout as a BK.PRESETS line.")
btkCmds(function() BK.restore(nil); BK.saveWorld(); notify("Layout of " .. tostring(S.btk.world) .. " cleared") end, "clearworld", "Forget this world's BTK layout.")
btkCmds(function() BK.resetRound() end, "reset", "Forget the current round (bets stay in your backpack, nothing is dropped).")
for cmd, label in pairs({ center = "Host Center", posbet1 = "Bet P1", posbet2 = "Bet P2",
    postax = "Tax Tile", mag = "Magplant (Top)" }) do
    btkCmds(function() btkSetHere(label) end, cmd, "Add/set '" .. label .. "' to YOUR current tile.")
end
btkCmds(function() if S.btk.auto.on then BK.autoStop() else BK.autoStart(false) end end, "auto", "AUTO HOST: takes bets, runs the round and drops the prize by itself, round after round -- you still pull players in yourself.")
btkCmds(function() if S.btk.auto.on then BK.autoStop() else BK.autoStart(true) end end, "autofull", "FULL AUTO HOST: pulls players in, takes bets, runs the round and drops the prize, on its own, round after round.")
registerCommand("blue",  "/blue",  "Convert a Black Gem Lock into Blue Gem Locks.", function() sendDialogReturn("dialog_name|info_box\nbuttonClicked|make_bluegl") end)
registerCommand("black", "/black", "Convert 100 Blue Gem Locks into a Black Gem Lock.", function() sendDialogReturn("dialog_name|info_box\nbuttonClicked|make_bgl") end)

-- ---- Auto CV (ported from the previous Shift script)
-- Converts every full stack of 100 upward: 100 WL -> DL, 100 DL -> BGL (needs a Telephone), 100 BGL -> Black Gem Lock.
function BK.cvStep(st)
    return function()
        if st.stop then return 0 end
        local src
        for _, id in ipairs({ BTK_WL, BTK_DL, BTK_BLUE }) do
            if itemCount(id) >= 100 then src = id; break end
        end
        if not src then st.stop = true; return 0 end
        local phone
        if src == BTK_DL then
            local phoneAt, noPhone = BK.phoneInfo()
            if noPhone then say("`4No telephone nearby to convert DL."); st.stop = true; return 0 end
            phone = phoneAt
        end
        local have = itemCount(src)
        BK.compressSend(src, phone)
        st.did = true
        say("`2Converted 100 " .. BK.NAMES[src] .. " up one step")
        return { untilFn = function() return itemCount(src) < have end, timeout = 2500, after = 400,
                 finish = function() if itemCount(src) >= have then st.stop = true end end }
    end
end
function BK.runCV(silent)
    if S.cvBusy then return end
    local b = S.btk
    if b.busy or S.cmdBusy then
        if not silent then say("`4Wait for the running host action to finish first.") end
        return
    end
    S.cvBusy = true
    local st, steps = { stop = false, did = false }, {}
    for _ = 1, 10 do steps[#steps + 1] = BK.cvStep(st) end
    runSeq(steps, function()
        S.cvBusy = false
        TEL.autoUntil = Script.GetTime() + 1500        -- hide the late telephone result dialog too
        if not silent and not st.did then say("Nothing to convert.") end
    end)
end
-- Called for every console line: a "Collected ... lock" line starts a silent conversion.
function BK.autoCV(text)
    local lower = stripColor(text):lower()
    if lower:find("<", 1, true) or not lower:find("collected", 1, true) then return end   -- player chat never counts
    if not (lower:find("world lock", 1, true) or lower:find("diamond lock", 1, true)
        or lower:find("blue gem lock", 1, true) or lower:find("black gem lock", 1, true)) then return end
    if S.cvBusy or S.cvPending then return end
    S.cvPending = true
    local function try()                                  -- wait for the running host action, then convert
        local b = S.btk
        if b.busy or S.cmdBusy or S.cvBusy or Script.GetTime() < (b.quietUntil or 0) then queueJob(300, try); return end
        S.cvPending = false
        BK.runCV(true)
    end
    queueJob(400, try)                                    -- let the other Collected lines arrive first
end
registerCommand("cv", "/cv", "Convert your locks upward now.", function() BK.runCV(false) end)
registerCommand("autocv", "/autocv", "Convert locks automatically when you collect them.", function()
    Config.set("AutoCV", not cfg.AutoCV)
    say("Auto convert: " .. (cfg.AutoCV and "`2ON" or "`4OFF"))
end)
registerCommand("dw",  "/dw <qty>",  "Drop World Locks.",     function(a) dropLock(lockByKey("wl"), a) end)
registerCommand("dd",  "/dd <qty>",  "Drop Diamond Locks.",   function(a) dropLock(lockByKey("dl"), a) end)
registerCommand("db",  "/db <qty>",  "Drop Blue Gem Locks.",  function(a) dropLock(lockByKey("bgl"), a) end)
registerCommand("dbl", "/dbl <qty>", "Drop Black Gem Locks.", function(a) dropLock(lockByKey("blk"), a) end)

local function numberSetting(name, key, desc)
    btkCmds(function(a)
        if tonumber(a) then Config.set(key, a) end
        say(desc .. ": `2" .. cfg[key])
    end, name, desc .. ".")
end
numberSetting("stopwait", "BTKStopWait", "Seconds to say stop / go")

for i = 1, 2 do
    btkCmds(function()
        local x, y = tilePosAny()
        if not x then return end
        Config.set("BTKSpot" .. i .. "X", x); Config.set("BTKSpot" .. i .. "Y", y)
        BK.saveWorld()
        notify("Pull spot P" .. i .. " set to (" .. x .. ", " .. y .. ")")
    end, "spot" .. i, "Set the P" .. i .. " pull spot to YOUR tile.")
end
btkCmds(function(a)
    if trim(a) ~= "" then Config.set("BTKJoinWord", trim(a)) end
    say("Join word: `2" .. cfg.BTKJoinWord)
end, "joinword", "Set the word players type to join.")
btkCmds(function()
    if S.btk.auto.on and S.btk.auto.phase == "bets" then S.btk.seats = {}; notify("Seats cleared") end
end, "kick", "Free both seats (only while waiting for bets).")

local function showMenu()
    local d = { "add_label_with_icon|big|`4Shift `wBTK / BJ|left|340|",
        "add_textbox|`wMode: `2" .. (cfg.BTKMode == 2 and "BJ" or "BTK") .. "  `wAuto: `2" .. (S.btk.auto.on and "ON" or "OFF") .. "|left|",
        "add_textbox|" .. BK.setupText():gsub("\n", " ") .. "|left|", "add_spacer|small|" }
    for _, e in ipairs({ { "bet", "Take bets" }, { "gems", "Check gems" }, { "drop", "Drop prize" }, { "auto", "Full auto host" },
        { "autofull", "Full Auto Host" },
        { "chand", "Chandeliers" }, { "stand", "Player stops (BJ)" }, { "", "Switch BTK / BJ" }, { "reset", "Reset round" } }) do
        d[#d + 1] = "add_button|btk" .. e[1] .. "|`w" .. e[2] .. "|noflags|0|0|"
    end
    d[#d + 1] = "add_quick_exit|"
    d[#d + 1] = "end_dialog|shiftbtk|Close||"
    pcall(Client.ShowDialog, table.concat(d, "\n"))
end
registerCommand("menu", "/menu", "Open the BTK menu.", showMenu)
registerCommand("shift", "/shift", "Open the BTK menu.", showMenu)
registerCommand("proxy", "/proxy", "Open the BTK menu.", showMenu)
registerCommand("unload", "/unload", "Stop the script.", function() S.unloaded = true end)
registerCommand("btkroom", "/btkroom", "Switch room (/btkroom 2).", function(a) BK.setRoom(a) end)
registerCommand("xy", "/xy", "Toggle the on-screen tile (x, y) readout.", function()
    S.showXY = not S.showXY
    if not S.showXY then overlay("") end
    notify((S.showXY and "Showing" or "Hiding") .. " live XY")
end)
registerCommand("wrp", "/wrp", "Toggle Wrench Pull.", function()
    Config.set("WrenchMode", cfg.WrenchMode == 1 and 0 or 1)
    notify((cfg.WrenchMode == 1 and "Enabled" or "Disabled") .. " Wrench Pull")
end)
registerCommand("bw", "/bw", "Toggle Body Wrench (a touch on their body counts too).", function()
    Config.set("BodyWrench", not cfg.BodyWrench)
    notify((cfg.BodyWrench and "Enabled" or "Disabled") .. " Body Wrench")
end)
registerCommand("btkhelp", "/btkhelp", "Show the command list.", function()
    local lines = { "add_label_with_icon|big|`4BTK `wCommands|left|32|" }
    for _, c in ipairs(commandList) do
        if not c.name:match("^bj") then lines[#lines + 1] = "add_smalltext|`b" .. c.usage:gsub("|", "/") .. " `w- " .. c.desc:gsub("|", "/") .. "|" end
    end
    lines[#lines + 1] = "end_dialog|btkhelp|Close||"
    pcall(Client.ShowDialog, table.concat(lines, "\n"))
end)

local function banCheck(netid, uid)
    netid, uid = tonumber(netid), tonumber(uid)
    if not netid or not uid then return end
    local me = localPlayer()
    if me and (tonumber(me.netid) == netid or tonumber(me.userid or me.userID) == uid) then return end
    local reason = BL.getReason(uid)
    if not reason then return end
    local now = Script.GetTime()
    if BL.banSent[netid] and now - BL.banSent[netid] < 10000 then return end
    BL.banSent[netid] = now
    queueJob(300, function()
        sendDialogReturn("dialog_name|popup\nnetID|" .. netid .. "|\nbuttonClicked|world_ban")
        pcall(SendPacket, 2, "action|input\n|text|Banned blacklisted UID " .. tostring(uid) .. " (" .. stripColor(reason):sub(1, 60) .. ").")
        BK.logEvent("Banned UID " .. tostring(uid) .. " (netid " .. tostring(netid) .. ") - " .. tostring(reason))
    end)
end

local function banScan()
    local ok, list = pcall(Client.GetPlayers)
    if not ok or type(list) ~= "table" then return end
    local present = {}
    for _, pl in ipairs(list) do
        if type(pl) == "table" then
            local netid = tonumber(pl.netid or pl.netID)
            local uid = tonumber(pl.userid or pl.userID or pl.uid)
            if netid then
                present[netid] = true
                local reason = uid and BL.getReason(uid) or nil
                if not BL.tracked[netid] then
                    BL.tracked[netid] = {
                        uid = uid,
                        name = tostring(pl.growid or pl.growID or pl.name or "Unknown"),
                        flagged = reason ~= nil,
                    }
                    BK.trackPlayer("JOIN", pl, reason and ("BLACKLISTED: " .. reason) or "Not flagged", "Player detected in current world")
                    if reason then
                        BK.logEvent("BLACKLIST MATCH: " .. tostring(pl.name or "Unknown") .. " UID " .. tostring(uid) .. " - " .. reason)
                    end
                elseif reason and not BL.tracked[netid].flagged then
                    BL.tracked[netid].flagged = true
                    BK.logEvent("BLACKLIST MATCH (IN-WORLD): " .. tostring(pl.name or "Unknown") .. " UID " .. tostring(uid) .. " - " .. reason)
                end
            end
            banCheck(netid, uid)
        end
    end
    for netid, old in pairs(BL.tracked) do
        if not present[netid] then
            local pseudo = { netid = netid, userid = old.uid, name = old.name }
            local wasBanned = old.uid and BL.getReason(old.uid) or nil
            BK.trackPlayer("LEAVE", pseudo, wasBanned and ("Blacklisted: " .. wasBanned) or "Not flagged", "Player no longer present in current world")
            BL.tracked[netid] = nil
        end
    end
end

function BL.sync(manual)
    if BL.syncing then return end
    BL.syncing = true
    local url = "https://api.github.com/repos/" .. BL.repo .. "/contents/" .. BL.path .. "?ref=" .. BL.branch
    local headers = {
        ["Accept"] = "application/vnd.github.raw+json",
        ["User-Agent"] = "ShiftProxy-BTK",
    }
    local ok, resp = pcall(MakeRequest, url, "GET", headers, "", 8000)
    BL.syncing = false
    if not ok or type(resp) ~= "table" then
        addLog("Errors", "GitHub blacklist sync failed (transport error)")
        if manual then say("`4GitHub blacklist sync failed (transport error).") end
        return
    end
    if resp.status == 200 and type(resp.content) == "string" then
        BL.remote = BL.parseJson(resp.content)
        BL.lastSync = clockUTC() .. " UTC"
        if manual then say("`2Synced blacklist from GitHub (`w" .. BL.count() .. " `2active UIDs).") end
        pcall(banScan)
    elseif resp.status == 404 then
        BL.remote = {}
        BL.lastSync = clockUTC() .. " UTC"
        if manual then say("`cNo blacklist.json found in " .. BL.repo .. " yet.") end
    else
        addLog("Errors", "GitHub blacklist sync HTTP " .. tostring(resp.status))
        if manual then say("`4GitHub blacklist sync failed (HTTP " .. tostring(resp.status) .. ").") end
    end
end

local function cmdBanUid(args)
    local uidStr, reason = trim(args):match("^(%d+)%s*(.*)$")
    local uid = tonumber(uidStr)
    if not uid or uid <= 0 then
        say("`4Usage: /btkban <uid> [reason]")
        return
    end
    reason = trim(reason) ~= "" and trim(reason) or "Manual session ban"
    BL.hidden[uid] = nil
    BL.runtime[uid] = reason
    say("`2Added UID `w" .. uid .. " `2to session blacklist: `w" .. reason)
    BK.logEvent("Session blacklist added UID " .. uid .. " - " .. reason)
    queueJob(0, banScan)
end

local function cmdUnbanUid(args)
    local uid = tonumber(trim(args):match("^(%d+)"))
    if not uid or uid <= 0 then
        say("`4Usage: /btkunban <uid>")
        return
    end
    local had = BL.getReason(uid)
    BL.runtime[uid] = nil
    BL.remote[uid] = nil
    BL.static[uid] = nil
    BL.hidden[uid] = true
    if had then
        say("`2Removed UID `w" .. uid .. " `2from active blacklist.")
        BK.logEvent("Session blacklist removed UID " .. uid)
    else
        say("`cUID `w" .. uid .. " `cwas not on the active blacklist.")
    end
end

local function cmdListBans()
    local items = {}
    local seen = {}
    for _, tbl in ipairs({ { "Session", BL.runtime }, { "GitHub", BL.remote }, { "Static", BL.static } }) do
        for uid, reason in pairs(tbl[2]) do
            if not BL.hidden[uid] and not seen[uid] then
                seen[uid] = true
                items[#items + 1] = { uid = uid, src = tbl[1], reason = reason }
            end
        end
    end
    table.sort(items, function(a, b) return a.uid < b.uid end)
    if #items == 0 then
        say("Active blacklist is empty.")
        return
    end
    say("`2Active Blacklist (`w" .. #items .. "`2):")
    for _, e in ipairs(items) do
        say("`w- `b" .. e.uid .. " `w[" .. e.src .. "]: `o" .. e.reason)
    end
end

registerCommand("btkban",       "/btkban <uid> [reason]",   "World-ban a UID for this session.", cmdBanUid)
registerCommand("uidban",       "/uidban <uid> [reason]",   "World-ban a UID for this session.", cmdBanUid)
registerCommand("btkunban",     "/btkunban <uid>",          "Remove a UID from the active blacklist.", cmdUnbanUid)
registerCommand("uidunban",     "/uidunban <uid>",          "Remove a UID from the active blacklist.", cmdUnbanUid)
registerCommand("btkbans",      "/btkbans",                 "List all active blacklisted UIDs.", cmdListBans)
registerCommand("btkblacklist", "/btkblacklist",            "List all active blacklisted UIDs.", cmdListBans)
registerCommand("uidbans",      "/uidbans",                 "List all active blacklisted UIDs.", cmdListBans)
registerCommand("btksync",      "/btksync",                 "Sync blacklist from GitHub now.", function() queueJob(0, function() BL.sync(true) end) end)
registerCommand("uidsync",      "/uidsync",                 "Sync blacklist from GitHub now.", function() queueJob(0, function() BL.sync(true) end) end)

-- IMGUI PANEL (CGT UI). /imgui shows or hides it.
local WIN = "shift_btk_win"
local ui = { handlers = {}, live = {}, seq = 0, shown = true, last = 0 }
local function ctl(kind, props, onEvent)
    ui.seq = ui.seq + 1
    local id = "btk_c" .. ui.seq
    props.parent = WIN
    UI.Create(kind, id, props)
    if onEvent then ui.handlers[id] = onEvent end
    return id
end
local function button(text, cmd)
    ctl("button", { text = text, width = 260 }, function(event)
        if event == "click" then queueJob(0, function() commands[cmd]("") end) end
    end)
end
local function input(text, key)
    ctl("input", { text = text, value = tostring(cfg[key]) }, function(event, value)
        if event == "change" and trim(tostring(value)) ~= "" then Config.set(key, trim(tostring(value))) end
    end)
end
local function live(fn) ui.live[ctl("text", { text = fn() })] = fn end

local function buildUI()
    UI.Window(WIN, { title = "SHIFT  |  BTK / BJ", x = 20, y = 70, width = 440, height = 460 })
    ctl("combo", { text = "Mode", items = "BTK|BJ", value = cfg.BTKMode }, function(event, value)
        if event == "change" then
            if S.btk.auto.on or S.btk.busy then say("`4Stop the auto host before switching mode.")
            else Config.set("BTKMode", math.floor(tonumber(value) or 1)) end
        end
    end)
    live(function() return "World: " .. (BK.rawWorld() or "?") .. (BK.rawWorld() == "BTK11" and ("  Room " .. S.btk.room .. " (auto-detected from where you stand)") or "  `4(locked out)") end)
    ctl("input", { text = "Jump to room #", value = tostring(S.btk.room) }, function(event, value)
        if event == "change" then BK.setRoom(value) end
    end)
    live(function() return "Auto host: " .. (S.btk.auto.on and ("RUNNING (" .. S.btk.auto.phase .. ")") or "off") end)
    live(function()
        local a, b = S.btk.auto, S.btk.seats
        local function seat(i)
            return (b[i] and b[i].name or "empty") .. (a.score and (" " .. a.score[i]) or "")
        end
        return "P1: " .. seat(1) .. "   P2: " .. seat(2)
    end)
    live(function() return "Prize: " .. BK.fmt(S.btk.prize or 0) .. "   Winner: " .. tostring(S.btk.winner or "-") end)
    button("Start / stop AUTO HOST (no pulling)", "btkauto")
    button("Start / stop FULL AUTO HOST (pulls players)", "btkautofull")
    button("Free both seats", "btkkick")
    ctl("separator", {})
    button("Set P1 pull spot (my tile)", "btkspot1")
    button("Set P2 pull spot (my tile)", "btkspot2")
    live(function()
        return BK.setupText() .. "\nPull P1: (" .. cfg.BTKSpot1X .. "," .. cfg.BTKSpot1Y .. ")  P2: (" .. cfg.BTKSpot2X .. "," .. cfg.BTKSpot2Y .. ")"
    end)
    ctl("separator", {})
    button("Take bets", "btkbet")
    button("Chandeliers on / off", "btkchand")
    button("Buy 250 Chandeliers (SHOPY)", "buychand")
    button("Player stops (BJ)", "btkstand")
    button("Check gems", "btkgems")
    button("Drop prize", "btkdrop")
    button("Reset round", "btkreset")
    ctl("separator", {})
    live(function() return "Wrench Pull: " .. (cfg.WrenchMode == 1 and "ON" or "off") .. "   Body Wrench: " .. (cfg.BodyWrench and "ON" or "off") end)
    button("Toggle Wrench Pull", "wrp")
    button("Toggle Body Wrench", "bw")
    live(function() return "Auto CV: " .. (cfg.AutoCV and "ON" or "off") end)
    button("Toggle Auto CV", "autocv")
    live(function() return "Gem Pop: " .. (cfg.GemPop and "ON" or "off") end)
    button("Toggle Gem Pop", "gempop")
    button("Convert locks now", "cv")
    ctl("separator", {})
    live(function() return "Blacklisted UIDs: " .. BL.count() .. (BL.lastSync and ("  (synced " .. BL.lastSync .. ")") or "") end)
    button("Sync Blacklist (GitHub)", "btksync")
    ctl("separator", {})
    input("Join word", "BTKJoinWord")
    input("Seconds to say stop/go", "BTKStopWait")
    live(function() return "Tax: " .. cfg.BTKTaxPct .. "%   Tax share: " .. cfg.BTKTaxShare .. "%" end)
    live(function() return "Break timeout: " .. cfg.BTKAutoTimeout .. "s   Telephone: " .. cfg.BTKPhone end)
end

local function updateUI()
    local now = Script.GetTime()
    if not ui.shown or now - ui.last < 500 then return end
    ui.last = now
    for id, fn in pairs(ui.live) do
        local good, text = pcall(fn)
        if good then UI.Set(id, { text = text }) end
    end
end

local function onUI(id, event, value)
    if id == WIN and event == "close" then ui.shown = false; return end
    local handler = ui.handlers[id]
    if handler then
        local good, err = pcall(handler, event, value)
        if not good then addLog("Errors", "UI: " .. tostring(err)) end
    end
end

registerCommand("imgui", "/imgui", "Show or hide the panel.", function()
    ui.shown = not ui.shown
    UI.Set(WIN, { visible = ui.shown })
end)

-- HOOKS
-- Wrench Pull: tap a player with the Wrench selected (/wrp on) to pull them, the same popup click as a
-- manual Pull button. /bw lets a touch on their BODY count too, not just the wrench-tool tap.
local WR = { DEDUPE = 600, ITEM = 32, REACH_SQ = 1280, seen = { packet = {}, body = {} } }
function WR.seenRecently(source, netid)
    local t = WR.seen[source][netid]
    return t ~= nil and (Script.GetTime() - t) < WR.DEDUPE
end
function WR.handle(netid, source)
    netid = tonumber(netid)
    if not netid or cfg.WrenchMode == 0 then return false end
    local me = localPlayer()
    if me and tonumber(me.netid) == netid then return false end      -- never act on yourself
    sendDialogReturn("dialog_name|popup\nnetID|" .. netid .. "|\nbuttonClicked|pull")
    WR.seen[source][netid] = Script.GetTime()
    return true
end
function WR.selected()
    local ok, info = pcall(GetPlayerInfo)
    return ok and type(info) == "table" and type(info.backpack) == "table" and tonumber(info.backpack.selected) == WR.ITEM
end
function WR.target(x, y)                                              -- nearest other player within reach, or nil
    if not x or not y then return nil end
    local me = localPlayer()
    local myId = me and tonumber(me.netid)
    if not myId then return nil end
    local ok, list = pcall(Client.GetPlayers)
    if not ok or type(list) ~= "table" then return nil end
    local best, bestD = nil, nil
    for _, pl in ipairs(list) do
        local id = type(pl) == "table" and tonumber(pl.netid) or nil
        local pp = type(pl) == "table" and pl.pos or nil
        local px, py = type(pp) == "table" and tonumber(pp.x), type(pp) == "table" and tonumber(pp.y)
        if id and px and py and id ~= myId then
            local d = (px - x) ^ 2 + (py - y) ^ 2
            if d <= WR.REACH_SQ and (not bestD or d < bestD) then best, bestD = id, d end
        end
    end
    return best
end
function WR.body(x, y)
    if cfg.WrenchMode == 0 or not cfg.BodyWrench or not WR.selected() then return false end
    local netid = WR.target(x, y)
    if not netid then return false end
    if WR.seenRecently("body", netid) or WR.seenRecently("packet", netid) then return true end
    return WR.handle(netid, "body")
end
local okT, tTypes = pcall(function() return Input.GetTypes() end)
WR.types = (okT and type(tTypes) == "table") and tTypes or nil
function WR.onInput(kind, sx, sy)
    if cfg.WrenchMode == 0 or not cfg.BodyWrench or not WR.types or kind ~= WR.types.PointerDown then return end
    sx, sy = tonumber(sx), tonumber(sy)
    if not sx or not sy then return end
    local ok, wx, wy = pcall(Client.ScreenToWorld, sx, sy)
    if ok and tonumber(wx) and tonumber(wy) then WR.body(tonumber(wx), tonumber(wy)) end
end

local function onSendPacket(kind, packet)
    if type(packet) ~= "string" then return false end
    local wnetid = packet:match("^action|wrench\n|netid|(%d+)$")
    if wnetid then
        if WR.seenRecently("body", tonumber(wnetid)) then return true end   -- Body Wrench already handled this tap
        if WR.handle(wnetid, "packet") then return true end
        return false
    end
    local name, args = packet:match("^action|input\n|text|/(%w+)%s*(.*)$")
    local lname = name and name:lower()
    -- BTK/BJ actions are panel-only, except blacklist management commands. Wrench Pull and Body Wrench keep theirs.
    local allowedBtkCmds = { btkban = true, btkunban = true, btkbans = true, btkblacklist = true, btksync = true }
    if lname and (lname:match("^btk") or lname:match("^bj")) and not allowedBtkCmds[lname] then return false end
    local fn = lname and commands[lname]
    if not fn then return false end
    local ok, err = pcall(fn, trim(args))
    if not ok then addLog("Errors", "/" .. name .. " failed: " .. tostring(err)) end
    return true
end

local function onSendPacketRaw(packet)
    if type(packet) == "table" and packet.type == 0 and tonumber(packet.x) and tonumber(packet.y) and (tonumber(packet.x) > 0 or tonumber(packet.y) > 0) then
        S.lastPos = { x = math.floor(packet.x / 32), y = math.floor(packet.y / 32) }
    end
    return false
end

-- ---- Buy Chandeliers: joins SHOPY, walks to the DigiVend (id 9268) at (113,145) and buys 250 Chandeliers (id 340)
local BUY = { world = "SHOPY", x = 113, y = 145, count = 250, item = CHAND_ID, active = false, gen = 0 }

function BUY.stop(msg)
    BUY.active, BUY.waiting, BUY.gen = false, false, BUY.gen + 1
    if msg then notify(msg) end
end

-- Answers the DigiVend dialog: echoes its hidden embed_data fields back, sets the amount and presses Buy.
function BUY.onDialog(d)
    if not BUY.active or not BUY.waiting or type(d) ~= "string" then return false end
    if not (d:find("vending", 1, true) or d:find("DigiVend", 1, true)) then return false end
    BUY.waiting = false
    addLog("General", "DigiVend dialog: " .. d:gsub("\n", " / "))
    local lines, seen = { "dialog_name|vending" }, {}
    for k, v in d:gmatch("embed_data|([^|\n]*)|([^\n]*)") do
        lines[#lines + 1] = k .. "|" .. v .. "|"; seen[k] = true
    end
    if not seen.tilex then lines[#lines + 1] = "tilex|" .. BUY.x .. "|" end
    if not seen.tiley then lines[#lines + 1] = "tiley|" .. BUY.y .. "|" end
    if not seen.expectitem then lines[#lines + 1] = "expectitem|" .. BUY.item end
    lines[#lines + 1] = (d:match("add_text_input|([^|\n]*)|") or "buycount") .. "|" .. BUY.count
    for name in d:gmatch("add_button|([^|\n]*)|") do
        local n = name:lower()
        if n:find("buy", 1, true) or n:find("purchase", 1, true) then lines[#lines + 1] = "buttonClicked|" .. name; break end
    end
    local body = table.concat(lines, "\n")
    BUY.state, BUY.at = "verify", Script.GetTime() + 2500
    queueJob(150, function()
        addLog("General", "DigiVend reply: " .. body:gsub("\n", " / "))
        sendDialogReturn(body)
    end)
    return true      -- hide the dialog on screen
end

function BUY.tick(gen)
    if gen ~= BUY.gen or not BUY.active then return end
    local now = Script.GetTime()
    local st = BUY.state
    if st == "join" then
        if BK.rawWorld() ~= BUY.world then
            pcall(SendPacket, 3, "action|join_request\nname|" .. BUY.world .. "\ninvitedWorld|0")
        end
        BUY.state, BUY.at, BUY.timeout = "wait_world", now + 1000, now + 25000
    elseif st == "wait_world" then
        if BK.rawWorld() == BUY.world and localPlayer() then BUY.state, BUY.at = "walk", now + 1500
        elseif now > BUY.timeout then return BUY.stop("`4Buy Chandeliers: could not enter " .. BUY.world .. ".") end
    elseif st == "walk" then
        local spots = { { BUY.x, BUY.y + 1 }, { BUY.x - 1, BUY.y }, { BUY.x + 1, BUY.y }, { BUY.x, BUY.y - 1 }, { BUY.x, BUY.y } }
        for _, t in ipairs(spots) do
            local okc, can = pcall(CheckPath, t[1], t[2])
            if okc and can then pcall(FindPath, t[1], t[2]); break end
        end
        BUY.state, BUY.at, BUY.timeout = "wait_walk", now + 500, now + 12000
    elseif st == "wait_walk" then
        local x, y = tilePosAny()
        if (x and math.abs(x - BUY.x) <= 3 and math.abs(y - BUY.y) <= 3) or now > BUY.timeout then
            BUY.state, BUY.at, BUY.tries = "punch", now + 300, 0
        end
    elseif st == "punch" then
        BUY.tries = BUY.tries + 1
        if BUY.tries > 3 then return BUY.stop("`4Buy Chandeliers: the DigiVend did not open. Check the coordinates and that you are in range.") end
        BUY.waiting = true
        local me = localPlayer()
        local px = me and tonumber(me.pos and me.pos.x) or BUY.x * 32
        local py = me and tonumber(me.pos and me.pos.y) or BUY.y * 32
        pcall(SendPacketRaw, false, { type = 3, value = 18, px = BUY.x, py = BUY.y, x = px, y = py })
        BUY.state, BUY.at = "punch", now + 2500          -- retried if no dialog arrives (BUY.onDialog moves on to "verify")
    elseif st == "verify" then
        local got = itemCount(BUY.item) - BUY.before
        if got > 0 then return BUY.stop("`2Bought `w" .. got .. " `2Chandeliers. You now have `w" .. itemCount(BUY.item) .. "`2.") end
        return BUY.stop("`4Buy Chandeliers: nothing was bought. Check that you have enough locks and that the machine has stock. See the General log for the dialog.")
    end
    queueJob(math.max(50, (BUY.at or now) - now), function() BUY.tick(gen) end)
end

function BUY.start()
    if BUY.active then return BUY.stop("Buy Chandeliers cancelled.") end
    if S.btk.auto.on or S.btk.busy or S.btk.ch.active then notify("`4Stop the auto host and chandelier manager first."); return end
    BUY.active, BUY.waiting, BUY.state, BUY.at = true, false, "join", 0
    BUY.gen, BUY.before = BUY.gen + 1, itemCount(BUY.item)
    notify("Buying " .. BUY.count .. " Chandeliers in " .. BUY.world .. "...")
    local gen = BUY.gen
    queueJob(0, function() BUY.tick(gen) end)
end

registerCommand("tracktest", "/tracktest", "Send a test message to the track webhook and show the result.", function()
    queueJob(0, function()
        local ok, why = postWebhook(BK.hook("track"), "[TRACK TEST] " .. os.date("%Y-%m-%d %H:%M:%S") .. " from " .. (BK.rawWorld() or "no world"))
        notify(ok and "`2Track webhook OK: test message sent." or ("`4Track webhook failed: " .. tostring(why)))
    end)
end)
registerCommand("buychand", "/buychand", "Go to SHOPY and buy 250 Chandeliers from the DigiVend at (113,145). Run again to cancel.", function() BUY.start() end)

local function onVariant(v)
    if type(v) ~= "table" then return false end
    local d = v[1]
    if v[0] == "OnSpawn" and type(d) == "string" then
        banCheck(d:match("netID|(%d+)"), d:match("userID|(%d+)"))
        return false
    end
    if v[0] == "OnTalkBubble" and type(v[2]) == "string" then
        local netid, message = v[1], v[2]
        queueJob(0, function() BK.onChat(netid, message) end)
        return false
    end
    if v[0] == "OnConsoleMessage" and type(d) == "string" then
        if cfg.AutoCV then BK.autoCV(d) end
        return false
    end
    if v[0] ~= "OnDialogRequest" or type(d) ~= "string" then return false end
    if BUY.onDialog(d) then return true end
    if S.btk.busy or S.cvBusy or Script.GetTime() < TEL.autoUntil then                                 -- conversions never pop their result dialogs
        for _, frag in ipairs(TEL.RESULT_DIALOGS) do if d:find(frag, 1, true) then return true end end
    end
    return false
end

local function onDialogResult(text)
    text = tostring(text)
    if not text:find("dialog_name|shiftbtk", 1, true) then return end
    local button = text:match("buttonClicked|(%w+)")
    if button and commands[button] then queueJob(100, function() commands[button]("") end) end
end

local function registerHook(event, name, fn)
    Script.Off(event, name)
    Script.On(event, name, fn)
    S.hooks[#S.hooks + 1] = { event = event, name = name }
end

S.authorized = true; SAY.console = false

registerHook("OnSendPacket", "shift_send", onSendPacket)
registerHook("OnInput", "shift_input", WR.onInput)
registerHook("OnSendPacketRaw", "shift_raw", onSendPacketRaw)
registerHook("OnVariant", "shift_var", onVariant)
registerHook("OnDialogResult", "shift_dlg", onDialogResult)
registerHook("OnWorldChanged", "shift_world", function(current) queueJob(0, function() BK.onWorld(current) end) end)
pcall(BK.onWorld)
buildUI()
registerHook("OnUI", "shift_ui", onUI)
queueJob(500, function() BL.sync(false) end)
say("`2Ready. `wType `b/menu `wto open the panel.")

while not S.unloaded do
    Sleep(50)
    local now = Script.GetTime()
    pcall(tilePos)
    local due, kept, n = {}, 0, #jobs
    for i = 1, n do
        local j = jobs[i]
        if now >= j.at then due[#due + 1] = j else kept = kept + 1; jobs[kept] = j end
    end
    for i = kept + 1, n do jobs[i] = nil end
    for _, job in ipairs(due) do
        local good, err = pcall(job.fn)
        if not good then addLog("Errors", "Queued action failed: " .. tostring(err)) end
    end
    pcall(OUT.pump)
    pcall(BK.autoTick, now)
    pcall(GP.tick, now)
    if now >= (S.nextRoomScan or 0) then S.nextRoomScan = now + 1000; pcall(autoDetectRoom, now) end
    pcall(showXYTick)
    pcall(updateUI)

    if now >= (S.nextBanScan or 0) then S.nextBanScan = no
