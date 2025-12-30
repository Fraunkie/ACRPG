if Debug and Debug.beginFile then Debug.beginFile("SaveLoadSystem.lua") end
--==================================================
-- SaveLoadSystem.lua
-- Versioned v1.5c 
-- Uses:
--   • Serializer.dumpVariable / loadVariable
--   • Serializer.saveFile / loadFile (for real loads, sync-safe)
--   • FileIO.Load           (for local Peek in UI)
--
-- Per-player slots:
--   Animecraft\slot1.pld
--   Animecraft\slot2.pld
--   ...
--
-- CLEAR EXTENSION POINTS (search "ADD HERE"):
--  • BuildSnapshot: add new fields to save
--  • ApplySnapshot: restore those fields
--  • Register(name, export, import): systems attach their own data
--==================================================

if not SaveLoadSystem then SaveLoadSystem = {} end
_G.SaveLoadSystem = SaveLoadSystem

do
    --------------------------------------------------
    -- Config
    --------------------------------------------------
    local SCHEMA_VERSION = 1
    local SAVE_EPOCH     = 1      -- bump to invalidate old saves on disk
    local BASE_DIR       = "Animecraft"
    local DEFAULT_SLOTS  = 25
    local EQUIP_SLOTS = {
        "Head", "Cloak", "Amulet", "Bracers",
        "Weapon", "Chest", "Shield",
        "Legs", "Boots",
        "Accessory", "Ring", "Necklace"
    }

    local CATEGORY_TO_SLOT = {
        HEAD      = "Head",
        CLOAK     = "Cloak",
        AMULET    = "Amulet",
        NECKLACE  = "Amulet",
        BRACERS   = "Bracers",
        HANDS     = "Bracers",
        WEAPON    = "Weapon",
        OFFHAND   = "Shield",
        SHIELD    = "Shield",
        CHEST     = "Chest",
        LEGS      = "Legs",
        BOOTS     = "Boots",
        ACCESSORY = "Accessory",
        RING      = "Ring",
    }
    --------------------------------------------------
    -- Dependencies
    --------------------------------------------------
    local Serializer = _G.Serializer
    local FileIO     = _G.FileIO

    --------------------------------------------------
    -- Slot path helper
    --------------------------------------------------
    local function slotPath(slot)
        local s = slot or 1
        if s < 1 then
            s = 1
        end
        if s > DEFAULT_SLOTS then
            s = DEFAULT_SLOTS
        end
        -- Result: "Animecraft\slot1.pld"
        return BASE_DIR .. "\\" .. "slot" .. tostring(s) .. ".pld"
    end

    --------------------------------------------------
    -- Small helpers
    --------------------------------------------------
    local function ValidUnit(u)
        return u and GetUnitTypeId(u) ~= 0
    end

    local function toUnitId(v)
        if type(v) == "number" then
            return v
        end
        if type(v) == "string" then
            local ok, id = pcall(FourCC, v)
            if ok and id and id ~= 0 then
                return id
            end
        end
        return FourCC("H001")
    end

    local function readSpawnXY()
        if GameBalance then
            if GameBalance.COORDS then
                return GameBalance.COORDS.SPAWN.x or 0, GameBalance.COORDS.SPAWN.y or 0
            end
        end
        return 0, 0
    end
    local function PD(pid)
        if _G.PlayerData and PlayerData.Get then
            return PlayerData.Get(pid)
        end
        PLAYER_DATA = PLAYER_DATA or {}
        PLAYER_DATA[pid] = PLAYER_DATA[pid] or {}
        return PLAYER_DATA[pid]
    end

    local function upper(s)
        if type(s) ~= "string" then return "" end
        local res = ""
        for i=1, string.len(s) do
            local c = string.sub(s, i, i)
            local b = string.byte(c)
            if b >= 97 and b <= 122 then
                res = res .. string.char(b - 32)
            else
                res = res .. c
            end
        end
        return res
    end

    local function getItemData(itemId)
        local DB = rawget(_G, "ItemDatabase")
        return (DB and DB.GetData) and DB.GetData(itemId) or nil
    end

    local function resolveSlotFromCategories(catOrTbl)
        if type(catOrTbl) == "string" then
            return CATEGORY_TO_SLOT[upper(catOrTbl)]
        elseif type(catOrTbl) == "table" then
            for k, v in pairs(catOrTbl) do
                if type(k) == "string" and v then
                    local s = CATEGORY_TO_SLOT[upper(k)]
                    if s then return s end
                end
                if type(v) == "string" then
                    local s2 = CATEGORY_TO_SLOT[upper(v)]
                    if s2 then return s2 end
                end
            end
        end
        return nil
    end

    local function GetSlotForItem(itemId)
        local data = getItemData(itemId)
        if not data then
            return nil
        end
        if data.slot and type(data.slot) == "string" then
            local asUpper = upper(data.slot)
            local mapped = CATEGORY_TO_SLOT[asUpper]
            if mapped then return mapped end
        end
        if data.category then
            local s1 = resolveSlotFromCategories(data.category)
            if s1 then return s1 end
        end
        if data.categories then
            local s2 = resolveSlotFromCategories(data.categories)
            if s2 then return s2 end
        end
        return nil
    end
    --------------------------------------------------
    -- Module registry (systems can hook in)
    --------------------------------------------------
    local modules = {}

    function SaveLoadSystem.Register(name, exporterFn, importerFn)
        if not name or name == "" then
            return
        end
        modules[name] = { export = exporterFn, import = importerFn }
    end

    --------------------------------------------------
    -- Snapshot build / apply
    --------------------------------------------------
    function SaveLoadSystem.BuildSnapshot(pid, pd)
        pd = pd or PD(pid)

        local hero = pd.hero or (PlayerHero and PlayerHero[pid])
        local heroType
        local heroName = ""

        if ValidUnit(hero) then
            heroType = GetUnitTypeId(hero)
            heroName = GetUnitName(hero) or ""
        else
            heroType = (GameBalance and GameBalance.START_HERO_ID) or FourCC("H001")
        end

        local snap = {
            __ver      = SCHEMA_VERSION,
            epoch      = SAVE_EPOCH,
            heroType   = heroType,
            heroName   = heroName,
            zone       = pd.zone or "YEMMA",

            soulEnergy = pd.soulEnergy or 0,
            soulLevel  = pd.soulLevel  or 1,
            soulXP     = pd.soulXP     or 0,
            powerLevel = pd.powerLevel or 0,

            stats  = pd.stats  or { power = 0, defense = 0, speed = 0, crit = 0 },
            combat = pd.combat or {
                armor        = 0,
                energyResist = 0,
                dodge        = 0,
                parry        = 0,
                block        = 0,
                critChance   = 0,
                critMult     = 1.5,
            },

            fragmentsByKind = pd.fragmentsByKind or {
                db     = 0,
                digi   = 0,
                poke   = 0,
                chakra = 0,
            },

            ownedShards  = pd.ownedShards or {},

            -- match PlayerData default keys: capsuleCoins + oldZeni
            currency = pd.currency or {
                capsuleCoins = 0,
                oldZeni      = 0,
            },

            resources = pd.resources or { 
                mining      = {
                    dragonstoneore    = 0, chakracrystals   = 0, digimetal        = 0,
                    mysticslate       = 0, saiyancorefragments = 0, electrosand  = 0,
                    biometal          = 0, soulstoneshards  = 0, vortexgemstone  = 0,
                    neonite           = 0,
                },
                woodcutting = {
                    digilog           = 0, chakrawood       = 0, kiroot          = 0,
                    soulbark          = 0, firevine         = 0, elderleaf       = 0,
                    shinobibranch     = 0, mimicsprout      = 0, digitalsap      = 0,
                    sacredbranch      = 0,
                },
                herblore    = {
                    healingfruits     = 0, mysticfern       = 0, spiritbloom     = 0,
                    chakraherb        = 0, digiflareleaf    = 0, rebirthvine     = 0,
                    soulflower        = 0, phoenixpetal     = 0, vitalroot       = 0,
                    etherblossom      = 0,
                },
                fishing     = {
                    spiritfish        = 0, digishimmerfish  = 0, chakraeel       = 0,
                    dragonfin         = 0, rebirthjellyfish = 0, crystalcarp     = 0,
                    digimantaray      = 0, saiyanseaserpent = 0, healingstarfish = 0,
                    oceanicbubbles    = 0,
                },
            },

            companions = pd.companions or {
                unlocked = {},
                activeId = nil,
            },

            modules     = {},
            extras      = {},

            talents            = CTT.Compile(Player(pid)),
            inventoryequipment = InventoryService.GetEquipped(pid),
            inventoryitems     = InventoryService.List(pid),
        }

        -- ADD HERE: top-level fields (example)
        -- snap.introCompleted = pd.introCompleted and true or false

        for name, obj in pairs(modules) do
            if obj.export then
                local ok, data = pcall(obj.export, pid, pd)
                if ok and data ~= nil then
                    snap.modules[name] = data
                end
            end
        end

        return snap
    end

    function SaveLoadSystem.ApplySnapshot(pid, snap)
        if not snap then
            return false, "nil_snapshot"
        end

        local p  = Player(pid)
        local pd = PD(pid)

        local unitId = toUnitId(snap.heroType or (GameBalance and GameBalance.START_HERO_ID) or "H001")
        local x, y   = readSpawnXY()
        local hero   = CreateUnit(p, unitId, x, y, 90.00)

        pd.hero = hero
        if _G.PlayerHero then
            PlayerHero[pid] = hero
        end
        CustomSpellBar.BindHero(pid, hero)
        CustomHealthBar.BindHero(pid, hero)
        CustomHealthBar.Refresh(pid)
        HeroStatSystem.InitializeStats(pid, hero)
        HeroStatSystem.Recalculate(pid)
        BuffBot.SetMainUnit(Player(pid), hero)
        SpellUnlockSystem.Refresh(pid)

        local actorData = {
            identifier   = "heroActor", -- Unique identifier for the actor
            interactions = {},          -- Define interactions, like being near an object
            flags        = { radius = 500, anchor = hero }
        }
        ALICE_Create(hero, actorData.identifier, actorData.interactions)

        pd.zone       = snap.zone or pd.zone or "YEMMA"
        pd.soulEnergy = snap.soulEnergy or 0
        pd.soulLevel  = snap.soulLevel  or 1
        pd.soulXP     = snap.soulXP     or 0
        pd.powerLevel = snap.powerLevel or 0

        if _G.PlayerData and PlayerData.SetStats then
            PlayerData.SetStats(pid, snap.stats)
        else
            pd.stats = snap.stats or pd.stats
        end

        if _G.PlayerData and PlayerData.SetCombat then
            PlayerData.SetCombat(pid, snap.combat)
        else
            pd.combat = snap.combat or pd.combat
        end

        if GetUnitTypeId(hero) == FourCC("H001") then
            CTT.SetTrees(Player(pid), "LostSoul")
            CTT.LoadBuild(Player(pid), snap.talents)
        end

        InventoryService.ensure(pid)

        -- Step 1: Load inventory items (add them to inventory)
        local inventoryData = snap.inventoryitems or {}
        local equipData     = snap.inventoryequipment or {}

        -- Equip items first
        for slot, itemId in pairs(equipData) do
            if itemId then
                local slotName = GetSlotForItem(slot)      -- Convert UI slot name to internal slot name (if needed)
                local item     = InventoryService.Add(pid, itemId) -- Add item to inventory first
                local equipSuccess = InventoryService.Equip(pid, item)
                if equipSuccess then
                    -- success
                else
                    -- failed equip, ignore silently for now
                end
            end
        end

        -- Then fill bag with remaining items
        for slot, itemId in pairs(inventoryData) do
            if itemId > 0 then
                local slotName = GetSlotForItem(slot)      -- Convert UI slot name to internal slot name (if needed)
                local item     = InventoryService.Add(pid, itemId)
                if item then
                    -- success add
                else
                    -- failed add, ignore silently
                end
            end
        end

        -- NOW apply meta progression mirrors after inventory setup
        pd.fragmentsByKind = snap.fragmentsByKind or {
            db     = 0,
            digi   = 0,
            poke   = 0,
            chakra = 0,
        }

        pd.ownedShards = snap.ownedShards or {}

        pd.currency = snap.currency or {
            capsuleCoins = 0,
            oldZeni      = 0,
        }

        pd.resources = snap.resources or pd.resources or {
            mining      = {},
            woodcutting = {},
            herblore    = {},
            fishing     = {},
        }

        pd.companions = snap.companions or pd.companions or {
            unlocked = {},
            activeId = nil,
        }

        -- ADD HERE: apply extra fields back into PlayerData
        -- pd.introCompleted = snap.introCompleted and true or false

        for name, obj in pairs(modules) do
            if obj.import and snap.modules and snap.modules[name] then
                pcall(obj.import, pid, pd, snap.modules[name])
            end
        end

        if GetLocalPlayer() == p then
            PanCameraToTimed(x, y, 0.30)
            ClearSelection()
            if hero and GetUnitTypeId(hero) ~= 0 then
                SelectUnit(hero, true)
            end
        end

        if ProcBus and ProcBus.Emit then
            ProcBus.Emit("OnHeroCreated", { pid = pid, unit = hero })
        end

        return true, nil
    end

    --------------------------------------------------
    -- Peek helper (for UI only)
    -- Reads a single slot from disk on the local player and decodes it.
    -- Does NOT touch game state; safe for PlayerMenu_SaveModule.
    --------------------------------------------------
    local function decodeSnapshotFromText(text)
        if not text or text == "" then
            return nil
        end

        if not Serializer or not Serializer.loadVariable then
            return nil
        end

        local prefix = Serializer.TEXT_PREFIX or ""
        local len    = string.len(text)

        if prefix ~= "" then
            local plen = string.len(prefix)
            if len <= plen + 4 then
                return nil
            end
            if string.sub(text, 1, plen) ~= prefix then
                return nil
            end
            text = string.sub(text, plen + 1)
            len  = string.len(text)
        end

        -- First 4 bytes are checksum, as added by Serializer.saveFile
        if len <= 4 then
            return nil
        end
        text = string.sub(text, 5)

        local val = Serializer.loadVariable(text)
        if type(val) ~= "table" then
            return nil
        end
        return val
    end

    function SaveLoadSystem.Peek(pid, slot)
        if not FileIO or not FileIO.Load then
            return nil
        end

        local p = Player(pid)
        local path = slotPath(slot)

        local raw = nil
        -- Local-only disk read so each player sees their own saves.
        if GetLocalPlayer() == p then
            raw = FileIO.Load(path)
        end

        -- Other players will see raw as nil; Peek is mainly used for UI gated
        -- by GetLocalPlayer in your menus, so this is fine.
        if not raw or raw == "" then
            return nil
        end

        local snap = decodeSnapshotFromText(raw)
        if not snap then
            return nil
        end

        -- Epoch guard for preview: treat mismatched saves as "no data"
        if (snap.epoch or 0) ~= SAVE_EPOCH then
            return nil
        end

        return snap
    end

    --------------------------------------------------
    -- Public Save / Load (using Serializer.saveFile / loadFile)
    --------------------------------------------------
    function SaveLoadSystem.Save(pid, pd, slot)
        if not Serializer or not Serializer.saveFile or not FileIO then
            return false, "serializer_missing"
        end

        pd = pd or PD(pid)
        local snap = SaveLoadSystem.BuildSnapshot(pid, pd)
        local path = slotPath(slot)

        local p = Player(pid)
        local ok = Serializer.saveFile(p, snap, path, nil)

        if not ok then
            if GetLocalPlayer() == p then
                DisplayTextToPlayer(p, 0, 0, "Save failed for " .. path)
            end
            return false, "save_failed"
        end

        if GetLocalPlayer() == p then
            DisplayTextToPlayer(p, 0, 0, "Saved to " .. path)
        end

        return true, nil
    end

    function SaveLoadSystem.Load(pid, slot)
        if not Serializer or not Serializer.loadFile or not FileIO then
            return false, "serializer_missing"
        end

        local p    = Player(pid)
        local path = slotPath(slot)

        local function onLoaded(loaded, err)
            -- loaded is either a table or nil
            if err and err ~= "" then
                if GetLocalPlayer() == p then
                    DisplayTextToPlayer(p, 0, 0, "Load error: " .. err)
                end
                return
            end

            if not loaded then
                if GetLocalPlayer() == p then
                    DisplayTextToPlayer(p, 0, 0, "No data in this slot.")
                end
                return
            end

            if type(loaded) ~= "table" then
                if GetLocalPlayer() == p then
                    DisplayTextToPlayer(p, 0, 0, "Invalid save data.")
                end
                return
            end

            if (loaded.epoch or 0) ~= SAVE_EPOCH then
                if GetLocalPlayer() == p then
                    DisplayTextToPlayer(p, 0, 0, "Save is from an old version.")
                end
                return
            end

            SaveLoadSystem.ApplySnapshot(pid, loaded)
        end

        -- Kicks off the sync-safe load via SyncStream internally.
        -- Return message is only for immediate setup errors.
        local msg = Serializer.loadFile(p, path, onLoaded)

        if msg and msg ~= "" then
            if GetLocalPlayer() == p then
                DisplayTextToPlayer(p, 0, 0, "Load error: " .. msg)
            end
            return false, msg
        end

        -- Actual success / failure is handled inside the callback.
        return true, nil
    end

    --------------------------------------------------
    -- Helpers for wipes and epoch
    --------------------------------------------------
    function SaveLoadSystem.GetEpoch()
        return SAVE_EPOCH
    end

    function SaveLoadSystem.SetEpoch(n)
        if type(n) == "number" and n >= 0 then
            SAVE_EPOCH = math.floor(n + 0.0)
        end
    end

    function SaveLoadSystem.WipeAll(pid, slots)
        local count = slots or DEFAULT_SLOTS
        local p = Player(pid)
        if not FileIO or not FileIO.Save then
            return
        end

        for i = 1, count do
            local path = slotPath(i)
            if GetLocalPlayer() == p then
                FileIO.Save(path, "")
            end
        end
    end

    OnInit.final(function()
        if rawget(_G, "InitBroker") and InitBroker.SystemReady then
            InitBroker.SystemReady("SaveLoadSystem")
        end
    end)
end

if Debug and Debug.endFile then Debug.endFile() end