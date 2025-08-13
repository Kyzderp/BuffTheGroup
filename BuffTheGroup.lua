function btg.OnAddOnLoaded(eventCode, addonName)
    if (addonName ~= btg.name) then return end

    EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_ADD_ON_LOADED)

    btg.savedVars = ZO_SavedVars:NewCharacterIdSettings("BuffTheGroupSavedVariables", btg.variableVersion, nil, btg.defaults, GetWorldName())
    -- btg.savedVars = ZO_SavedVars:NewAccountWide("BuffTheGroupSavedVariables", btg.variableVersion, nil, btg.defaults, nil, GetWorldName())
    btg.InitializeControls()
    SLASH_COMMANDS["/btg"] = btg.HandleCommandInput
    SLASH_COMMANDS["/btgrefresh"] = btg.CheckActivation

    EVENT_MANAGER:RegisterForEvent(btg.name, EVENT_PLAYER_ACTIVATED, btg.CheckActivation)
    EVENT_MANAGER:RegisterForEvent(btg.name, EVENT_RAID_TRIAL_STARTED, btg.CheckActivation)
    btg.buildMenu()
end

function btg.HandleCommandInput(args)
    btg.savedVars.enabled = not btg.savedVars.enabled
    CHAT_SYSTEM:AddMessage("[BTG] " .. (btg.savedVars.enabled and "Enabled" or "Disabled"))
    btg.CheckActivation()
end

function btg.CheckActivation(eventCode)
    -- Check wiki.esoui.com/AvA_Zone_Detection if we want to enable this for PvP
    local zoneId = GetZoneId(GetUnitZoneIndex("player"))
    if (((btgData.zones[zoneId] and GetGroupSize() > 1) or btg.debug) and btg.savedVars.enabled) then
        btg.Reset()

        if (not btg.showUI) then
            btg.showUI = true

            EVENT_MANAGER:AddFilterForEvent(btg.name, EVENT_UNIT_CREATED, REGISTER_FILTER_UNIT_TAG_PREFIX, "group")
            EVENT_MANAGER:RegisterForEvent(btg.name, EVENT_GROUP_MEMBER_ROLE_CHANGED, btg.GroupMemberRoleChanged)
            EVENT_MANAGER:RegisterForEvent(btg.name, EVENT_GROUP_SUPPORT_RANGE_UPDATE, btg.GroupSupportRangeUpdate)
            EVENT_MANAGER:RegisterForEvent(btg.name, EVENT_EFFECT_CHANGED, btg.EffectChanged)
            EVENT_MANAGER:RegisterForUpdate(btg.name .. "Cycle", 100, btg.refreshUI)

            if (not btg.debug) then
                EVENT_MANAGER:AddFilterForEvent(btg.name, EVENT_EFFECT_CHANGED, REGISTER_FILTER_UNIT_TAG_PREFIX, "group")
            end
        end
        for index, fragment in pairs(btg.fragments) do
            if (btg.savedVars.trackedBuffs[index]) then
                SCENE_MANAGER:GetScene("hud"):AddFragment(fragment)
                SCENE_MANAGER:GetScene("hudui"):AddFragment(fragment)
            else
                SCENE_MANAGER:GetScene("hud"):RemoveFragment(fragment)
                SCENE_MANAGER:GetScene("hudui"):RemoveFragment(fragment)
            end
        end
    else
        if (btg.showUI) then
            btg.showUI = false

            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_UNIT_CREATED)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_GROUP_MEMBER_JOINED)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_GROUP_MEMBER_LEFT)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_GROUP_MEMBER_ROLE_CHANGED)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_GROUP_SUPPORT_RANGE_UPDATE)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_EFFECT_CHANGED)

            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_UNIT_ATTRIBUTE_VISUAL_ADDED)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_UNIT_ATTRIBUTE_VISUAL_REMOVED)
            EVENT_MANAGER:UnregisterForEvent(btg.name, EVENT_UNIT_ATTRIBUTE_VISUAL_UPDATED)
        end
        for _, fragment in pairs(btg.fragments) do
            SCENE_MANAGER:GetScene("hud"):RemoveFragment(fragment)
            SCENE_MANAGER:GetScene("hudui"):RemoveFragment(fragment)
        end
    end
end

function btg.GroupUpdate(eventCode)
    zo_callLater(btg.CheckActivation, 500)
end

function btg.GroupMemberRoleChanged(eventCode, unitTag, newRole)
    local unit = btg.units[unitTag]
    if (unit) then
        for i, _ in pairs(btgData.buffs) do
            local panelWrapper = btg.frames[i].panels[unit.panelId]
            if panelWrapper then
                panelWrapper.role:SetTexture(btgData.roleIcons[newRole])
            end
            zo_callLater(btg.CheckActivation, 500)
        end
    end
