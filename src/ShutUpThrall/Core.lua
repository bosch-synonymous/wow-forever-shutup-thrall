local _, ns = ...
local Data = ns.Data
local Core = {}
ns.Core = Core

local function NewSettings(enabled)
    return { schemaVersion = 1, chat = enabled, sound = enabled }
end

function Core.LoadSettings(raw)
    if raw == nil then
        return NewSettings(true), true
    end
    if type(raw) ~= "table" then
        return NewSettings(false), false, "Unrecognized saved settings; using disabled session options and preserving the saved value."
    end
    if raw.schemaVersion == nil and next(raw) == nil then
        raw.schemaVersion = 1
        raw.chat = true
        raw.sound = true
        return raw, true
    end
    if raw.schemaVersion ~= 1 then
        return NewSettings(false), false, "Unrecognized saved settings schema; using disabled session options and preserving the saved table."
    end

    local normalized = false
    if type(raw.chat) ~= "boolean" then
        raw.chat = true
        normalized = true
    end
    if type(raw.sound) ~= "boolean" then
        raw.sound = true
        normalized = true
    end
    if normalized then
        return raw, true, "Malformed chat or sound options were reset to enabled; other saved fields were preserved."
    end
    return raw, true
end

local function IsEnglish(locale)
    return locale == "enUS" or locale == "enGB"
end

local function NormalizeYell(message)
    -- Ignore case, surrounding whitespace, repeated whitespace, and terminal
    -- punctuation. Never remove arbitrary embedded content or player markup.
    return message:lower():gsub("%s+", " "):gsub("^%s+", ""):gsub("[%s%.!%?]+$", "")
end

local function MatchesEnglishYell(message)
    local normalized = NormalizeYell(message)
    for _, signature in ipairs(Data.EnglishYellSignatures) do
        local prefixLength = #signature.prefix
        local suffixLength = #signature.suffix
        if normalized:sub(1, prefixLength) == signature.prefix
            and normalized:sub(-suffixLength) == signature.suffix
            and normalized:find(signature.middle, prefixLength + 1, true)
        then
            -- Require a word boundary after the opening fragment. This keeps
            -- short signatures from accepting a different word with that prefix.
            local boundary = normalized:sub(prefixLength + 1, prefixLength + 1)
            if boundary == " " or boundary:match("%p") then
                return true
            end
        end
    end
    return false
end

function Core.Create(api)
    api = type(api) == "table" and api or {}
    local accessGuard = type(api.canaccessvalue) == "function" and api.canaccessvalue or nil
    local secretGuard = type(api.issecretvalue) == "function" and api.issecretvalue or nil
    local core = { RestrictionGuardAvailable = accessGuard ~= nil or secretGuard ~= nil }

    function core.IsAccessible(value)
        if accessGuard then
            local ok, accessible = pcall(accessGuard, value)
            return ok and type(accessible) == "boolean" and accessible == true
        end
        if secretGuard then
            local ok, secret = pcall(secretGuard, value)
            return ok and type(secret) == "boolean" and secret == false
        end
        -- Missing restriction machinery does not prove an unknown client has
        -- public values. Leave chat alone until a supported guard is available.
        return false
    end

    function core.GetNPCID(guid)
        if not core.IsAccessible(guid) then
            return nil, "restricted-guid"
        end
        if guid == nil or guid == "" then
            return nil, "missing-guid"
        end
        if type(guid) ~= "string" then
            return nil, "invalid-guid"
        end
        local unitType, entry = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-%x+$")
        if unitType ~= "Creature" and unitType ~= "Vehicle" then
            return nil, "non-npc-guid"
        end
        local npcID = tonumber(entry)
        if not npcID or npcID <= 0 or npcID >= math.huge or npcID ~= math.floor(npcID) then
            return nil, "invalid-guid"
        end
        return npcID, unitType
    end

    function core.MatchYell(message, speaker, guid, locale)
        if not core.IsAccessible(guid) then
            return false, "restricted-guid"
        end
        if guid ~= nil and guid ~= "" then
            local npcID, unitType = core.GetNPCID(guid)
            if unitType ~= "Creature" then
                return false, "unrecognized-guid"
            end
            if npcID == Data.HeraldNPCID then
                -- The dedicated Herald's identity is sufficient across locales.
                -- No operation on its message or localized sender is necessary.
                return true, "herald-guid"
            end
            if npcID ~= Data.ThrallNPCID then
                return false, "other-npc"
            end
            if not core.IsAccessible(locale) or type(locale) ~= "string" or not IsEnglish(locale) then
                return false, "unsupported-locale"
            end
            if not core.IsAccessible(message) or type(message) ~= "string" then
                return false, "restricted-or-invalid-message"
            end
            -- Thrall also has unrelated dialogue. Match only his blessing lines.
            if MatchesEnglishYell(message) then
                return true, "thrall-blessing-guid"
            end
            return false, "other-thrall-dialogue"
        end

        -- Fall back only when identity is genuinely absent, never when a GUID
        -- is restricted, malformed, or identifies a different NPC/player.
        if not core.IsAccessible(locale) or type(locale) ~= "string" or not IsEnglish(locale) then
            return false, "unsupported-locale"
        end
        if not core.IsAccessible(speaker) or type(speaker) ~= "string" then
            return false, "restricted-or-invalid-speaker"
        end
        if not Data.EnglishSpeakers[speaker] then
            return false, "other-speaker"
        end
        if not core.IsAccessible(message) or type(message) ~= "string" then
            return false, "restricted-or-invalid-message"
        end
        if MatchesEnglishYell(message) then
            return true, "english-speaker-fallback"
        end
        return false, "other-dialogue"
    end

    return core
end
