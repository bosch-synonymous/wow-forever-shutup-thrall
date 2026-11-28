local addonName, ns = ...
local core = ns.Core.Create({ canaccessvalue = canaccessvalue, issecretvalue = issecretvalue })
local frame = CreateFrame("Frame")
local settings, canSave, initialized, filterAPI
local requestedMutes = {}
local touchedSoundFiles = {}
local chatState, soundState = "unavailable", "unavailable"

local function emit(message)
    local text = "|cffd9b86cShut Up, Thrall:|r " .. message
    if DEFAULT_CHAT_FRAME and type(DEFAULT_CHAT_FRAME.AddMessage) == "function" then
        DEFAULT_CHAT_FRAME:AddMessage(text)
    elseif type(print) == "function" then
        print(text)
    end
end

local function publicString(value, fallback)
    if core.IsAccessible(value) and type(value) == "string" then return value end
    return fallback or "unavailable"
end

local function locale()
    if type(GetLocale) ~= "function" then return "unavailable" end
    local ok, value = pcall(GetLocale)
    return ok and publicString(value) or "unavailable"
end

local function build()
    if type(GetBuildInfo) ~= "function" then return "unavailable" end
    local ok, version, number = pcall(GetBuildInfo)
    if not ok then return "unavailable" end
    return publicString(version) .. "." .. publicString(number)
end

local function filter(_, _, message, speaker, ...)
    if not initialized or not settings.chat then return false end
    local guid = select(10, ...)
    local matched = core.MatchYell(message, speaker, guid, locale())
    -- Additional returns would replace Blizzard's original chat arguments.
    return matched
end

local function applyChat()
    if not settings.chat then
        -- The callback already leaves chat alone when this option is off,
        -- even if native registration cleanup needs another attempt.
        chatState = "unmuted"
        if filterAPI then
            filterAPI.registered = false
            local ok = pcall(filterAPI.remove, "CHAT_MSG_MONSTER_YELL", filter)
            if not ok then return end
            filterAPI = nil
        end
        return
    end
    if not core.RestrictionGuardAvailable then
        chatState = "unavailable"
        return
    end
    if filterAPI then
        if filterAPI.registered then chatState = "muted"; return end
        if not pcall(filterAPI.remove, "CHAT_MSG_MONSTER_YELL", filter) then
            chatState = "incomplete"
            return
        end
        filterAPI = nil
    end
    local add, remove
    if type(ChatFrameUtil) == "table" then
        add, remove = ChatFrameUtil.AddMessageEventFilter, ChatFrameUtil.RemoveMessageEventFilter
    end
    if type(add) ~= "function" or type(remove) ~= "function" then
        add, remove = ChatFrame_AddMessageEventFilter, ChatFrame_RemoveMessageEventFilter
    end
    if type(add) ~= "function" or type(remove) ~= "function" then
        chatState = "unavailable"
        return
    end
    -- Retain cleanup before registration: a partially failing call can still register.
    filterAPI = { add = add, remove = remove }
    local ok = pcall(add, "CHAT_MSG_MONSTER_YELL", filter)
    if not ok then
        local removed = pcall(remove, "CHAT_MSG_MONSTER_YELL", filter)
        if removed then filterAPI = nil end
        chatState = removed and "unavailable" or "incomplete"
        return
    end
    filterAPI.registered = true
    chatState = "muted"
end

local function releaseSound(force)
    local failed = 0
    for _, fileID in ipairs(ns.Data.SoundFileIDs) do
        if force or touchedSoundFiles[fileID] then
            touchedSoundFiles[fileID] = true
            if type(UnmuteSoundFile) == "function" then
                local ok = pcall(UnmuteSoundFile, fileID)
                if ok then
                    requestedMutes[fileID], touchedSoundFiles[fileID] = nil, nil
                else
                    failed = failed + 1
                end
            else
                failed = failed + 1
            end
        end
    end
    if failed > 0 then
        soundState = "incomplete"
    else
        soundState = "unmuted"
    end
end

local function applySound(forceRelease)
    if not settings.sound then releaseSound(forceRelease); return end
    if not core.RestrictionGuardAvailable then
        soundState = "unavailable"
        return
    end
    if type(MuteSoundFile) ~= "function" or type(UnmuteSoundFile) ~= "function" then
        soundState = "unavailable"
        return
    end
    local failed = 0
    for _, fileID in ipairs(ns.Data.SoundFileIDs) do
        if not requestedMutes[fileID] then
            touchedSoundFiles[fileID] = true
            local ok = pcall(MuteSoundFile, fileID)
            if ok then requestedMutes[fileID] = true else failed = failed + 1 end
        end
    end
    soundState = failed > 0 and "incomplete" or "muted"
end

local function context()
    return { build = build(), locale = locale(), chat = settings and settings.chat or false,
        sound = settings and settings.sound or false }
end

local capture = ns.Capture.Create(core, emit, context)

local function status()
    emit("Shout: " .. chatState .. ". Thunder: " .. soundState .. ".")
end

local function apply()
    applyChat()
    applySound(false)
end

local function help()
    emit("/st mute | unmute | chat mute/unmute | sound mute/unmute | status | retry")
end

local function command(input)
    if not initialized then status(); return end
    if not core.RestrictionGuardAvailable then
        status()
        return
    end
    if not core.IsAccessible(input) or type(input) ~= "string" then return end
    local action, option, extra = input:lower():match("^%s*(%S*)%s*(%S*)%s*(.-)%s*$")
    if extra ~= "" then help(); return end
    if (action == "" or action == "status") and option == "" then status(); return end
    if action == "help" and option == "" then help(); return end
    if action == "capture" then
        if option == "start" then capture.Start()
        elseif option == "stop" then capture.Stop("manual")
        elseif option == "show" or option == "" then capture.Show()
        elseif option == "clear" then capture.Clear()
        else help() end
        return
    end
    if action == "retry" and option == "" then
        if filterAPI then filterAPI.registered = false end
        -- Retry failed sound requests without stacking another mute on files
        -- already handled by this runtime; retry must not duplicate successes.
        apply()
        status()
        return
    end
    if (action == "mute" or action == "unmute") and option == "" then
        settings.chat, settings.sound = action == "mute", action == "mute"
        applyChat()
        applySound(action == "unmute")
        status()
        return
    end
    if (action == "chat" or action == "sound") and (option == "mute" or option == "unmute") then
        settings[action] = option == "mute"
        if action == "chat" then applyChat() else applySound(option == "unmute") end
        status()
        return
    end
    help()
end

frame:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" then
        if name ~= addonName or initialized then return end
        local warning
        settings, canSave, warning = ns.Core.LoadSettings(ShutUpThrallDB)
        if canSave then ShutUpThrallDB = settings end
        initialized = true
        frame:UnregisterEvent("ADDON_LOADED")
        apply()
        if warning then emit(warning) end
        if not core.RestrictionGuardAvailable then
            status()
        end
    elseif event == "PLAYER_LOGIN" then
        if initialized then apply() end
    elseif event == "PLAYER_LOGOUT" then
        capture.Stop("logout", true)
        releaseSound(false)
    end
end)
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")

SLASH_SHUTUPTHRALL1 = "/st"
SLASH_SHUTUPTHRALL2 = "/shutupthrall"
SlashCmdList.SHUTUPTHRALL = command
