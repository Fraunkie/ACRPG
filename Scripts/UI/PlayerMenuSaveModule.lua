if Debug and Debug.beginFile then Debug.beginFile("PlayerMenu_SaveModule.lua") end
--==================================================
-- Version 1.11
--@@debug
-- PlayerMenu_SaveModule.lua
-- Renders a 5x5 slots grid inside the PlayerMenu content panel.
-- • Call: PlayerMenu_SaveModule.ShowInto(pid, contentFrame)
-- • Small cells, neat spacing, "Create" + "Save Current" buttons at top
-- • Uses SaveLoadSystem.Peek to show hero name + icon in each slot
-- • First click selects slot; second click on same slot loads it
-- • Load now refuses if a hero already exists (same rule as create)
--==================================================

if not PlayerMenu_SaveModule then PlayerMenu_SaveModule = {} end
_G.PlayerMenu_SaveModule = PlayerMenu_SaveModule

do
    --------------------------------------------------
    -- Style / Layout
    --------------------------------------------------
    local TEX_BG_LIGHT   = "UI\\Widgets\\EscMenu\\Human\\blank-background.blp"
    local TEX_ICON       = "ReplaceableTextures\\CommandButtons\\BTNHeroPaladin.blp" -- default temp hero icon
    local TEX_HIGHLIGHT  = "ui\\HighlightNew.blp"
    local CREATE_TEX     = "ui\\CreateButton.blp"
    local SAVE_TEX       = "ui\\LoadandSaveButton.blp"
    local REPICK_TEX     = "ui\\RepickButton.blp"

    --------------------------------------------------
    -- Hero icon config (per heroTypeId)
    --------------------------------------------------
    local HERO_ICON_BY_ID = {
        -- Temporary example entries; all default to Paladin-style for now.
        -- Replace these with your real hero icons when ready.
        [FourCC("H001")] = "ReplaceableTextures\\CommandButtons\\BTNSoulSpirit.blp",
        [FourCC("H002")] = "ReplaceableTextures\\CommandButtons\\BTNHeroPaladin.blp",
        [FourCC("H003")] = "ReplaceableTextures\\CommandButtons\\BTNHeroPaladin.blp",
    }

    -- Grid (slots) config
    local GRID_COLS, GRID_ROWS = 5, 5
    local PAD_OUT   = 0.010
    local PAD_CELL  = 0.008
    local CELL_W    = 0.05
    local CELL_H    = 0.05
    local ICON_W    = 0.045
    local ICON_H    = 0.045

    -- Create button "cell" config (independent from grid)
    local CREATE_CELL_W  = 0.09
    local CREATE_CELL_H  = 0.03
    local CREATE_ICON_W  = 0.10
    local CREATE_ICON_H  = 0.05
    local CREATE_BTN_OFFSET_X = 0.010
    local CREATE_BTN_OFFSET_Y = -0.010

    -- Save button "cell" config (independent from grid)
    local SAVE_CELL_W    = 0.09
    local SAVE_CELL_H    = 0.028
    local SAVE_ICON_W    = 0.10
    local SAVE_ICON_H    = 0.05
    local SAVE_BTN_OFFSET_X   = -0.010
    local SAVE_BTN_OFFSET_Y   = -0.010

    local REPICK_CELL_W    = 0.09
    local REPICK_CELL_H    = 0.028
    local REPICK_ICON_W    = 0.10
    local REPICK_ICON_H    = 0.05
    local REPICK_BTN_OFFSET_X   = -0.105
    local REPICK_BTN_OFFSET_Y   = -0.010
    --------------------------------------------------
    -- State
    --------------------------------------------------
    -- UI[pid] = {root, cells = { {cell,icon,label,button,selectHl}... }, selectedSlot = n}
    local UI = {}

    --------------------------------------------------
    -- Helpers
    --------------------------------------------------
    local function debounce(btn)
        BlzFrameSetEnable(btn, false)
        BlzFrameSetEnable(btn, true)
    end

    local function mkBackdrop(parent, w, h, tex)
        local f = BlzCreateFrameByType("BACKDROP", "", parent, "", 0)
        BlzFrameSetSize(f, w, h)
        BlzFrameSetTexture(f, tex, 0, true)
        return f
    end

    local function mkText(parent, s)
        local t = BlzCreateFrameByType("TEXT", "", parent, "", 0)
        BlzFrameSetTextAlignment(t, TEXT_JUSTIFY_CENTER, TEXT_JUSTIFY_MIDDLE)
        BlzFrameSetText(t, s or "")
        return t
    end

    -- Hover highlight overlay for any button
    local function attachHighlight(btn)
        local hl = BlzCreateFrameByType("BACKDROP", "", btn, "", 0)
        BlzFrameSetAllPoints(hl, btn)
        BlzFrameSetTexture(hl, TEX_HIGHLIGHT, 0, true)
        BlzFrameSetLevel(hl, 99)
        BlzFrameSetAlpha(hl, 255)
        BlzFrameSetVisible(hl, false)
        BlzFrameSetEnable(hl, false)

        local trigIn = CreateTrigger()
        BlzTriggerRegisterFrameEvent(trigIn, btn, FRAMEEVENT_MOUSE_ENTER)
        TriggerAddAction(trigIn, function()
            BlzFrameSetVisible(hl, true)
        end)

        local trigOut = CreateTrigger()
        BlzTriggerRegisterFrameEvent(trigOut, btn, FRAMEEVENT_MOUSE_LEAVE)
        TriggerAddAction(trigOut, function()
            BlzFrameSetVisible(hl, false)
        end)

        return hl
    end

    local function getPD(pid)
        if _G.PlayerData and PlayerData.Get then
            local ok, pd = pcall(PlayerData.Get, pid)
            if ok and pd then
                return pd
            end
        end
        _G.PLAYER_DATA = _G.PLAYER_DATA or {}
        _G.PLAYER_DATA[pid] = _G.PLAYER_DATA[pid] or {}
        return _G.PLAYER_DATA[pid]
    end

    local function getHero(pid)
        if _G.PlayerData and PlayerData.GetHero then
            return PlayerData.GetHero(pid)
        end
        if _G.PLAYER_DATA and PLAYER_DATA[pid] then
            return PLAYER_DATA[pid].hero
        end
        if _G.PlayerHero then
            return PlayerHero[pid]
        end
        return nil
    end

    local function ValidUnit(u)
        return u and GetUnitTypeId(u) ~= 0
    end

    -- New: simple helper to check if this player already has a hero
    local function hasHero(pid)
        local pd = getPD(pid)
        local u  = pd.hero or (PlayerHero and PlayerHero[pid])
        return u and GetUnitTypeId(u) ~= 0
    end
    local function repick(pid)
        local player = Player(pid)
        if hasHero(pid) then
            DisplayTextToPlayer(player,0,0,"Removed hero")
            RemoveUnit(PlayerData.GetHero(pid))
            PlayerData.Get(pid).hero = nil
            CTT.SetTrees(player, "none")
        else
        DisplayTextToPlayer(player,0,0,"No hero")
        end
    end
    --------------------------------------------------
    -- Slot UI refresh using SaveLoadSystem.Peek
    --------------------------------------------------
    local function getHeroIconPath(heroType)
        if heroType and HERO_ICON_BY_ID[heroType] then
            return HERO_ICON_BY_ID[heroType]
        end
        return TEX_ICON
    end

    local function refreshSlotsForPlayer(pid)
        local inst = UI[pid]
        if not inst or not inst.cells then
            return
        end

        local SL = rawget(_G, "SaveLoadSystem")

        for i = 1, #inst.cells do
            local cellData = inst.cells[i]
            if cellData then
                local labelText = "Empty"
                local iconPath  = TEX_ICON

                if SL and SL.Peek then
                    local snap, err = SL.Peek(pid, i)
                    if snap then
                        local heroType = snap.heroType or 0
                        local heroName = snap.heroName
                        if heroName and heroName ~= "" then
                            labelText = heroName
                        else
                            labelText = "Slot " .. tostring(i)
                        end
                        iconPath = getHeroIconPath(heroType)
                    else
                        labelText = "Empty"
                    end
                else
                    labelText = "Slot " .. tostring(i)
                end

                if cellData.icon then
                    BlzFrameSetTexture(cellData.icon, iconPath, 0, true)
                end
                if cellData.label then
                    BlzFrameSetText(cellData.label, labelText)
                end
            end
        end
    end

    local function setSelectedSlot(pid, slotIndex)
        local inst = UI[pid]
        if not inst or not inst.cells then
            return
        end
        inst.selectedSlot = slotIndex
        for i = 1, #inst.cells do
            local cellData = inst.cells[i]
            if cellData and cellData.selectHl then
                BlzFrameSetVisible(cellData.selectHl, i == slotIndex)
            end
        end
    end

    --------------------------------------------------
    -- Save + Create behaviour
    --------------------------------------------------
    local function saveCurrent(pid, slotIndex)
        local u = getHero(pid)
        if not u or GetUnitTypeId(u) == 0 then
            DisplayTextToPlayer(Player(pid), 0, 0, "No hero to save.")
            return
        end

        local SL = rawget(_G, "SaveLoadSystem")
        if SL and SL.Save then
            local ok, err = SL.Save(pid, nil, slotIndex or 1)
            if ok then
                DisplayTextToPlayer(Player(pid), 0, 0, "Saved to slot " .. tostring(slotIndex or 1) .. ".")
                refreshSlotsForPlayer(pid)
            else
                DisplayTextToPlayer(Player(pid), 0, 0, "Save failed for slot " .. tostring(slotIndex or 1) .. ".")
            end
            return
        end

        local S = rawget(_G, "SaveSystem")
        if S and S.SaveCurrent then
            pcall(S.SaveCurrent, pid)
            DisplayTextToPlayer(Player(pid), 0, 0, "Saved (legacy system).")
        else
            DisplayTextToPlayer(Player(pid), 0, 0, "Saved (placeholder).")
        end
    end

    local function createHeroIfNone(pid)
        local pd = getPD(pid)
        local u  = pd.hero or (PlayerHero and PlayerHero[pid])

        -- If they already have a hero, do not recreate; just inform them.
        if u and GetUnitTypeId(u) ~= 0 then
            DisplayTextToPlayer(
                Player(pid),
                0, 0,
                "You already have a hero. Re-pick options will be added later."
            )
            return
        end

        -- Start character creation flow
        if CharacterCreation and CharacterCreation.Begin then
            pcall(CharacterCreation.Begin, pid)
        end

        -- Intro flags
        if pd.yemmaIntroSeen ~= true then
            pd.yemmaIntroPending = true
        end

        -- Clear old boot text locally
        if GetLocalPlayer() == Player(pid) then
            ClearTextMessages()
        end

        -- Colors (fallbacks if globals are not defined)
        local COLOR_PURPLE = rawget(_G, "COLOR_PURPLE") or "|cFFB400FF"
        local COLOR_GOLD   = rawget(_G, "COLOR_GOLD")   or "|cFFFFD700"

        -- Intro message
        local msg =
            "Welcome to the Spirit Realm!\n\n" ..
            "• Speak with " .. COLOR_PURPLE .. "King Yemma|r at the desk to begin your first task.\n" ..
            "• Press " .. COLOR_GOLD .. "F|r near a Hub to open the Menu.\n" ..
            "• Press " .. COLOR_GOLD .. "L|r to open your Player Menu (Stats, Inventory, Save).\n" ..
            "• Press " .. COLOR_GOLD .. "P|r to toggle your DPS / Threat meter.\n" ..
            "• Press " .. COLOR_GOLD .. "O|r to toggle 3rd person Camera (recommended).\n" ..
            "Your journey starts here — prove your spirit’s strength and earn your way back to the living world!"

        if NeatMessageToPlayerTimed then
            NeatMessageToPlayerTimed(Player(pid), 10, msg)
        else
            DisplayTextToPlayer(Player(pid), 0, 0, msg)
        end

        -- Try to select the hero (after creation)
        local created = pd.hero or (PlayerHero and PlayerHero[pid]) or getHero(pid)
        if created and GetUnitTypeId(created) ~= 0 then
            if ValidUnit then
                if ValidUnit(created) then
                    SelectUnitAddForPlayer(created, Player(pid))
                end
            else
                SelectUnitAddForPlayer(created, Player(pid))
            end
        end

        pd.bootflow_active = false

        if ProcBus and ProcBus.Emit then
            ProcBus.Emit("OnBootflowFinished", { pid = pid, created = true })
        end
    end

    local function loadSlot(pid, index)
        -- New guard: do not load if a hero already exists
        if hasHero(pid) then
            DisplayTextToPlayer(
                Player(pid),
                0, 0,
                "You already have a hero. Re-pick options will be added later."
            )
            return
        end

        local SL = rawget(_G, "SaveLoadSystem")
        if SL and SL.Load then
            local ok, err = SL.Load(pid, index)
            if not ok then
                DisplayTextToPlayer(
                    Player(pid),
                    0, 0,
                    "Could not load slot " .. tostring(index) .. "."
                )
            end
            return
        end

        local S = rawget(_G, "SaveSystem")
        if S and S.LoadSlot then
            pcall(S.LoadSlot, pid, index)
        else
            DisplayTextToPlayer(Player(pid), 0, 0, "Slot " .. tostring(index) .. " selected.")
        end
    end

    --------------------------------------------------
    -- Public
    --------------------------------------------------
    function PlayerMenu_SaveModule.ShowInto(pid, contentFrame)
        -- tear down any existing instance
    if UI[pid] then
      if GetLocalPlayer() == Player(pid) then BlzFrameSetVisible(UI[pid].root, true) end

      return
    end
    local ui = { root = contentFrame }
    local labels = {}
    UI[pid] = ui
        if GetLocalPlayer() == Player(pid) then BlzFrameSetVisible(contentFrame, true) end
    BlzFrameSetTexture(contentFrame, TEX_BG_LIGHT, 0, true)
    BlzFrameSetEnable(contentFrame, true) -- background only
        -- inner panel inside shared content pane
        local inner = mkBackdrop(contentFrame, 0.001, 0.001, TEX_BG_LIGHT)
        BlzFrameSetPoint(inner, FRAMEPOINT_TOPLEFT,     contentFrame, FRAMEPOINT_TOPLEFT,     PAD_OUT, -PAD_OUT)
        BlzFrameSetPoint(inner, FRAMEPOINT_BOTTOMRIGHT, contentFrame, FRAMEPOINT_BOTTOMRIGHT, -PAD_OUT,  PAD_OUT)

        -- title
        local title = mkText(inner, "")
        BlzFrameSetPoint(title, FRAMEPOINT_TOPLEFT, inner, FRAMEPOINT_TOPLEFT, 0.010, -0.010)

        --------------------------------------------------
        -- Create button (cell + inner icon, independent config)
        --------------------------------------------------
        local createCell = mkBackdrop(inner, CREATE_CELL_W, CREATE_CELL_H, TEX_BG_LIGHT)
        BlzFrameSetPoint(
            createCell,
            FRAMEPOINT_TOPLEFT,
            inner,
            FRAMEPOINT_TOPLEFT,
            CREATE_BTN_OFFSET_X,
            CREATE_BTN_OFFSET_Y
        )

        local btnCreate = BlzCreateFrameByType("BUTTON", "", createCell, "", 0)
        BlzFrameSetAllPoints(btnCreate, createCell)
        attachHighlight(btnCreate)

        local createIcon = BlzCreateFrameByType("BACKDROP", "", btnCreate, "", 0)
        BlzFrameSetSize(createIcon, CREATE_ICON_W, CREATE_ICON_H)
        BlzFrameSetPoint(createIcon, FRAMEPOINT_CENTER, btnCreate, FRAMEPOINT_CENTER, 0, 0)
        BlzFrameSetTexture(createIcon, CREATE_TEX, 0, true)

        local trigC = CreateTrigger()
        BlzTriggerRegisterFrameEvent(trigC, btnCreate, FRAMEEVENT_CONTROL_CLICK)
        TriggerAddAction(trigC, function()
            debounce(btnCreate)
            createHeroIfNone(pid)
        end)

        --------------------------------------------------
        -- Save button (cell + inner icon, independent config)
        --------------------------------------------------
        local saveCell = mkBackdrop(inner, SAVE_CELL_W, SAVE_CELL_H, TEX_BG_LIGHT)
        BlzFrameSetPoint(
            saveCell,
            FRAMEPOINT_TOPRIGHT,
            inner,
            FRAMEPOINT_TOPRIGHT,
            SAVE_BTN_OFFSET_X,
            SAVE_BTN_OFFSET_Y
        )

        local btnSave = BlzCreateFrameByType("BUTTON", "", saveCell, "", 0)
        BlzFrameSetAllPoints(btnSave, saveCell)
        attachHighlight(btnSave)

        local saveIcon = BlzCreateFrameByType("BACKDROP", "", btnSave, "", 0)
        BlzFrameSetSize(saveIcon, SAVE_ICON_W, SAVE_ICON_H)
        BlzFrameSetPoint(saveIcon, FRAMEPOINT_CENTER, btnSave, FRAMEPOINT_CENTER, 0, 0)
        BlzFrameSetTexture(saveIcon, SAVE_TEX, 0, true)

        local trigS = CreateTrigger()
        BlzTriggerRegisterFrameEvent(trigS, btnSave, FRAMEEVENT_CONTROL_CLICK)
        TriggerAddAction(trigS, function()
            debounce(btnSave)
            local inst = UI[pid]
            local slotIndex = (inst and inst.selectedSlot) or 1
            saveCurrent(pid, slotIndex)
        end)
                --------------------------------------------------
        -- Repick Button (cell + inner icon, independent config)
        --------------------------------------------------
        local repickCell = mkBackdrop(inner, REPICK_CELL_W, REPICK_CELL_H, TEX_BG_LIGHT)
        BlzFrameSetPoint(
            repickCell,
            FRAMEPOINT_TOPRIGHT,
            inner,
            FRAMEPOINT_TOPRIGHT,
            REPICK_BTN_OFFSET_X,
            REPICK_BTN_OFFSET_Y
        )

        local btnrepick = BlzCreateFrameByType("BUTTON", "", repickCell, "", 0)
        BlzFrameSetAllPoints(btnrepick, repickCell)
        attachHighlight(btnrepick)

        local repickIcon = BlzCreateFrameByType("BACKDROP", "", btnrepick, "", 0)
        BlzFrameSetSize(repickIcon, REPICK_ICON_W, REPICK_ICON_H)
        BlzFrameSetPoint(repickIcon, FRAMEPOINT_CENTER, btnrepick, FRAMEPOINT_CENTER, 0, 0)
        BlzFrameSetTexture(repickIcon, REPICK_TEX, 0, true)

        local trigS = CreateTrigger()
        BlzTriggerRegisterFrameEvent(trigS, btnrepick, FRAMEEVENT_CONTROL_CLICK)
        TriggerAddAction(trigS, function()
            debounce(btnrepick)
            repick(pid)

        end)

        --------------------------------------------------
        -- Grid anchor
        --------------------------------------------------
        local anchor = BlzCreateFrameByType("FRAME", "", inner, "", 0)
        BlzFrameSetSize(anchor, 0.001, 0.001)
        BlzFrameSetPoint(anchor, FRAMEPOINT_TOPLEFT, inner, FRAMEPOINT_TOPLEFT, 0.010, -0.070)

        -- cells
        local cells = {}
        local idx = 0
        for r = 1, GRID_ROWS do
            for c = 1, GRID_COLS do
                idx = idx + 1

                local cell = mkBackdrop(inner, CELL_W, CELL_H, TEX_BG_LIGHT)
                local xOff = (c - 1) * (CELL_W + PAD_CELL)
                local yOff = -((r - 1) * (CELL_H + PAD_CELL))
                BlzFrameSetPoint(cell, FRAMEPOINT_TOPLEFT, anchor, FRAMEPOINT_TOPLEFT, xOff, yOff)

                local icon = mkBackdrop(cell, ICON_W, ICON_H, TEX_ICON)
                BlzFrameSetPoint(icon, FRAMEPOINT_CENTER, cell, FRAMEPOINT_CENTER, 0, 0)

                local lab = mkText(cell, "Empty")
                BlzFrameSetPoint(lab, FRAMEPOINT_RIGHT, cell, FRAMEPOINT_RIGHT, -0.01, -0.030)

                local btn = BlzCreateFrameByType("BUTTON", "", cell, "", 0)
                BlzFrameSetAllPoints(btn, cell)
                attachHighlight(btn)

                -- Selection highlight (always bound to cell size)
                local selHl = BlzCreateFrameByType("BACKDROP", "", cell, "", 0)
                BlzFrameSetAllPoints(selHl, cell)
                BlzFrameSetTexture(selHl, TEX_HIGHLIGHT, 0, true)
                BlzFrameSetLevel(selHl, 90)
                BlzFrameSetAlpha(selHl, 200)
                BlzFrameSetVisible(selHl, false)
                BlzFrameSetEnable(selHl, false)

                local trg = CreateTrigger()
                BlzTriggerRegisterFrameEvent(trg, btn, FRAMEEVENT_CONTROL_CLICK)
                local slotIndex = idx
                TriggerAddAction(trg, function()
                    debounce(btn)
                    local inst = UI[pid]
                    if not inst then
                        return
                    end

                    if inst.selectedSlot == slotIndex then
                        -- second click on same slot = load
                        loadSlot(pid, slotIndex)
                    else
                        -- first click selects this slot
                        setSelectedSlot(pid, slotIndex)
                        DisplayTextToPlayer(
                            Player(pid),
                            0, 0,
                            "Selected slot " .. tostring(slotIndex) .. " (click again to load)."
                        )
                    end
                end)

                cells[idx] = {
                    cell     = cell,
                    icon     = icon,
                    label    = lab,
                    button   = btn,
                    selectHl = selHl,
                }
            end
        end

        UI[pid] = { root = inner, cells = cells, selectedSlot = nil }

        -- Fill slot icons + names from saved data
        refreshSlotsForPlayer(pid)

        if GetLocalPlayer() == Player(pid) then
            BlzFrameSetVisible(inner, true)
        end
    end

    function PlayerMenu_SaveModule.Hide(pid)
        local ref = UI[pid]
        if not ref then
            return
        end
        if GetLocalPlayer() == Player(pid) then
            BlzFrameSetVisible(ref.root, false)
        end
        UI[pid] = nil
    end

    -- Optional external refresh API if you ever need it
    function PlayerMenu_SaveModule.Refresh(pid)
        refreshSlotsForPlayer(pid)
    end
end

if Debug and Debug.endFile then Debug.endFile() end
