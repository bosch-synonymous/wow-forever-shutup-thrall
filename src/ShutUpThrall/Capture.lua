local _, ns = ...

-- Manual, bounded observation only. No chat, aura, graphics, or sound writes.
ns.Capture = {}

function ns.Capture.Create(core, emit, context)
    local capture = { active = false, records = {}, unavailableEvents = {}, dialogueCounts = {} }
    local frame, timer, startedAt
    local generation = 0
    local auraStates = {}
    local events = {
        "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_EMOTE",
        "CHAT_MSG_RAID_BOSS_EMOTE", "CHAT_MSG_RAID_BOSS_WHISPER",
        "RAID_BOSS_EMOTE", "RAID_BOSS_WHISPER", "TALKINGHEAD_REQUESTED", "UNIT_AURA",
    }

    local function number(value)
        return core.IsAccessible(value) and type(value) == "number"
            and value == value and value > -math.huge and value < math.huge
    end

    local function now()
        if type(GetTime) ~= "function" then return nil end
        local ok, value = pcall(GetTime)
        if ok and number(value) then return value end
    end

    local function safeText(value)
        if not core.IsAccessible(value) then return "[restricted]" end
        if type(value) ~= "string" then return "[unavailable]" end
        -- Escape chat markup and bound public text. Never stringify secret data.
        return value:gsub("|", "||"):gsub("[%c]", " "):sub(1, 220)
    end

    function capture.Stop(reason, quiet)
        local wasActive = capture.active
        capture.active = false
        generation = generation + 1
        if frame then pcall(frame.UnregisterAllEvents, frame) end
        if timer and type(timer.Cancel) == "function" then pcall(timer.Cancel, timer) end
        timer = nil
        if wasActive and not quiet then
            emit("Capture stopped (" .. (reason or "manual") .. "); " .. #capture.records
                .. " records. /st capture show")
        end
    end

    local function record(event, detail)
        if not capture.active then return end
        local stamp = now()
        local elapsed = stamp and startedAt and stamp - startedAt
        local prefix = number(elapsed) and string.format("%.2fs", math.max(0, elapsed)) or "time unavailable"
        capture.records[#capture.records + 1] = prefix .. " " .. event .. ": " .. detail
        if #capture.records >= 100 then capture.Stop("100 record limit") end
    end

    local function scanAuras()
        local query = type(C_UnitAuras) == "table" and C_UnitAuras.GetPlayerAuraBySpellID
        if type(query) ~= "function" then
            if auraStates.unavailable ~= true then
                auraStates.unavailable = true
                record("AURA", "player aura query unavailable")
            end
            return
        end
        for spellID in pairs(ns.Data.BlessingSpellIDs) do
            if not capture.active then return end
            local ok, aura = pcall(query, spellID)
            local state
            if not ok then
                state = "unavailable"
            elseif not core.IsAccessible(aura) then
                state = "restricted"
            elseif aura == nil then
                state = "absent"
            elseif type(aura) ~= "table" then
                state = "invalid result"
            elseif not core.IsAccessible(aura.spellId)
                or not core.IsAccessible(aura.expirationTime) then
                state = "restricted"
            elseif not number(aura.spellId) or aura.spellId ~= spellID
                or not number(aura.expirationTime) then
                state = "unavailable fields"
            else
                state = "present; expiration=" .. tostring(aura.expirationTime)
            end
            if auraStates[spellID] ~= state then
                auraStates[spellID] = state
                record("AURA", tostring(spellID) .. " " .. state)
            end
        end
    end

    local function onEvent(_, event, ...)
        if not capture.active then return end
        if event == "UNIT_AURA" then
            local unit = ...
            if core.IsAccessible(unit) and unit == "player" then scanAuras() end
            return
        end
        if event == "TALKINGHEAD_REQUESTED" then
            record(event, "occurred during capture; relation to blessing unknown")
            return
        end
        local message, speaker = ...
        local counts = capture.dialogueCounts[event]
        counts.received = counts.received + 1
        local guid
        if event:sub(1, 9) == "CHAT_MSG_" then guid = select(12, ...) end
        local matched, reason = core.MatchYell(message, speaker, guid, context().locale)
        if not core.IsAccessible(message) or not core.IsAccessible(speaker)
            or not core.IsAccessible(guid) then
            counts.restricted = counts.restricted + 1
            record(event, "restricted payload; values omitted")
            return
        end
        local candidate = type(speaker) == "string" and ns.Data.EnglishSpeakers[speaker] ~= nil
        if matched then
            counts.matched = counts.matched + 1
        elseif candidate then
            counts.candidate = counts.candidate + 1
        else
            counts.omitted = counts.omitted + 1
        end
        if matched or candidate then
            local npc = core.GetNPCID(guid)
            record(event, "speaker=" .. safeText(speaker) .. "; npc=" .. (npc and tostring(npc) or "unavailable")
                .. "; guid=" .. safeText(guid) .. "; match=" .. reason .. "; text=" .. safeText(message))
        end
    end

    function capture.Start()
        if capture.active then
            emit("Capture already running; /st capture stop or /st capture show.")
            return false
        end
        if type(C_Timer) ~= "table" or type(C_Timer.NewTimer) ~= "function" then
            emit("Capture unavailable: the bounded timer API is missing.")
            return false
        end
        if not frame then
            frame = CreateFrame("Frame")
        end
        if not pcall(frame.SetScript, frame, "OnEvent", onEvent) then
            emit("Capture unavailable: frame setup failed; retry /st capture start.")
            return false
        end
        capture.records, capture.unavailableEvents, capture.dialogueCounts, auraStates = {}, {}, {}, {}
        for _, event in ipairs(events) do
            if event ~= "UNIT_AURA" and event ~= "TALKINGHEAD_REQUESTED" then
                capture.dialogueCounts[event] = { received = 0, matched = 0, candidate = 0, restricted = 0, omitted = 0 }
            end
        end
        startedAt = now()
        capture.active = true
        generation = generation + 1
        local currentGeneration = generation
        for _, event in ipairs(events) do
            local ok = pcall(frame.RegisterEvent, frame, event)
            if not ok then capture.unavailableEvents[#capture.unavailableEvents + 1] = event end
        end
        local ok, newTimer = pcall(C_Timer.NewTimer, 60, function()
            if capture.active and generation == currentGeneration then capture.Stop("60 second limit") end
        end)
        if not ok or not newTimer then
            capture.Stop("timer unavailable", true)
            emit("Capture unavailable: a bounded timer could not be started.")
            return false
        end
        timer = newTimer
        local info = context()
        record("CONTEXT", "addon=" .. ns.Data.Version .. "; build=" .. safeText(info.build)
            .. "; locale=" .. safeText(info.locale) .. "; chat=" .. tostring(info.chat)
            .. "; sound=" .. tostring(info.sound))
        if #capture.unavailableEvents > 0 then
            record("CONTEXT", "unsupported events=" .. table.concat(capture.unavailableEvents, ","))
        end
        scanAuras()
        emit("Capturing for up to 60 seconds / 100 records. Wait for a blessing, then /st capture show.")
        return true
    end

    function capture.Show()
        emit("Capture: " .. (capture.active and "running" or "stopped") .. "; " .. #capture.records .. " records.")
        if #capture.records == 0 then emit("Start a capture with /st capture start."); return end
        local total = { received = 0, matched = 0, candidate = 0, restricted = 0, omitted = 0 }
        local unavailable = {}
        for _, event in ipairs(capture.unavailableEvents) do unavailable[event] = true end
        for _, counts in pairs(capture.dialogueCounts) do
            for key in pairs(total) do total[key] = total[key] + counts[key] end
        end
        local function showCounts(label, counts)
            emit(label .. ": received=" .. counts.received .. "; recognized=" .. counts.matched
                .. "; candidates=" .. counts.candidate .. "; restricted=" .. counts.restricted
                .. "; omitted=" .. counts.omitted)
        end
        showCounts("DIALOGUE total", total)
        emit("Recognized means matched by the diagnostic; it does not mean the chat filter hid a message.")
        for _, line in ipairs(capture.records) do emit(line) end
        for _, event in ipairs(events) do
            local counts = capture.dialogueCounts[event]
            if counts then
                showCounts(event .. (unavailable[event] and " (unavailable)" or ""), counts)
            end
        end
    end

    function capture.Clear()
        capture.Stop("cleared", true)
        capture.records, capture.dialogueCounts, capture.unavailableEvents = {}, {}, {}
        emit("Capture cleared.")
    end

    return capture
end