end

function btg.GroupSupportRangeUpdate(eventCode, unitTag, status)
    if (btg.units[unitTag]) then
        for i, _ in pairs(btgData.buffs) do
            btg.UpdateRange(i, btg.units[unitTag].panelId, status)
        end
    end
end

function btg.refreshUI()
    for i, _ in pairs(btgData.buffs) do
        local unitsWithBuff = 0
        local minBuffDuration = 999
        local minBuffEndTime
        for unitTag, unit in pairs(btg.units) do
            if (btg.savedVars.minimalMode) then
                local buffData = unit.buffs[i]
                if (buffData and buffData.hasBuff) then
                    unitsWithBuff = unitsWithBuff + 1
                    if (minBuffDuration > buffData.buffDuration) then
                        minBuffDuration = buffData.buffDuration
                        minBuffEndTime = buffData.endTime
                    end
                end
            else
                btg.UpdateStatus(i, unitTag)
            end
        end
        if (btg.savedVars.minimalMode) then
            btg.UpdatePercent(i, unitsWithBuff, minBuffDuration, minBuffEndTime)
        end
    end
end

function btg.EffectChanged(eventCode, changeType, effectSlot, effectName, unitTag, beginTime, endTime, stackCount, iconName, buffType, effectType, abilityType, statusEffectType, unitName, unitId, abilityId, sourceType)
    for index, buffId in pairs(btgData.buffs) do
        if (btg.savedVars.trackedBuffs[index]) then
            local nameMatches = (zo_strformat(SI_ABILITY_NAME, effectName) == btgData.buffNames[index])
            local idMatches = (buffId == abilityId)
            local iconMatches = (iconName ~= nil and iconName ~= "" and btgData.buffIcons[index] ~= nil and iconName == btgData.buffIcons[index])
            if ((idMatches or nameMatches or iconMatches) and btg.units[unitTag]) then
                if index < 1000 then
                    if (changeType == EFFECT_RESULT_FADED) then
                        btg.units[unitTag].buffs[index].hasBuff = false
                        btg.units[unitTag].buffs[index].endTime = 0
                    elseif ((changeType == EFFECT_RESULT_GAINED or changeType == EFFECT_RESULT_UPDATED) and (beginTime == 0 or endTime == 0 or beginTime == endTime)) then -- gained permanent (or decaying) effect
                        btg.units[unitTag].buffs[index].hasBuff = true
                        btg.units[unitTag].buffs[index].endTime = -1
                        btg.units[unitTag].buffs[index].buffDuration = -1
                    else
                        btg.units[unitTag].buffs[index].hasBuff = true
                        btg.units[unitTag].buffs[index].endTime = endTime
                        btg.units[unitTag].buffs[index].buffDuration = (endTime > 0 and beginTime > 0) and (endTime - beginTime) or (GetAbilityDuration(abilityId) / 1000)
                    end
                else
                    -- is a decaying buff being tracked
                    if     (changeType == EFFECT_RESULT_GAINED) then
                        btg.units[unitTag].buffs[index].hasBuff = true
                        btg.units[unitTag].buffs[index].endTime = -1
                        btg.units[unitTag].buffs[index].buffDuration = -1
                    elseif (changeType == EFFECT_RESULT_FADED) then
                        local cooldownId = btgData.buffDecayedIDs[index]
                        btg.units[unitTag].buffs[index].hasBuff = true
                        btg.units[unitTag].buffs[index].endTime = GetGameTimeMilliseconds() / 1000 + GetAbilityDuration(cooldownId) / 1000 - GetAbilityDuration(abilityId) / 1000
                        btg.units[unitTag].buffs[index].buffDuration = GetAbilityDuration(cooldownId) / 1000
                    end
                end
            end
        end
    end
end

function btg.OnMoveStop(i, frame)
    btg.savedVars.framePositions[i].left = frame:GetLeft()
    btg.savedVars.framePositions[i].top = frame:GetTop()
end

