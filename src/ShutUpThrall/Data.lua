local _, ns = ...

-- Original addon data. Numeric sound identities were joined from build-specific
-- Blizzard client records; see doc/feasibility.md for sources and shared uses.
-- Speaker identities and short English dialogue signatures are documented at:
-- https://www.wowhead.com/forever/npc=10719/herald-of-thrall
-- https://www.wowhead.com/forever/npc=4949/thrall
-- Both speakers' English blessing lines were also supplied in native screenshots.
ns.Data = {
    Version = "0.1.7",
    SourceBuild = "1.60.1.71037",
    SoundKitID = 342634,
    SoundFileIDs = {
        4543538, 4543541, 4543546, 4543551, 4543555,
        4543559, 4543563, 4543566, 4543570, 4543576,
    },
    BlessingSpellIDs = {
        [16609] = true,
        [355366] = true,
        [1304594] = true,
    },
    HeraldNPCID = 10719,
    ThrallNPCID = 4949,
    EnglishSpeakers = {
        ["Herald of Thrall"] = "herald",
        ["Thrall"] = "thrall",
    },
    -- Deliberately bounded English signatures rather than copied full dialogue.
    -- A known speaker is always required; these are never global chat filters.
    EnglishYellSignatures = {
        { prefix = "honor your heroes", middle = "rend blackhand", suffix = "has fallen" },
        { prefix = "be bathed in", middle = "drink in", suffix = "horde" },
    },
}
