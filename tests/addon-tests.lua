-- Original Lua 5.1 tests. Mocks exercise addon contracts, not the WoW engine.
local sourceRoot = assert(arg[1], "Pass the addon source directory")
local tocPath = assert(arg[2], "Pass the actual addon TOC path")
sourceRoot = sourceRoot:gsub("\\", "/")
tocPath = tocPath:gsub("\\", "/")
assert(tocPath == sourceRoot .. "/ShutUpThrall.toc", "TOC must belong to the requested package")

local files, metadata = {}, {}
for line in io.lines(tocPath) do
    line = line:gsub("\r$", "")
    local key, value = line:match("^##%s*([^:]+):%s*(.-)%s*$")
    if key then
        metadata[key] = value
    else
        local file = line:match("^%s*([^#%s].-)%s*$")
        if file then
            assert(not file:find("..", 1, true) and not file:find(":", 1, true)
                and not file:match("^[/\\]"), "TOC path leaves addon package")
            assert(file:match("%.lua$"), "Unsupported TOC file type: " .. file)
            files[#files + 1] = file:gsub("\\", "/")
        end
    end
end
assert(metadata.SavedVariables == "ShutUpThrallDB", "Unexpected saved variable contract")
assert(#files == 4, "Unexpected runtime file count")
for _, file in ipairs(files) do
    assert(loadfile(sourceRoot .. "/" .. file), "Runtime source missing or invalid Lua 5.1")
end

local function equal(actual, expected, message)
    if actual ~= expected then
        error((message or "Values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
    end
end

local function contains(text, fragment)
    assert(type(text) == "string" and text:find(fragment, 1, true), "Expected text containing " .. fragment)
end

local function count(tbl)
    local total = 0
    for _ in pairs(tbl) do total = total + 1 end
    return total
end

local passed, failed = 0, 0
local function test(name, body)
    local ok, problem = xpcall(body, debug.traceback)
    if ok then
        passed = passed + 1
        io.write("PASS ", name, "\n")
    else
        failed = failed + 1
        io.write("FAIL ", name, "\n", problem, "\n")
    end
end

local function makeHost(options)
    options = options or {}
    local host = {
        frames = {}, filters = {}, messages = {}, muteCalls = {}, unmuteCalls = {}, soundMuteDepth = {},
        timers = {}, now = 100, addCalls = 0, removeCalls = 0, forbiddenCalls = 0,
        locale = options.locale or "enUS", api = {}, namespace = {},
    }
    local env = {}
    setmetatable(env, { __index = _G })
    env._G = env
    env.ShutUpThrallDB = options.saved
    env.SlashCmdList = {}
    env.GetLocale = function() return host.locale end
    env.GetTime = function() return host.now end
    env.GetTimePreciseSec = function() return host.now end
    env.GetBuildInfo = function() return "1.60.1", "71037", "Nov 19 2026", 16001 end
    env.UnitGUID = function(unit) return unit == "player" and "Player-1-12345" or nil end
    env.UnitName = function() return "TestPlayer" end
    env.GetZoneText = function() return "The Barrens" end
    env.GetSubZoneText = function() return "The Crossroads" end
    env.C_Map = { GetBestMapForUnit = function() return 1413 end }
    env.C_UnitAuras = { GetPlayerAuraBySpellID = function(id) return host.auras and host.auras[id] end }
    env.C_AddOns = { GetAddOnMetadata = function(_, key) return metadata[key] end }
    env.GetAddOnMetadata = env.C_AddOns.GetAddOnMetadata
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, message) host.messages[#host.messages + 1] = message end }
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        host.messages[#host.messages + 1] = table.concat(parts, " ")
    end
    host.secret = setmetatable({}, {
        __index = function() error("restricted value indexed") end,
        __tostring = function() error("restricted value formatted") end,
        __concat = function() error("restricted value concatenated") end,
    })
    env.canaccessvalue = function(value) return not rawequal(value, host.secret) end
    env.issecretvalue = function(value) return rawequal(value, host.secret) end
    if options.noGuard then env.canaccessvalue, env.issecretvalue = nil, nil end
    if options.secretGuardOnly then env.canaccessvalue = nil end
    local function addFilter(event, callback)
        host.addCalls = host.addCalls + 1
        local callbacks = host.filters[event] or {}
        for _, existing in ipairs(callbacks) do if existing == callback then return end end
        callbacks[#callbacks + 1] = callback
        host.filters[event] = callbacks
        if host.failFilterAddAfterAttach then error("injected registration failure after mutation") end
    end
    local function removeFilter(event, callback)
        host.removeCalls = host.removeCalls + 1
        if host.failFilterRemove then error("injected filter cleanup failure") end
        local callbacks = host.filters[event] or {}
        for i = #callbacks, 1, -1 do if callbacks[i] == callback then table.remove(callbacks, i) end end
        if host.failFilterRemoveAfterDetach then error("injected filter cleanup failure after mutation") end
    end
    if not options.noFilter then
        if options.legacyFilter then
            env.ChatFrame_AddMessageEventFilter, env.ChatFrame_RemoveMessageEventFilter = addFilter, removeFilter
        else
            env.ChatFrameUtil = { AddMessageEventFilter = addFilter, RemoveMessageEventFilter = removeFilter }
        end
    end
    -- Reference-counted backend scenario reported by a maintainer. This model
    -- checks request balance; it does not establish the native client's state.
    env.MuteSoundFile = function(id)
        host.muteCalls[#host.muteCalls + 1] = id
        if host.failMute == id then error("injected mute failure") end
        host.soundMuteDepth[id] = (host.soundMuteDepth[id] or 0) + 1
    end
    env.UnmuteSoundFile = function(id)
        host.unmuteCalls[#host.unmuteCalls + 1] = id
        if host.failUnmute == id then error("injected unmute failure") end
        host.soundMuteDepth[id] = math.max(0, (host.soundMuteDepth[id] or 0) - 1)
    end
    if options.noMute then env.MuteSoundFile = nil end
    if options.noUnmute then env.UnmuteSoundFile = nil end
    local function forbidden()
        host.forbiddenCalls = host.forbiddenCalls + 1
        error("Addon attempted a game CVar or buff mutation")
    end
    env.SetCVar, env.CancelUnitBuff, env.CancelSpellByName = forbidden, forbidden, forbidden
    env.C_CVar = { SetCVar = forbidden }
    env.C_Timer = {}
    function env.C_Timer.NewTimer(delay, callback)
        local timer = { deadline = host.now + delay, callback = callback }
        function timer:Cancel() self.cancelled = true end
        host.timers[#host.timers + 1] = timer
        return timer
    end
    env.C_Timer.After = function(delay, callback) env.C_Timer.NewTimer(delay, callback) end
    function env.CreateFrame(_, name)
        local frame = { events = {}, scripts = {}, name = name }
        function frame:RegisterEvent(event)
            if options.invalidEvent == event then error("event unavailable") end
            self.events[event] = true
        end
        function frame:UnregisterEvent(event) self.events[event] = nil end
        function frame:UnregisterAllEvents() self.events = {} end
        function frame:SetScript(script, callback)
            if host.failSetScript then error("injected script setup failure") end
            self.scripts[script] = callback
        end
        function frame:GetScript(script) return self.scripts[script] end
        function frame:IsEventRegistered(event) return self.events[event] == true end
        host.frames[#host.frames + 1] = frame
        if name then env[name] = frame end
        return frame
    end
    function host.fire(event, ...)
        local snapshot = {}
        for i, frame in ipairs(host.frames) do snapshot[i] = frame end
        for _, frame in ipairs(snapshot) do
            if frame.events[event] and frame.scripts.OnEvent then frame.scripts.OnEvent(frame, event, ...) end
        end
    end
    function host.advance(seconds)
        host.now = host.now + seconds
        local timers = host.timers
        host.timers = {}
        for _, timer in ipairs(timers) do
            if not timer.cancelled then
                if timer.deadline <= host.now then timer.callback() else host.timers[#host.timers + 1] = timer end
            end
        end
        for _, frame in ipairs(host.frames) do
            if frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, seconds) end
        end
    end
    function host.slash(command)
        assert(type(env.SlashCmdList.SHUTUPTHRALL) == "function", "Slash command not registered")
        env.SlashCmdList.SHUTUPTHRALL(command)
    end
    function host.filter(message, speaker, guid)
        local callbacks = host.filters.CHAT_MSG_MONSTER_YELL or {}
        for _, callback in ipairs(callbacks) do
            if callback({}, "CHAT_MSG_MONSTER_YELL", message, speaker, nil, nil, nil, nil, nil, nil, nil, nil, 42, guid) then
                return true
            end
        end
        return false
    end
    for _, file in ipairs(files) do
        local chunk = assert(loadfile(sourceRoot .. "/" .. file))
        setfenv(chunk, env)
        chunk("ShutUpThrall", host.namespace)
    end
    host.env = env
    if not options.deferLoad then host.fire("ADDON_LOADED", "ShutUpThrall") end
    return host
end

local function expectStatus(h, shout, thunder)
    equal(#h.messages, 1, "A normal command should print one status line")
    local plain = h.messages[1]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    equal(plain, "Shut Up, Thrall: Shout: " .. shout .. ". Thunder: " .. thunder .. ".")
end

local function commandStatus(h, command, shout, thunder)
    h.messages = {}
    h.slash(command)
    expectStatus(h, shout, thunder)
end

local function commandUsage(h, command)
    h.messages = {}
    h.slash(command)
    equal(#h.messages, 1, "Usage should be one line")
    local plain = h.messages[1]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    equal(plain, "Shut Up, Thrall: /st mute | unmute | chat mute/unmute | sound mute/unmute | status | retry")
end

local herald = "Creature-0-1-2-3-10719-0000ABCDEF"
local thrall = "Creature-0-1-2-3-4949-0000ABCDEF"
local other = "Creature-0-1-2-3-12345-0000ABCDEF"
-- Synthetic dialogue supplies the factual short signatures, not copied NPC text.
local firstYell = "Honor your heroes! A synthetic test mentions Rend Blackhand, who has fallen!"
local secondYell = "Be bathed in synthetic testing. Drink in test results for the Horde!"
-- Actual English lines supplied by the user in native chat screenshots.
local reportedThrallYells = {
    "Honor your heroes! On this day, they have dealt a great blow against one of our most hated enemies! The false Warchief, Rend Blackhand, has fallen!",
    "Be bathed in my power! Drink in my might! Battle for the glory of the Horde!",
}
local reportedHeraldYell = "Be bathed in the power of the Warchief! Drink in his might! Battle for the glory of the Horde!"

test("TOC language and metadata contract", function()
    local h = makeHost()
    equal(metadata.Interface, "16001")
    equal(metadata.Version, h.namespace.Data.Version)
    equal(files[1], "Data.lua")
    equal(files[2], "Core.lua")
    equal(files[3], "Capture.lua")
    equal(files[4], "Main.lua")
end)

test("default settings are independent mutable roots", function()
    local h = makeHost()
    local a, saveA = h.namespace.Core.LoadSettings(nil)
    local b, saveB = h.namespace.Core.LoadSettings(nil)
    equal(saveA, true); equal(saveB, true)
    equal(a.chat, true); equal(a.sound, true); equal(a.schemaVersion, 1)
    a.chat = false
    equal(b.chat, true)
end)

test("known saved settings retain choices and unknown fields", function()
    local saved = { schemaVersion = 1, chat = false, sound = true, futureField = { keep = 42 } }
    local h = makeHost({ saved = saved })
    equal(h.env.ShutUpThrallDB, saved)
    equal(saved.chat, false); equal(saved.sound, true); equal(saved.futureField.keep, 42)
end)

test("empty saved table initializes without replacing identity", function()
    local saved = {}
    local h = makeHost({ saved = saved })
    equal(h.env.ShutUpThrallDB, saved)
    equal(saved.schemaVersion, 1); equal(saved.chat, true); equal(saved.sound, true)
end)

test("future schema remains intact and uses disabled session defaults", function()
    local saved = { schemaVersion = 9, chat = true, sound = true, nested = { keep = true } }
    local h = makeHost({ saved = saved })
    equal(h.env.ShutUpThrallDB, saved)
    equal(saved.schemaVersion, 9); equal(saved.nested.keep, true)
    equal(#h.muteCalls, 0)
    commandStatus(h, "mute", "muted", "muted")
    equal(saved.schemaVersion, 9); equal(saved.chat, true); equal(saved.sound, true)
end)

test("unknown nonempty schema and malformed saved roots are preserved", function()
    for _, saved in ipairs({ "old-format", false, 7, { chat = false, unknown = "keep" } }) do
        local h = makeHost({ saved = saved })
        equal(h.env.ShutUpThrallDB, saved)
        equal(#h.muteCalls, 0)
        commandStatus(h, "status", "unmuted", "unmuted")
    end
end)

test("understood malformed settings normalize booleans and preserve unknown data", function()
    local saved = { schemaVersion = 1, chat = "false", sound = 0, extra = "keep" }
    local h = makeHost({ saved = saved })
    equal(saved.chat, true); equal(saved.sound, true); equal(saved.extra, "keep")
end)

test("Herald public NPC GUID works across locales without reading protected text", function()
    local h = makeHost({ locale = "deDE" })
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    equal(core.MatchYell(h.secret, h.secret, herald, h.secret), true)
end)

test("restricted GUID fails open without identity fallback", function()
    local h = makeHost()
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    equal(core.MatchYell(firstYell, "Herald of Thrall", h.secret, "enUS"), false)
end)

test("player wrong-NPC malformed and Vehicle GUIDs reject name spoofing", function()
    local h = makeHost()
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    for _, guid in ipairs({ "Player-1-12345", other, "malformed", 5, "Vehicle-0-1-2-3-10719-000ABC" }) do
        equal(core.MatchYell(firstYell, "Herald of Thrall", guid, "enUS"), false)
    end
end)

test("reported Thrall and Herald blessing lines match with public or absent GUID", function()
    local h = makeHost()
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    for _, locale in ipairs({ "enUS", "enGB" }) do
        for _, message in ipairs(reportedThrallYells) do
            equal(core.MatchYell(message, "Thrall", thrall, locale), true)
            equal(core.MatchYell(message, "Thrall", nil, locale), true)
            equal(core.MatchYell(message, "Thrall", "", locale), true)
        end
        equal(core.MatchYell(reportedHeraldYell, "Herald of Thrall", herald, locale), true)
        equal(core.MatchYell(reportedHeraldYell, "Herald of Thrall", nil, locale), true)
        equal(core.MatchYell(reportedHeraldYell, "Herald of Thrall", "", locale), true)
    end
    for _, locale in ipairs({ "enUS", "enGB", "deDE" }) do
        equal(core.MatchYell("The Horde needs your help.", "Thrall", thrall, locale), false)
        equal(core.MatchYell("The Horde needs your help.", "Thrall", nil, locale), false)
        equal(core.MatchYell("The Horde needs your help.", "Thrall", "", locale), false)
    end
    for _, message in ipairs(reportedThrallYells) do
        equal(core.MatchYell(message, "Thrall", thrall, "deDE"), false)
        equal(core.MatchYell(message, "Thrall", nil, "deDE"), false)
    end
    equal(core.MatchYell(h.secret, "Thrall", thrall, "enUS"), false)
    equal(core.MatchYell(reportedThrallYells[1], "Thrall", thrall, h.secret), false)
end)

test("both blessing speakers fail open for restricted or wrong identities", function()
    local h = makeHost()
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    for _, sample in ipairs({
        { speaker = "Thrall", text = reportedThrallYells[1] },
        { speaker = "Herald of Thrall", text = reportedHeraldYell },
    }) do
        for _, guid in ipairs({ h.secret, "Player-1-12345", other, "malformed", 5,
            "Vehicle-0-1-2-3-4949-000ABC", "Vehicle-0-1-2-3-10719-000ABC" }) do
            equal(core.MatchYell(sample.text, sample.speaker, guid, "enUS"), false)
        end
    end
end)

test("missing GUID English fallback requires both expected speaker and blessing line", function()
    local h = makeHost()
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    equal(core.MatchYell(firstYell, "Herald of Thrall", nil, "enUS"), true)
    equal(core.MatchYell(secondYell, "Herald of Thrall", "", "enGB"), true)
    equal(core.MatchYell(firstYell, "Player", nil, "enUS"), false)
    equal(core.MatchYell("An unrelated announcement", "Herald of Thrall", nil, "enUS"), false)
    equal(core.MatchYell(firstYell, "Herald of Thrall", nil, "deDE"), false)
    equal(core.MatchYell(firstYell, h.secret, nil, "enUS"), false)
    equal(core.MatchYell(h.secret, "Herald of Thrall", nil, "enUS"), false)
end)

test("normalization tolerates case whitespace and terminal punctuation", function()
    local h = makeHost()
    local core = h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue })
    local normalizedVariant = "   HONOR   YOUR HEROES! REND BLACKHAND HAS FALLEN!!!   "
    equal(core.MatchYell(normalizedVariant, "Herald of Thrall", nil, "enUS"), true)
    equal(core.MatchYell("Honor your heroesXYZ! Rend Blackhand has fallen!", "Herald of Thrall", nil, "enUS"), false)
end)

test("restriction guards are conservative on missing malformed and throwing results", function()
    local h = makeHost()
    for _, guard in ipairs({ function() return nil end, function() return 1 end, function() error("guard failure") end }) do
        local core = h.namespace.Core.Create({ canaccessvalue = guard, issecretvalue = function() return false end })
        equal(core.MatchYell(firstYell, "Herald of Thrall", herald, "enUS"), false)
    end
    equal(h.namespace.Core.Create({}).MatchYell(firstYell, "Herald of Thrall", herald, "enUS"), false)
    equal(h.namespace.Core.Create({ issecretvalue = function() return false end }).MatchYell(firstYell, "Herald of Thrall", herald, "enUS"), true)
end)

test("defaults apply exactly ten distinct sound file requests", function()
    local h = makeHost()
    equal(#h.muteCalls, 10)
    local seen = {}
    for _, id in ipairs(h.muteCalls) do
        assert(id ~= 342634, "SoundKitID was incorrectly used as a FileDataID")
        assert(not seen[id], "Duplicate FileDataID")
        seen[id] = true
    end
    equal(seen[4543538], true); equal(seen[4543576], true)
    equal(#h.unmuteCalls, 0)
end)

test("initial sound-off respects other addons by making no unmute requests", function()
    local h = makeHost({ saved = { schemaVersion = 1, chat = true, sound = false } })
    equal(#h.muteCalls, 0); equal(#h.unmuteCalls, 0)
end)

test("addon initialization waits for its own ADDON_LOADED", function()
    local h = makeHost({ deferLoad = true })
    equal(#h.muteCalls, 0)
    h.fire("ADDON_LOADED", "AnotherAddon")
    equal(#h.muteCalls, 0)
    h.fire("ADDON_LOADED", "ShutUpThrall")
    equal(#h.muteCalls, 10)
    h.fire("ADDON_LOADED", "ShutUpThrall")
    equal(#h.muteCalls, 10)
end)

test("chat filter uses argument12 GUID and leaves unrelated yells visible", function()
    local h = makeHost()
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    equal(h.filter("Unrelated speech", "Thrall", thrall), false)
    equal(h.filter(firstYell, "Herald of Thrall", "Player-1-12345"), false)
    equal(h.filter(h.secret, h.secret, h.secret), false)
end)

test("filter calls across multiple chat frames do not start mute work", function()
    local h = makeHost()
    local beforeMute, beforeUnmute, beforeTimers = #h.muteCalls, #h.unmuteCalls, #h.timers
    for _ = 1, 7 do equal(h.filter(firstYell, "Herald of Thrall", herald), true) end
    equal(#h.muteCalls, beforeMute); equal(#h.unmuteCalls, beforeUnmute); equal(#h.timers, beforeTimers)
end)

test("filter returns one boolean and never replaces the original chat payload", function()
    local h = makeHost()
    local callback = assert(h.filters.CHAT_MSG_MONSTER_YELL[1])
    local function invoke()
        return callback({}, "CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 42, herald)
    end
    equal(select("#", invoke()), 1)
    equal(invoke(), true)
end)

test("independent chat and sound switches preserve saved state", function()
    local h = makeHost()
    h.slash("chat unmute")
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    equal(h.env.ShutUpThrallDB.chat, false); equal(h.env.ShutUpThrallDB.sound, true)
    h.slash("sound unmute")
    equal(#h.unmuteCalls, 10); equal(h.env.ShutUpThrallDB.sound, false)
    h.slash("chat mute")
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    equal(h.env.ShutUpThrallDB.sound, false)
end)

test("mute and unmute verbs perform the named action on only the requested targets", function()
    local saved = { schemaVersion = 1, chat = false, sound = false }
    local h = makeHost({ saved = saved })
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    equal(#h.muteCalls, 0); equal(#h.unmuteCalls, 0)

    commandStatus(h, "chat mute", "muted", "unmuted")
    equal(saved.chat, true); equal(saved.sound, false)
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    equal(h.addCalls, 1); equal(#h.muteCalls, 0); equal(#h.unmuteCalls, 0)
    commandStatus(h, "chat unmute", "unmuted", "unmuted")
    equal(saved.chat, false); equal(saved.sound, false)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    equal(h.removeCalls, 1); equal(#h.muteCalls, 0); equal(#h.unmuteCalls, 0)

    commandStatus(h, "sound mute", "unmuted", "muted")
    equal(saved.chat, false); equal(saved.sound, true)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    equal(h.addCalls, 1); equal(h.removeCalls, 1)
    equal(#h.muteCalls, 10); equal(#h.unmuteCalls, 0)
    commandStatus(h, "sound unmute", "unmuted", "unmuted")
    equal(saved.chat, false); equal(saved.sound, false)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    equal(#h.muteCalls, 10); equal(#h.unmuteCalls, 10)
    local muted, unmuted = {}, {}
    for _, id in ipairs(h.muteCalls) do muted[id] = (muted[id] or 0) + 1 end
    for _, id in ipairs(h.unmuteCalls) do unmuted[id] = (unmuted[id] or 0) + 1 end
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do
        equal(muted[id], 1); equal(unmuted[id], 1); equal(h.soundMuteDepth[id], 0)
    end

    commandStatus(h, "  MuTe   ", "muted", "muted")
    equal(saved.chat, true); equal(saved.sound, true)
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    equal(h.addCalls, 2); equal(#h.muteCalls, 20)
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do equal(h.soundMuteDepth[id], 1) end
    commandStatus(h, "  UNMUTE  ", "unmuted", "unmuted")
    equal(saved.chat, false); equal(saved.sound, false)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    equal(h.removeCalls, 2); equal(#h.unmuteCalls, 20)
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do equal(h.soundMuteDepth[id], 0) end
end)

test("chat mute and unmute control both reported blessing speakers without changing sound", function()
    local saved = { schemaVersion = 1, chat = false, sound = false }
    local h = makeHost({ saved = saved })
    for _, command in ipairs({ "chat mute", "chat unmute" }) do
        local muted = command == "chat mute"
        commandStatus(h, command, muted and "muted" or "unmuted", "unmuted")
        equal(saved.chat, muted); equal(saved.sound, false)
        for _, message in ipairs(reportedThrallYells) do
            equal(h.filter(message, "Thrall", thrall), muted)
            equal(h.filter(message, "Thrall", nil), muted)
        end
        equal(h.filter(reportedHeraldYell, "Herald of Thrall", herald), muted)
        equal(h.filter(reportedHeraldYell, "Herald of Thrall", nil), muted)
        equal(h.filter("The Horde needs your help.", "Thrall", thrall), false)
        equal(h.filter("The Horde needs your help.", "Thrall", nil), false)
        equal(#h.muteCalls, 0); equal(#h.unmuteCalls, 0)
    end
end)

test("ambiguous legacy commands are rejected without changing either mute", function()
    for _, enabled in ipairs({ true, false }) do
        local saved = { schemaVersion = 1, chat = enabled, sound = enabled }
        local h = makeHost({ saved = saved })
        local mutes, unmutes, adds, removes = #h.muteCalls, #h.unmuteCalls, h.addCalls, h.removeCalls
        for _, command in ipairs({ "on", "off", "chat on", "chat off", "sound on", "sound off", "ON", "sound OFF" }) do
            commandUsage(h, command)
            equal(saved.chat, enabled); equal(saved.sound, enabled)
            equal(h.filter(firstYell, "Herald of Thrall", herald), enabled)
            equal(#h.muteCalls, mutes); equal(#h.unmuteCalls, unmutes)
            equal(h.addCalls, adds); equal(h.removeCalls, removes)
        end
    end
end)

test("unexpected command arguments show usage without native writes or capture", function()
    local h = makeHost()
    local mutes, unmutes, adds, removes, frames, timers =
        #h.muteCalls, #h.unmuteCalls, h.addCalls, h.removeCalls, #h.frames, #h.timers
    for _, command in ipairs({ "mute sound", "unmute chat", "chat mute please", "sound unmute please",
        "mute unmute", "status sound", "status extra text", "help mute", "retry sound", "capture start extra" }) do
        commandUsage(h, command)
        equal(h.env.ShutUpThrallDB.chat, true); equal(h.env.ShutUpThrallDB.sound, true)
        equal(#h.muteCalls, mutes); equal(#h.unmuteCalls, unmutes)
        equal(h.addCalls, adds); equal(h.removeCalls, removes)
        equal(#h.frames, frames); equal(#h.timers, timers)
    end
end)

test("normal commands report only the resulting mute states in every locale", function()
    local loading = makeHost({ deferLoad = true })
    commandStatus(loading, "status", "unavailable", "unavailable")
    equal(#loading.muteCalls, 0)
    for _, locale in ipairs({ "enUS", "deDE" }) do
        local h = makeHost({ locale = locale })
        for _, step in ipairs({
            { "", "muted", "muted" }, { "status", "muted", "muted" },
            { "chat unmute", "unmuted", "muted" }, { "sound unmute", "unmuted", "unmuted" },
            { "chat mute", "muted", "unmuted" }, { "sound mute", "muted", "muted" },
            { "unmute", "unmuted", "unmuted" }, { "mute", "muted", "muted" }, { "retry", "muted", "muted" },
        }) do
            commandStatus(h, step[1], step[2], step[3])
        end
    end
end)

test("explicit help is one usage line without diagnostics", function()
    local h = makeHost()
    commandUsage(h, "help")
end)

test("filter toggles do not accumulate duplicate registrations", function()
    local h = makeHost()
    for _ = 1, 8 do h.slash("chat unmute"); h.slash("chat mute") end
    equal(#(h.filters.CHAT_MSG_MONSTER_YELL or {}), 1)
    local initialMutes = #h.muteCalls
    h.slash("status"); h.slash("help"); h.slash("chat banana")
    equal(#h.muteCalls, initialMutes)
    equal(h.env.ShutUpThrallDB.chat, true)
end)

test("partial registration and cleanup failures retain recovery state without false success", function()
    local h = makeHost({ deferLoad = true })
    h.failFilterAddAfterAttach, h.failFilterRemove = true, true
    h.fire("ADDON_LOADED", "ShutUpThrall")
    equal(h.addCalls, 1); equal(h.removeCalls, 1)
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 1)
    commandStatus(h, "status", "incomplete", "muted")
    commandStatus(h, "retry", "incomplete", "muted")
    equal(h.addCalls, 1)
    h.failFilterAddAfterAttach, h.failFilterRemove = false, false
    commandStatus(h, "retry", "muted", "muted")
    equal(h.addCalls, 2)
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 1)
end)

test("failed registration with successful cleanup reports unavailable until retry", function()
    local h = makeHost({ deferLoad = true })
    h.failFilterAddAfterAttach = true
    h.fire("ADDON_LOADED", "ShutUpThrall")
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 0)
    commandStatus(h, "status", "unavailable", "muted")
    h.failFilterAddAfterAttach = false
    commandStatus(h, "retry", "muted", "muted")
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
end)

test("disabled chat fails open even when native filter removal throws", function()
    local h = makeHost()
    h.failFilterRemove = true
    commandStatus(h, "chat unmute", "unmuted", "muted")
    equal(h.env.ShutUpThrallDB.chat, false)
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 1)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    commandStatus(h, "retry", "unmuted", "muted")
    h.failFilterRemove = false
    commandStatus(h, "retry", "unmuted", "muted")
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 0)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
end)

test("chat can be enabled after removal throws after detaching the filter", function()
    local h = makeHost()
    h.failFilterRemoveAfterDetach = true
    commandStatus(h, "chat unmute", "unmuted", "muted")
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 0)
    h.failFilterRemoveAfterDetach = false
    commandStatus(h, "chat mute", "muted", "muted")
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    equal(#h.filters.CHAT_MSG_MONSTER_YELL, 1)
end)

test("missing filter APIs fail locally while sound feature remains active", function()
    local h = makeHost({ noFilter = true })
    equal(#h.muteCalls, 10)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    commandStatus(h, "status", "unavailable", "muted")
    commandStatus(h, "retry", "unavailable", "muted")
end)

test("missing mute API fails locally and keeps chat feature active", function()
    local h = makeHost({ noMute = true })
    equal(#h.muteCalls, 0)
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    commandStatus(h, "status", "muted", "unavailable")
    commandStatus(h, "retry", "muted", "unavailable")
end)

test("missing unmute capability avoids starting mute work without cleanup support", function()
    local h = makeHost({ noUnmute = true })
    equal(#h.muteCalls, 0)
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
end)

test("legacy chat API is a compatible fallback", function()
    local h = makeHost({ legacyFilter = true })
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
    h.slash("chat unmute")
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
end)

test("missing restriction machinery reports concise states without changing toggles", function()
    local h = makeHost({ noGuard = true })
    equal(#h.muteCalls, 0)
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    expectStatus(h, "unavailable", "unavailable")
    commandStatus(h, "unmute", "unavailable", "unavailable")
    equal(h.env.ShutUpThrallDB.chat, true); equal(h.env.ShutUpThrallDB.sound, true)
    equal(#h.muteCalls, 0)
    local saved = { schemaVersion = 1, chat = false, sound = false }
    local disabled = makeHost({ noGuard = true, saved = saved })
    expectStatus(disabled, "unmuted", "unmuted")
    commandStatus(disabled, "mute", "unmuted", "unmuted")
    equal(saved.chat, false); equal(saved.sound, false)
end)

test("repeated sound retries balance one off in a reference-counted backend", function()
    local h = makeHost()
    h.fire("PLAYER_LOGIN")
    for _ = 1, 3 do h.slash("retry") end
    commandStatus(h, "unmute", "unmuted", "unmuted")
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do
        equal(h.soundMuteDepth[id], 0, "Off must release the addon's reference for file " .. id)
    end
    equal(#h.muteCalls, 10, "Retry must not duplicate successful mute requests")
    equal(#h.unmuteCalls, 10)
    commandStatus(h, "mute", "muted", "muted")
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do equal(h.soundMuteDepth[id], 1) end
    commandStatus(h, "sound unmute", "muted", "unmuted")
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do equal(h.soundMuteDepth[id], 0) end
end)

test("partial mute failure preserves progress and explicit retry recovers", function()
    local h = makeHost({ deferLoad = true })
    h.failMute = 4543546
    h.fire("ADDON_LOADED", "ShutUpThrall")
    equal(#h.muteCalls, 10)
    commandStatus(h, "status", "muted", "incomplete")
    h.failMute = nil
    commandStatus(h, "retry", "muted", "muted")
    local seen = {}
    for _, id in ipairs(h.muteCalls) do seen[id] = (seen[id] or 0) + 1 end
    equal(seen[4543546], 2)
    equal(#h.muteCalls, 11, "Only the failed mute request should be retried")
    for _, id in ipairs(h.namespace.Data.SoundFileIDs) do
        equal(seen[id], id == 4543546 and 2 or 1)
        equal(h.soundMuteDepth[id], 1, "Successful files must retain one mute reference")
    end
    equal(h.filter(firstYell, "Herald of Thrall", herald), true)
end)

test("partial unmute failure remains pending and explicit retry recovers", function()
    local h = makeHost()
    h.failUnmute = 4543546
    commandStatus(h, "sound unmute", "muted", "incomplete")
    equal(#h.unmuteCalls, 10)
    h.failUnmute = nil
    commandStatus(h, "retry", "muted", "unmuted")
    local seen = {}
    for _, id in ipairs(h.unmuteCalls) do seen[id] = (seen[id] or 0) + 1 end
    equal(seen[4543546], 2)
    equal(h.env.ShutUpThrallDB.sound, false)
end)

test("logout releases only this runtime's attempted file set including partial native calls", function()
    local h = makeHost({ deferLoad = true })
    h.failMute = 4543546
    h.fire("ADDON_LOADED", "ShutUpThrall")
    h.fire("PLAYER_LOGOUT")
    equal(#h.unmuteCalls, 10)
    local untouched = makeHost({ saved = { schemaVersion = 1, chat = false, sound = false } })
    untouched.fire("PLAYER_LOGOUT")
    equal(#untouched.unmuteCalls, 0)
end)

test("status and all switches avoid CVars and buff mutation", function()
    local h = makeHost()
    for _, command in ipairs({ "status", "help", "chat unmute", "chat mute", "sound unmute", "sound mute", "unmute", "mute", "retry" }) do
        h.slash(command)
    end
    equal(h.forbiddenCalls, 0)
end)

local function makeCapture(h)
    local emitted = {}
    local capture = h.namespace.Capture.Create(
        h.namespace.Core.Create({ canaccessvalue = h.env.canaccessvalue, issecretvalue = h.env.issecretvalue }),
        function(line) emitted[#emitted + 1] = line end,
        function() return { build = "1.60.1.71037", locale = h.locale, chat = true, sound = true } end)
    return capture, emitted
end

test("capture is manual and allocates its frame only when started", function()
    local h = makeHost()
    equal(#h.frames, 1)
    h.fire("CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 1, herald)
    equal(#h.frames, 1)
    local capture = makeCapture(h)
    equal(#h.frames, 1); equal(#capture.records, 0)
    equal(capture.Start(), true)
    equal(#h.frames, 2); equal(capture.active, true)
    assert(#capture.records > 0)
end)

test("capture excludes unrelated public dialogue and escapes relevant markup", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    local initial = #capture.records
    h.fire("CHAT_MSG_MONSTER_YELL", "ordinary public chat", "Another NPC", nil, nil, nil, nil, nil, nil, nil, nil, 1, other)
    equal(#capture.records, initial)
    h.fire("CHAT_MSG_MONSTER_YELL", "|Hplayer:Injected|h test\nline", "|cffFF0000Herald", nil, nil, nil, nil, nil, nil, nil, nil, 2, herald)
    equal(#capture.records, initial + 1)
    contains(capture.records[#capture.records], "||Hplayer:Injected||h")
    assert(not capture.records[#capture.records]:find("\n", 1, true))
end)

test("capture diagnoses known-speaker GUID mismatches while chat stays visible", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    local initial = #capture.records
    local cases = {
        { guid = other, reason = "other-npc" },
        { guid = "malformed-guid", reason = "unrecognized-guid" },
    }
    for _, case in ipairs(cases) do
        equal(h.filter(firstYell, "Herald of Thrall", case.guid), false)
        h.fire("CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 42, case.guid)
        contains(capture.records[#capture.records], "guid=" .. case.guid)
        contains(capture.records[#capture.records], "match=" .. case.reason)
    end
    equal(#capture.records, initial + #cases)
end)

test("capture never formats or persists restricted fields", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    h.fire("CHAT_MSG_MONSTER_YELL", h.secret, h.secret, nil, nil, nil, nil, nil, nil, nil, nil, 1, h.secret)
    contains(capture.records[#capture.records], "restricted payload; values omitted")
    h.fire("CHAT_MSG_MONSTER_YELL", h.secret, h.secret, nil, nil, nil, nil, nil, nil, nil, nil, 1, herald)
    contains(capture.records[#capture.records], "restricted payload; values omitted")
    capture.Show()
    equal(h.env.ShutUpThrallDB.capture, nil)
    equal(h.env.ShutUpThrallDB.records, nil)
end)

test("capture stops after sixty seconds and releases event registrations", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    local frame = h.frames[#h.frames]
    assert(count(frame.events) > 0)
    h.advance(60)
    equal(capture.active, false); equal(count(frame.events), 0)
    local previous = #capture.records
    h.fire("TALKINGHEAD_REQUESTED")
    equal(#capture.records, previous)
end)

test("capture stops at one hundred records without growing further", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    for _ = 1, 150 do h.fire("TALKINGHEAD_REQUESTED") end
    equal(#capture.records, 100); equal(capture.active, false)
    equal(count(h.frames[#h.frames].events), 0)
end)

test("capture restarts reuse its frame and stale timers cannot stop the new session", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    local originalFrame = h.frames[#h.frames]
    local oldTimer = h.timers[#h.timers]
    capture.Stop("manual")
    capture.Start()
    equal(h.frames[#h.frames], originalFrame); equal(#h.frames, 2)
    oldTimer.callback()
    equal(capture.active, true)
    for _ = 1, 8 do capture.Clear(); capture.Start() end
    equal(#h.frames, 2)
    capture.Clear()
    equal(capture.active, false); equal(#capture.records, 0); equal(count(originalFrame.events), 0)
end)

test("capture survives unsupported optional events", function()
    local h = makeHost({ invalidEvent = "RAID_BOSS_EMOTE" })
    local capture = makeCapture(h)
    equal(capture.Start(), true)
    equal(#capture.unavailableEvents, 1)
    equal(capture.unavailableEvents[1], "RAID_BOSS_EMOTE")
    local joined = table.concat(capture.records, "\n")
    contains(joined, "unsupported events=RAID_BOSS_EMOTE")
end)

test("capture timer failure cleans partial registration and permits bounded retry", function()
    local h = makeHost()
    local createTimer = h.env.C_Timer.NewTimer
    h.env.C_Timer.NewTimer = function() error("injected timer failure") end
    local capture = makeCapture(h)
    equal(capture.Start(), false); equal(capture.active, false)
    equal(count(h.frames[#h.frames].events), 0)
    h.env.C_Timer.NewTimer = createTimer
    equal(capture.Start(), true); equal(#h.frames, 2)
    capture.Stop("done")
end)

test("capture recovers partial frame setup without allocating extra frames", function()
    local h = makeHost()
    local capture = makeCapture(h)
    h.failSetScript = true
    equal(capture.Start(), false)
    equal(#h.frames, 2); equal(capture.active, false)
    h.failSetScript = false
    equal(capture.Start(), true)
    equal(#h.frames, 2)
    capture.Stop("done")
end)

test("capture distinguishes absent restricted invalid and valid zero-expiration auras", function()
    local h = makeHost()
    h.auras = {
        [16609] = { spellId = 16609, expirationTime = 0 },
        [355366] = h.secret,
        [1304594] = "invalid container",
    }
    local capture = makeCapture(h)
    capture.Start()
    local joined = table.concat(capture.records, "\n")
    contains(joined, "16609 present; expiration=0")
    contains(joined, "355366 restricted")
    contains(joined, "1304594 invalid result")
    local initial = #capture.records
    h.fire("UNIT_AURA", "party1")
    h.fire("UNIT_AURA", h.secret)
    h.fire("UNIT_AURA", "player")
    equal(#capture.records, initial)
    h.auras[16609] = { spellId = h.secret, expirationTime = 10 }
    h.fire("UNIT_AURA", "player")
    contains(capture.records[#capture.records], "16609 restricted")
    h.auras[16609] = nil
    h.fire("UNIT_AURA", "player")
    contains(capture.records[#capture.records], "16609 absent")
end)

test("capture reports unavailable aura API once and does not invent zero", function()
    local h = makeHost()
    h.env.C_UnitAuras = nil
    local capture = makeCapture(h)
    capture.Start()
    local initial = #capture.records
    contains(capture.records[#capture.records], "player aura query unavailable")
    h.fire("UNIT_AURA", "player")
    equal(#capture.records, initial)
end)

local dialogueEvents = {
    "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_EMOTE",
    "CHAT_MSG_RAID_BOSS_EMOTE", "CHAT_MSG_RAID_BOSS_WHISPER",
    "RAID_BOSS_EMOTE", "RAID_BOSS_WHISPER",
}

local function assertDialogueCounts(row, received, matched, candidate, restricted, omitted)
    assert(type(row) == "table", "Missing dialogue event counters")
    equal(row.received, received)
    equal(row.matched, matched)
    equal(row.candidate, candidate)
    equal(row.restricted, restricted)
    equal(row.omitted, omitted)
    equal(row.received, row.matched + row.candidate + row.restricted + row.omitted,
        "Disposition counters must account for every observed event once")
end

test("capture exposes zero dialogue counts without conflating aura or talking-head events", function()
    local h = makeHost()
    local capture, emitted = makeCapture(h)
    capture.Start()
    equal(count(capture.dialogueCounts), #dialogueEvents)
    for _, event in ipairs(dialogueEvents) do
        assertDialogueCounts(capture.dialogueCounts[event], 0, 0, 0, 0, 0)
    end
    h.fire("UNIT_AURA", "player")
    h.fire("TALKINGHEAD_REQUESTED")
    equal(capture.dialogueCounts.UNIT_AURA, nil)
    equal(capture.dialogueCounts.TALKINGHEAD_REQUESTED, nil)
    capture.Show()
    local summary = table.concat(emitted, "\n")
    contains(summary, "received=0")
    for _, event in ipairs(dialogueEvents) do contains(summary, event) end
end)

test("capture counts exclusive dialogue outcomes while filtering is disabled", function()
    local h = makeHost()
    h.slash("chat unmute")
    equal(h.filter(firstYell, "Herald of Thrall", herald), false)
    local capture, emitted = makeCapture(h)
    capture.Start()
    local initial = #capture.records
    h.fire("CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 1, herald)
    h.fire("CHAT_MSG_MONSTER_YELL", "public known-speaker diagnostic", "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 2, other)
    h.fire("CHAT_MSG_MONSTER_YELL", "unrelated-private-to-capture-sentinel", "Another NPC", nil, nil, nil, nil, nil, nil, nil, nil, 3, other)
    h.fire("CHAT_MSG_MONSTER_YELL", h.secret, "Another NPC", nil, nil, nil, nil, nil, nil, nil, nil, 4, other)
    -- A public recognized GUID does not authorize inspecting restricted text.
    h.fire("CHAT_MSG_MONSTER_YELL", h.secret, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 5, herald)
    assertDialogueCounts(capture.dialogueCounts.CHAT_MSG_MONSTER_YELL, 5, 1, 1, 2, 1)
    equal(#capture.records, initial + 4)
    h.fire("RAID_BOSS_EMOTE", secondYell, "Herald of Thrall", 5, true)
    assertDialogueCounts(capture.dialogueCounts.RAID_BOSS_EMOTE, 1, 1, 0, 0, 0)
    assertDialogueCounts(capture.dialogueCounts.CHAT_MSG_MONSTER_SAY, 0, 0, 0, 0, 0)
    capture.Show()
    local output = table.concat(emitted, "\n")
    assert(not output:find("unrelated-private-to-capture-sentinel", 1, true),
        "Omitted public payload must not appear in records or summaries")
    equal(h.env.ShutUpThrallDB.dialogueCounts, nil)
    equal(h.forbiddenCalls, 0)
end)

test("capture recognizes both blessing speakers and bounds public Thrall candidates", function()
    local h = makeHost()
    local capture, emitted = makeCapture(h)
    capture.Start()
    local initial = #capture.records
    h.fire("CHAT_MSG_MONSTER_YELL", reportedThrallYells[1], "Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 1, thrall)
    h.fire("CHAT_MSG_MONSTER_YELL", reportedThrallYells[2], "Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 2, nil)
    h.fire("CHAT_MSG_MONSTER_YELL", reportedHeraldYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 3, herald)
    h.fire("CHAT_MSG_MONSTER_YELL", "public Thrall candidate diagnostic", "Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 4, thrall)
    h.fire("CHAT_MSG_MONSTER_YELL", "unrelated-payload-sentinel", "unrelated-sender-sentinel", nil, nil, nil, nil, nil, nil, nil, nil, 5, other)
    h.fire("CHAT_MSG_MONSTER_YELL", h.secret, "Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 6, thrall)
    assertDialogueCounts(capture.dialogueCounts.CHAT_MSG_MONSTER_YELL, 6, 3, 1, 1, 1)
    equal(#capture.records, initial + 5)
    contains(table.concat(capture.records, "\n"), "public Thrall candidate diagnostic")
    capture.Show()
    local output = table.concat(emitted, "\n")
    assert(not output:find("unrelated-payload-sentinel", 1, true), "Unrelated payload must be omitted")
    assert(not output:find("unrelated-sender-sentinel", 1, true), "Unrelated sender must be omitted")
    for i = 1, 150 do
        h.fire("CHAT_MSG_MONSTER_YELL", "public Thrall candidate " .. i, "Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 6 + i, thrall)
    end
    equal(#capture.records, 100)
    equal(capture.active, false)
    equal(h.forbiddenCalls, 0)
end)

test("omitted dialogue is counted without consuming record capacity or surviving stop", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    local initial = #capture.records
    for _ = 1, 500 do
        h.fire("CHAT_MSG_MONSTER_YELL", "ordinary unrelated text", "Another NPC", nil, nil, nil, nil, nil, nil, nil, nil, 1, other)
    end
    assertDialogueCounts(capture.dialogueCounts.CHAT_MSG_MONSTER_YELL, 500, 0, 0, 0, 500)
    equal(#capture.records, initial)
    equal(capture.active, true)
    h.advance(60)
    equal(capture.active, false)
    h.fire("CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 2, herald)
    assertDialogueCounts(capture.dialogueCounts.CHAT_MSG_MONSTER_YELL, 500, 0, 0, 0, 500)
end)

test("dialogue summaries distinguish unavailable listeners from supported zero events", function()
    local h = makeHost({ invalidEvent = "RAID_BOSS_EMOTE" })
    local capture, emitted = makeCapture(h)
    capture.Start()
    assertDialogueCounts(capture.dialogueCounts.RAID_BOSS_EMOTE, 0, 0, 0, 0, 0)
    capture.Show()
    local foundUnsupported, foundSupportedZero = false, false
    for _, line in ipairs(emitted) do
        if line:match("^RAID_BOSS_EMOTE[%s:]") and line:find("received=0", 1, true) then
            contains(line, "unavailable")
            foundUnsupported = true
        end
        if line:match("^CHAT_MSG_MONSTER_YELL[%s:]") and line:find("received=0", 1, true) then
            assert(not line:find("unavailable", 1, true))
            foundSupportedZero = true
        end
    end
    assert(foundUnsupported and foundSupportedZero, "Summary must expose listener availability as well as zero counts")
end)

test("dialogue counts clear and restart independently from stopped records", function()
    local h = makeHost()
    local capture = makeCapture(h)
    capture.Start()
    h.fire("CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 1, herald)
    capture.Stop("manual")
    assertDialogueCounts(capture.dialogueCounts.CHAT_MSG_MONSTER_YELL, 1, 1, 0, 0, 0)
    capture.Start()
    for _, event in ipairs(dialogueEvents) do
        assertDialogueCounts(capture.dialogueCounts[event], 0, 0, 0, 0, 0)
    end
    capture.unavailableEvents[1] = "test stale registration report"
    capture.Clear()
    equal(count(capture.dialogueCounts), 0)
    equal(#capture.unavailableEvents, 0)
    equal(#capture.records, 0)
    equal(capture.active, false)
end)

test("slash capture controls are integrated and leave no saved capture fields", function()
    local h = makeHost()
    h.slash("capture start")
    h.fire("CHAT_MSG_MONSTER_YELL", firstYell, "Herald of Thrall", nil, nil, nil, nil, nil, nil, nil, nil, 42, herald)
    h.slash("capture stop"); h.slash("capture show"); h.slash("capture clear")
    contains(table.concat(h.messages, "\n"), "CHAT_MSG_MONSTER_YELL")
    equal(h.env.ShutUpThrallDB.capture, nil)
    equal(count(h.frames[#h.frames].events), 0)
    equal(h.forbiddenCalls, 0)
end)

io.write(string.format("\n%d passed; %d failed. Lua 5.1 mocked host only.\n", passed, failed))
io.write("Native-client verification: NOT RUN (rendering, live payloads, timing, and actual sound suppression).\n")
if failed > 0 then os.exit(1) end