function btg.InitializeControls()
    local wm = GetWindowManager()

    for i, _ in pairs(btgData.buffs) do
        local frame = wm:CreateControlFromVirtual("btgFrame" .. i, nil, "btgFrame")
        frame:SetMouseEnabled(btg.savedVars.unlockUI)

        frame:SetHandler("OnMoveStop", function () btg.OnMoveStop(i, frame) end)

        btg.frames[i] =
        {
            frame = frame,
            panels = {},
        }

        -- Minimal mode backdrop styling
        _G["btgFrame" .. i .. "MinimalBackdrop"]:SetEdgeColor(0, 0, 0, 0)
        _G["btgFrame" .. i .. "MinimalBackdrop"]:SetCenterColor(0, 0, 0, 0.5)

        -- Create a pooled control set for this buff's panels
        local function factory(pool)
            -- Create a uniquely named control per buff to avoid cross-pool name collisions
            local control = ZO_ObjectPool_CreateNamedControl("btgPanel" .. i .. "_", "btgPanel", pool, frame)
            -- cache common children
            control.bg = control:GetNamedChild("Backdrop")
            control.name = control:GetNamedChild("Name")
            control.role = control:GetNamedChild("Role")
            control.stat = control:GetNamedChild("Stat")
            -- default styling
            control.bg:SetEdgeColor(0, 0, 0, 0)
            control.bg:SetCenterColor(0, 0, 0, 0.5)
            control.stat:SetColor(1, 1, 1, 1)
            control.stat:SetText("0")
            control:SetHidden(true)
            return control
        end

        local function reset(control)
            control:ClearAnchors()
            control:SetHidden(true)
        end

        btg.frames[i].panelPool = ZO_ObjectPool:New(factory, reset)

        frame:ClearAnchors()
        frame:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, btg.savedVars.framePositions[i].left, btg.savedVars.framePositions[i].top)

        btg.fragments[i] = ZO_HUDFadeSceneFragment:New(frame)
    end
end

function btg.LockOrUnlockUI()
    local unlocked = btg.savedVars.unlockUI
    for i, frame in ipairs(btg.frames) do
        local control = frame.frame
        control:SetMouseEnabled(unlocked)
    end
end

function btg.Reset()
    -- Release all pooled panels and clear current panel references
    for i, _ in pairs(btgData.buffs) do
        if btg.frames[i].panelPool then
            btg.frames[i].panelPool:ReleaseAllObjects()
        end
        btg.frames[i].panels = {}
    end

    btg.groupSize = GetGroupSize()
    btg.units = {}

    for i, _ in pairs(btgData.buffs) do
        _G["btgFrame" .. i .. "Icon"]:SetTexture(btgData.buffIcons[i])
        _G["btgFrame" .. i .. "MinimalBackdrop"]:SetHidden(not btg.savedVars.minimalMode)
        _G["btgFrame" .. i .. "Percent"]:SetHidden(not btg.savedVars.minimalMode)
    end

    local panelIndex = 1
    for j = 1, GROUP_SIZE_MAX do
        if (j <= btg.groupSize or j == 1 and btg.groupSize == 0) then
            local unitTag = (j == 1 and btg.groupSize == 0) and "player" or GetGroupUnitTagByIndex(j)
            if (unitTag) then
                if (not btg.savedVars.showOnlyDPS or GetGroupMemberSelectedRole(unitTag) == LFG_ROLE_DPS) then
                    btg.units[unitTag] =
                    {
                        panelId = panelIndex,
                        self = AreUnitsEqual("player", unitTag),
                        buffs = {},
                    }
                    panelIndex = panelIndex + 1
                    for i, _ in pairs(btgData.buffs) do
                        btg.units[unitTag].buffs[i] =
                        {
                            hasBuff = false,
                            endTime = 0,
                            buffDuration = 0,
                        }
                    end
                end
            end
        end
    end

    for i, _ in pairs(btgData.buffs) do
        if not btg.savedVars.minimalMode then
            panelIndex = 1
            for j = 1, GROUP_SIZE_MAX do
                local soloPanel = j == 1 and btg.groupSize == 0
                local unitTag = (soloPanel) and "player" or GetGroupUnitTagByIndex(j)
                if (not btg.savedVars.showOnlyDPS or GetGroupMemberSelectedRole(unitTag) == LFG_ROLE_DPS) then
                    if (j <= btg.groupSize or soloPanel) then
                        -- Acquire a panel from the pool
                        local control = btg.frames[i].panelPool:AcquireObject()
                        local panelWrapper =
                        {
                            panel = control,
                            bg = control.bg,
                            name = control.name,
                            role = control.role,
                            stat = control.stat,
                        }
                        btg.frames[i].panels[panelIndex] = panelWrapper

                        panelWrapper.name:SetText(GetUnitDisplayName(unitTag))
                        panelWrapper.role:SetTexture(btgData.roleIcons[GetGroupMemberSelectedRole(unitTag)])

                        -- Positioning
                        if (panelIndex == 1) then
                            panelWrapper.panel:SetAnchor(TOPLEFT, btg.frames[i].frame, TOPLEFT, 0, 0)
                        elseif (panelIndex <= btg.savedVars.maxRows) then
                            panelWrapper.panel:SetAnchor(TOPLEFT, btg.frames[i].panels[panelIndex - 1].panel, BOTTOMLEFT, 0, 0)
                        else
                            panelWrapper.panel:SetAnchor(TOPLEFT, btg.frames[i].panels[panelIndex - btg.savedVars.maxRows].panel, TOPRIGHT, 0, 0)
                        end

                        panelWrapper.panel:SetHidden(false)

                        btg.UpdateStatus(i, unitTag)
                        btg.UpdateRange(i, panelIndex, IsUnitInGroupSupportRange(unitTag))

                        panelIndex = panelIndex + 1
                    end
                end
            end
        end
    end
end

function btg.UpdateStatus(buffIndex, unitTag)
    local unit = btg.units[unitTag]
    local buffData = unit.buffs[buffIndex]
    local panel = btg.frames[buffIndex].panels[unit.panelId]
    if not panel then return end
    local now = GetFrameTimeMilliseconds() / 1000

    if (buffData.endTime) then
        local buffRemaining = buffData.endTime - now

        local startR, startG, startB = btg.savedVars.startR, btg.savedVars.startG, btg.savedVars.startB
        local endR, endG, endB = btg.savedVars.endR, btg.savedVars.endG, btg.savedVars.endB

        local progress = btg.savedVars.gradientMode and btgUtil.Clamp(1 - buffRemaining / buffData.buffDuration, 0, 1) or 0
        local r, g, b = (btg.savedVars.gradientMode and btgUtil.Interpolate(startR, endR, progress) or startR) / 255,
            (btg.savedVars.gradientMode and btgUtil.Interpolate(startG, endG, progress) or startG) / 255,
            (btg.savedVars.gradientMode and btgUtil.Interpolate(startB, endB, progress) or startB) / 255

        if (buffRemaining > 0) then
            panel.stat:SetText(string.format("%.1f", buffRemaining))
            if (unit.self) then
                panel.bg:SetCenterColor(r, g, b, 1 - 0.4 * progress)
            else
                panel.bg:SetCenterColor(r, g, b, 0.8 - 0.5 * progress)
            end
        elseif (buffData.endTime == -1) then
            panel.stat:SetText("")
            if (unit.self) then
                panel.bg:SetCenterColor(r, g, b, 1)
            else
                panel.bg:SetCenterColor(r, g, b, 0.8)
            end
        else
            panel.bg:SetCenterColor(0, 0, 0, 0.5)
            panel.stat:SetText("0")
            if (not buffData.hasBuff) then
                buffData.endTime = nil
            end
        end
    end
end

function btg.UpdatePercent(buffIndex, unitsWithBuff, minBuffDuration, minBuffEndTime)
    _G["btgFrame" .. buffIndex .. "Percent"]:SetText(string.format("%i%%", unitsWithBuff * 100 / btg.groupSize))
    _G["btgFrame" .. buffIndex .. "MinimalBackdrop"]:SetCenterColor(0, 0, 0, 0.5)

    local now = GetFrameTimeMilliseconds() / 1000

    if (minBuffEndTime) then
        local buffRemaining = minBuffEndTime - now

        local startR, startG, startB = btg.savedVars.startR, btg.savedVars.startG, btg.savedVars.startB
        local endR, endG, endB = btg.savedVars.endR, btg.savedVars.endG, btg.savedVars.endB

        local progress = btg.savedVars.gradientMode and btgUtil.Clamp(1 - buffRemaining / minBuffDuration, 0, 1) or 0
        local r, g, b = (btg.savedVars.gradientMode and btgUtil.Interpolate(startR, endR, progress) or startR) / 255,
            (btg.savedVars.gradientMode and btgUtil.Interpolate(startG, endG, progress) or startG) / 255,
            (btg.savedVars.gradientMode and btgUtil.Interpolate(startB, endB, progress) or startB) / 255

        if (buffRemaining > 0) then
            _G["btgFrame" .. buffIndex .. "MinimalBackdrop"]:SetCenterColor(r, g, b, 1 - 0.4 * progress)
        elseif (minBuffEndTime == -1) then
            _G["btgFrame" .. buffIndex .. "MinimalBackdrop"]:SetCenterColor(r, g, b, 1)
        else
            _G["btgFrame" .. buffIndex .. "Percent"]:SetText(string.format("%i%%", 0))
            _G["btgFrame" .. buffIndex .. "MinimalBackdrop"]:SetCenterColor(0, 0, 0, 0.5)
        end
    end
end

function btg.UpdateRange(buffIndex, panelId, status)
    local panelWrapper = btg.frames[buffIndex].panels[panelId]
    if not panelWrapper then return end
    if (status) then
        panelWrapper.panel:SetAlpha(1)
    else
        panelWrapper.panel:SetAlpha(0.5)
    end
end

EVENT_MANAGER:RegisterForEvent(btg.name, EVENT_ADD_ON_LOADED, btg.OnAddOnLoaded)
