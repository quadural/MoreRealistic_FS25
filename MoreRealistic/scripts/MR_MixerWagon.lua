MixerWagon.mrLoadMrValues = function(self, xmlFile)

    self.mrIsMrMixerWagon = hasXMLProperty(xmlFile, "vehicle.mrMixerWagon")
    if self.mrIsMrMixerWagon then
        self.mrMixerWagonIdlePower = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#idlePower") or 5
        self.mrMixerWagonMixingPowerFx = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#mixingPowerFx") or 1
        self.mrMixerWagonUnloadingPower = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#unloadingPower") or 0
        self.mrMixerWagonLoadingArmBaleTriggerIndex = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#loadingArmBaleTriggerIndex")
        self.mrMixerWagonLoadingArmBaleTriggerPower = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#loadingArmBaleTriggerPower") or 20
        self.mrMixerWagonLoadingArmShovelPower = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#loadingArmShovelPower") or 30
        self.mrMixerWagonMixingRotorRPM = getXMLFloat(xmlFile, "vehicle.mrMixerWagon#mixingRotorRPM") --only for moving fill plane, overrides the rpm from the "animationNodes". Set this to 0 to disable the effect
        local rawIndices = getXMLString(xmlFile, "vehicle.mrMixerWagon#animationNodeIndices") --if nothing provided, the fill plane effect is centered

        if rawIndices ~= nil and rawIndices ~= "" then
            local indices = {}
            -- Parse space-separated numbers (e.g., "1 2") into a Lua table { 1, 2 }
            for numStr in string.gmatch(rawIndices, "%d+") do
                table.insert(indices, tonumber(numStr))
            end

            if #indices > 0 then
                self.mrMixerWagonVisualXmlIndices = indices
            end
        end


    end

end


MixerWagon.mrGetActiveConsumedPtoPower = function(self)

    local spec = self.spec_mixerWagon

    local tipState = self:getTipState()
    local isTurnedOn = self:getIsTurnedOn()
    local isDischarging = tipState == Trailer.TIPSTATE_OPENING or tipState == Trailer.TIPSTATE_OPEN

    local neededPower = 0

    if spec.activeTimer > 0 or isTurnedOn or isDischarging then

        self.mrPowerConsumerForcePtoRpm = true

        neededPower = self.mrMixerWagonIdlePower

        if isDischarging then
            neededPower = neededPower + self.mrMixerWagonUnloadingPower
        end

        local mixingPower = self.mrMixerWagonMixingPowerFx * 6 * math.pow(MixerWagon.mrGetContentMass(spec), 0.9)

        if self.mrMixerWagonLoadingArmBaleTriggerIndex~=nil then
            if MixerWagon.mrIsBaleTriggerInUse(self, self.mrMixerWagonLoadingArmBaleTriggerIndex) then
                neededPower = neededPower + self.mrMixerWagonLoadingArmBaleTriggerPower
            end
        end

        if self.mrMixerWagonLoadingArmShovelPower>0 and MixerWagon.mrIsShovelInUse(self) then
            neededPower = neededPower + self.mrMixerWagonLoadingArmShovelPower
        end

        neededPower = neededPower + mixingPower

    end

    return neededPower

end



---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : 2000L of straw (80kg) + 5000L of silage (3750kg) + 5000L of hay (300kg) doesn't mean 12000L of forage/TMR (5280kg)
-- we should get 4130kg == 9386L of TMR
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

MixerWagon.addFillUnitFillLevel = function(self, superFunc, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
    local spec = self.spec_mixerWagon

    if fillUnitIndex ~= spec.fillUnitIndex then
        return superFunc(self, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
    end

    if #spec.mixerWagonFillTypes == 0 then
        if fillLevelDelta ~= 0 and self:getIsSynchronized() then
            spec.activeTimer = spec.activeTimerMax
        end

        return superFunc(self, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
    end

    local oldFillLevel = self:getFillUnitFillLevel(fillUnitIndex)

    local mixerWagonFillType = spec.fillTypeToMixerWagonFillType[fillTypeIndex]

    -- allow to put forage back to mixer. Split it up into valid forage mixing ratios
    if fillTypeIndex == FillType.FORAGE and fillLevelDelta > 0 then
        for _, entry in pairs(spec.mixerWagonFillTypes) do
            local delta = fillLevelDelta * entry.ratio
            self:addFillUnitFillLevel(farmId, fillUnitIndex, delta, next(entry.fillTypes), toolType, fillPositionData)
        end

        return fillLevelDelta
    end

    if mixerWagonFillType == nil then
        -- used for discharge
        if fillLevelDelta < 0 and oldFillLevel > 0 then
            -- remove values from all fill types such that the ratio doesn't change
            fillLevelDelta = math.max(fillLevelDelta, -oldFillLevel)

            local newFillLevel = 0
            for _, entry in pairs(spec.mixerWagonFillTypes) do --MR : better readability code + take into account mrFillMass too (discharging time here)
                local ratio = fillLevelDelta/oldFillLevel --ratio is negative here
                entry.fillLevel = entry.fillLevel * math.max(0, 1 + ratio)
                entry.mrFillMass = entry.mrFillMass * math.max(0, 1 + ratio)
                newFillLevel = newFillLevel + entry.fillLevel
            end

            if newFillLevel < 0.1 then
                for _, entry in pairs(spec.mixerWagonFillTypes) do
                    entry.fillLevel = 0
                    entry.mrFillMass = 0 --MR : take into account mrFillMass too
                end
                fillLevelDelta = -oldFillLevel
            end

            self:raiseDirtyFlags(spec.dirtyFlag)
            local ret = superFunc(self, farmId, fillUnitIndex, fillLevelDelta, fillTypeIndex, toolType, fillPositionData)
            return ret
        end

        return 0
    end

    --MR : better optimized code + store the mass of the product added
    local desc = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex) --MR : we need the "massPerLiter"
    if fillLevelDelta > 0 then
        local capacity = self:getFillUnitCapacity(fillUnitIndex)
        local free = capacity - oldFillLevel
        fillLevelDelta = math.min(free, fillLevelDelta)
        mixerWagonFillType.fillLevel = mixerWagonFillType.fillLevel + fillLevelDelta

        --tons. We want to store the mass of "ingredients"
        mixerWagonFillType.mrFillMass = mixerWagonFillType.mrFillMass + desc.massPerLiter * fillLevelDelta

        if self:getIsSynchronized() then
            spec.activeTimer = spec.activeTimerMax
        end
    else
        mixerWagonFillType.fillLevel = math.max(0, mixerWagonFillType.fillLevel + fillLevelDelta)
        --discharging a single mixerWagonFillType
        mixerWagonFillType.mrFillMass = math.max(0, mixerWagonFillType.mrFillMass + desc.massPerLiter * fillLevelDelta)
    end

    local newFillLevel = 0
    for _, fillType in pairs(spec.mixerWagonFillTypes) do
        newFillLevel = newFillLevel + fillType.fillLevel
    end
    newFillLevel = math.clamp(newFillLevel, 0, self:getFillUnitCapacity(fillUnitIndex))

    local newFillType = FillType.UNKNOWN
    local isSingleFilled = false
    local isForageOk = false

    for _, fillType in pairs(spec.mixerWagonFillTypes) do
        if newFillLevel == fillType.fillLevel then
            isSingleFilled = true
            newFillType = next(mixerWagonFillType.fillTypes)
            break
        end
    end

    if not isSingleFilled then
        isForageOk = true
        for _, fillType in pairs(spec.mixerWagonFillTypes) do
            if fillType.fillLevel < fillType.minPercentage * newFillLevel - 0.01 or fillType.fillLevel > fillType.maxPercentage * newFillLevel + 0.01 then
                isForageOk = false
                break
            end
        end
    end

    if isForageOk then
        newFillType = FillType.FORAGE
    elseif not isSingleFilled then
        newFillType = FillType.FORAGE_MIXING
    end

    self:raiseDirtyFlags(spec.dirtyFlag)

    self:setFillUnitFillType(fillUnitIndex, newFillType)

    return superFunc(self, farmId, fillUnitIndex, newFillLevel-oldFillLevel, newFillType, toolType, fillPositionData)

end


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : takes into account BALE_SILAGE_MASS_FX
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.onUpdate = function(self, dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)
    local spec = self.spec_mixerWagon

    local tipState = self:getTipState()
    local isTurnedOn = self:getIsTurnedOn()
    local isDischarging = tipState == Trailer.TIPSTATE_OPENING or tipState == Trailer.TIPSTATE_OPEN

    if self:getIsPowered() and (spec.activeTimer > 0 or isTurnedOn or isDischarging) then
        spec.activeTimer = spec.activeTimer - dt
        g_animationManager:startAnimations(spec.mixAnimationNodes)
    else
        g_animationManager:stopAnimations(spec.mixAnimationNodes)
    end

    if self.isServer then

        local fillEffectsFillType = FillType.UNKNOWN
        if self:getFillUnitFreeCapacity(spec.fillUnitIndex) > 0 then
            for i=1, #spec.baleTriggers do
                local baleTrigger = spec.baleTriggers[i]
                if not baleTrigger.needsSetIsTurnedOn or self:getIsTurnedOn() then
                    for bale, _ in pairs(baleTrigger.balesInTrigger) do
                        local baleFillLevel = bale:getFillLevel()

                        --MR : takes into account silage bale BALE_SILAGE_MASS_FX
                        local fillType = bale:getFillType()
                        local desc = g_fillTypeManager:getFillTypeByIndex(fillType)
                        local mrFillFx = 1
                        if desc.name=="SILAGE" then
                            mrFillFx = RealisticMain.BALE_SILAGE_MASS_FX  --we want to convert a 1000kg silage bale to 1000kg of loose silage at 0.4 density
                        end
                        local deltaFillLevel = math.min(baleTrigger.pickupSpeed * dt * mrFillFx, baleFillLevel) --we don't want the pickup speed to be too fast with silage bales
                        deltaFillLevel = self:addFillUnitFillLevel(self:getOwnerFarmId(), spec.fillUnitIndex, deltaFillLevel, fillType, ToolType.BALE, nil)

                        deltaFillLevel = deltaFillLevel / mrFillFx --we want to convert from "silage bale liters" (coming from grass) to "silage" liters (density = 0.75)

                        baleFillLevel = baleFillLevel - deltaFillLevel

                        if baleFillLevel < 0.01 then
                            bale:delete()
                            baleTrigger.balesInTrigger[bale] = nil
                        else
                            bale:setFillLevel(baleFillLevel) --MR : no need to to that before checking if baleFillLevel<0.01
                        end

                        if baleTrigger.useEffect then
                            fillEffectsFillType = fillType
                        end
                    end
                end
            end
        end

        if fillEffectsFillType == FillType.UNKNOWN then
            if self.getIsShovelEffectState ~= nil then
                local state, fillType = self:getIsShovelEffectState()
                if state then
                    fillEffectsFillType = fillType
                end
            end
        end

        if spec.fillEffectsFillType ~= fillEffectsFillType then
            spec.fillEffectsFillType = fillEffectsFillType
            self:raiseDirtyFlags(spec.effectDirtyFlag)
        end
    end

    if self.isClient then
        local state = spec.fillEffectsFillType ~= FillType.UNKNOWN
        if state ~= spec.fillEffectsState then
            if state then
                g_effectManager:setEffectTypeInfo(spec.fillEffects, spec.fillEffectsFillType)
                g_effectManager:startEffects(spec.fillEffects)
            else
                g_effectManager:stopEffects(spec.fillEffects)
            end

            spec.fillEffectsState = state
        end

        if self.mrMixerWagonMixingRotorRPM==nil or self.mrMixerWagonMixingRotorRPM>0 then
            MixerWagon.mrUpdateMovingFillPlane(self, dt, self.mrMixerWagonMixingRotorRPM, self.mrMixerWagonVisualXmlIndices) --20261206 = moving effect of the fillplane while mixing
        end

    end
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : get the current mixer wagon content mass in tons
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrGetContentMass = function(spec_mixerWagon)
    local newMass = 0
    for _, entry in pairs(spec_mixerWagon.mixerWagonFillTypes) do
        newMass = newMass + entry.mrFillMass
    end
    return newMass
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : save the fillMass of each mixerWagonFillType
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrSaveToXMLFile = function(self, xmlFile, key, usedModNames)
    local spec = self.spec_mixerWagon

    for i, fillType in ipairs(spec.mixerWagonFillTypes) do
        local fillTypeKey = string.format("%s.fillType(%d)", key, i-1)
        xmlFile:setValue(fillTypeKey.."#mrFillMass", fillType.mrFillMass)
    end
end
MixerWagon.saveToXMLFile = Utils.appendedFunction(MixerWagon.saveToXMLFile, MixerWagon.mrSaveToXMLFile)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : load the fillMass of each mixerWagonFillType
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrOnPostLoad = function(self, savegame)
    local spec = self.spec_mixerWagon
    if savegame ~= nil then
        for i, entry in ipairs(spec.mixerWagonFillTypes) do
            local fillTypeKey = savegame.key..string.format(".mixerWagon.fillType(%d)#mrFillMass", i-1)
            local fillMass = savegame.xmlFile:getValue(fillTypeKey, 0)
            if fillMass > 0 then
                entry.mrFillMass = fillMass
            end
        end
    end
end
MixerWagon.onPostLoad = Utils.appendedFunction(MixerWagon.onPostLoad, MixerWagon.mrOnPostLoad)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : init the fillMass of each mixerWagonFillType to 0
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrOnLoad = function(self, savegame)
    local spec = self.spec_mixerWagon
    for i, entry in ipairs(spec.mixerWagonFillTypes) do
        entry.mrFillMass = 0
    end
end
MixerWagon.onLoad = Utils.appendedFunction(MixerWagon.onLoad, MixerWagon.mrOnLoad)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : send the fillMass of each mixerWagonFillType to client on join
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrOnWriteStream = function(self, streamId, connection)
    local spec = self.spec_mixerWagon
    for _, entry in ipairs(spec.mixerWagonFillTypes) do
        streamWriteFloat32(streamId, entry.mrFillMass)
    end
end
MixerWagon.onWriteStream = Utils.appendedFunction(MixerWagon.onWriteStream, MixerWagon.mrOnWriteStream)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : read the fillMass of each mixerWagonFillType from server on join
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrOnReadStream = function(self, streamId, connection)
    local spec = self.spec_mixerWagon
    for _, entry in ipairs(spec.mixerWagonFillTypes) do
        entry.mrFillMass = streamReadFloat32(streamId)
    end
end
MixerWagon.onReadStream = Utils.appendedFunction(MixerWagon.onReadStream, MixerWagon.mrOnReadStream)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : send the updated values of mrfillMass of each mixerWagonFillType to clients
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.onWriteUpdateStream = function(self, streamId, connection, dirtyMask)
    if not connection:getIsServer() then --we are on server side
        local spec = self.spec_mixerWagon
        if streamWriteBool(streamId, bit32.band(dirtyMask, spec.dirtyFlag) ~= 0) then
            for _, entry in ipairs(spec.mixerWagonFillTypes) do
                streamWriteFloat32(streamId, entry.fillLevel)
                streamWriteFloat32(streamId, entry.mrFillMass) --add mrfillMass to the updated stream
            end
        end

        if streamWriteBool(streamId, bit32.band(dirtyMask, spec.effectDirtyFlag) ~= 0) then
            streamWriteUIntN(streamId, spec.fillEffectsFillType, FillTypeManager.SEND_NUM_BITS)
        end
    end
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : read the updated values of mrfillMass of each mixerWagonFillType from server
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.onReadUpdateStream = function(self, streamId, timestamp, connection)
    if connection:getIsServer() then --we are on client side
        local spec = self.spec_mixerWagon
        if streamReadBool(streamId) then
            for _, entry in ipairs(spec.mixerWagonFillTypes) do
                local fillLevel = streamReadFloat32(streamId)
                local delta = fillLevel - entry.fillLevel
                if delta ~= 0 then
                    self:addFillUnitFillLevel(self:getOwnerFarmId(), spec.fillUnitIndex, delta, next(entry.fillTypes), ToolType.UNDEFINED, nil)
                end
                entry.mrFillMass = streamReadFloat32(streamId)
            end
        end

        if streamReadBool(streamId) then
            spec.fillEffectsFillType = streamReadUIntN(streamId, FillTypeManager.SEND_NUM_BITS)
        end
    end
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : add the path to the "mrfillMass" params i nthe savegame xml schema
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrInitSpecialization = function()
    local schemaSavegame = Vehicle.xmlSchemaSavegame
    schemaSavegame:register(XMLValueType.FLOAT, "vehicles.vehicle(?).mixerWagon.fillType(?)#mrFillMass", "Fill mass", 0)
end
MixerWagon.initSpecialization = Utils.appendedFunction(MixerWagon.initSpecialization, MixerWagon.mrInitSpecialization)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : refresh the mass display unit when the mixer wagon is activated (example : loading a game, the mixer wagon is already filled)
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrOnTurnedOn = function(self)
    if self.isClient then
        FillUnit.mrRefreshFillUnitDashboard(self, self.spec_mixerWagon.fillUnitIndex)
    end
end
MixerWagon.onTurnedOn = Utils.appendedFunction(MixerWagon.onTurnedOn, MixerWagon.mrOnTurnedOn)

--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : check if a given baleTrigger (identified by its xml index) is in use (example : front feeding arm trigger of a self propelled mixer wagon)
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrIsBaleTriggerInUse = function(self, baleTriggerIndex)

    --only works on server side
    local spec = self.spec_mixerWagon
    if spec ~= nil and spec.baleTriggers ~= nil then
        local baleTrigger = spec.baleTriggers[baleTriggerIndex]

        if baleTrigger ~= nil and next(baleTrigger.balesInTrigger) ~= nil then
            -- check if the trigger needs the vehicle to be turned on
            if baleTrigger.needsSetIsTurnedOn and not self:getIsTurnedOn() then
                return false
            end

            -- check if there is some remaining space in the wagon
            if self:getFillUnitFreeCapacity(spec.fillUnitIndex) > 0 then
                return true
            end
        end
    end

    return false

end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : check if a shovel is in use
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
MixerWagon.mrIsShovelInUse = function(self)
    if self.getIsShovelEffectState ~= nil then
        local isActive, _ = self:getIsShovelEffectState()
        return isActive
    end
    return false
end





---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR : visual moving effect of the fill plane / fill volume while mixing
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

--- Updates the dynamic FillVolume vertex deformation based on auger RPM and target animationNode indices
-- @param float dt Delta time in milliseconds
-- @param float rpm Optional auger rotation speed in RPM (falls back to animationNode rotSpeed, then 25 RPM if nil)
-- @param table animationNodeIndices Optional list of 1-based mixAnimationNodes indices (falls back to XML or single centered rotor)
MixerWagon.mrUpdateMovingFillPlane = function(self, dt, rpm, animationNodeIndices)
    if not self.isClient then
        return
    end

    local specMixer = self.spec_mixerWagon
    local specFillUnit = self.spec_fillUnit
    local specFillVolume = self.spec_fillVolume
    if specMixer == nil or specFillUnit == nil or specFillVolume == nil then
        return
    end

    local fillUnitIndex = specMixer.fillUnitIndex
    local fillUnit = specFillUnit.fillUnits[fillUnitIndex]
    if fillUnit == nil then
        return
    end

    if self.mrMixerVisualState == nil then
        self.mrMixerVisualState = {
            angle = 0,
            volumeData = nil,
            cachedIndicesKey = nil,
            volumeCenterX = 0.0,
            volumeCenterZ = 0.0,
            rotors = { { x = 0.0, z = 0.0, isHorizontal = false } },
            rotorOffsets = {},
            xmlRpm = nil
        }

        if specFillVolume.volumes ~= nil then
            for _, volume in ipairs(specFillVolume.volumes) do
                if volume.fillUnitIndex == fillUnitIndex and volume.volume ~= nil then
                    self.mrMixerVisualState.volumeData = volume
                    self.mrMixerVisualState.volumeCenterX, self.mrMixerVisualState.volumeCenterZ = MixerWagon.mrGetFillVolumeCenter(self, volume)
                    break
                end
            end
        end
    end

    local state = self.mrMixerVisualState
    local volumeData = state.volumeData
    if volumeData == nil or volumeData.volume == nil or fillPlaneAdd == nil then
        return
    end

    local tipState = self:getTipState()
    local isTurnedOn = self:getIsTurnedOn()
    local isDischarging = tipState == Trailer.TIPSTATE_OPENING or tipState == Trailer.TIPSTATE_OPEN

    if fillUnit.fillLevel <= 0 or not (specMixer.activeTimer > 0 or isTurnedOn or isDischarging) then
        return
    end

    local targetIndices = animationNodeIndices
    local hasExplicitIndices = (targetIndices ~= nil and #targetIndices > 0)
    local indicesKey = hasExplicitIndices and table.concat(targetIndices, ",") or "DEFAULT_CENTER"

    if state.cachedIndicesKey ~= indicesKey then
        state.cachedIndicesKey = indicesKey

        if hasExplicitIndices then
            state.rotors, state.xmlRpm = MixerWagon.mrGetRotorsFromIndices(self, volumeData.volume, targetIndices)
        else
            -- Fallback: single vertical rotor centered in the middle of the FillVolume tub
            state.rotors = { { x = state.volumeCenterX, z = state.volumeCenterZ, isHorizontal = false } }
            state.xmlRpm = nil
        end

        -- Generate phase and slight speed variance per rotor
        state.rotorOffsets = {}
        for i = 1, #state.rotors do
            if i == 1 then
                state.rotorOffsets[i] = {
                    phase = 0.0,
                    speedMult = 1.0,
                    radiusScale = 1.0
                }
            else
                state.rotorOffsets[i] = {
                    phase = 0.8 + math.random() * 4.6,
                    speedMult = 0.92 + math.random() * 0.16,
                    radiusScale = 0.85 + math.random() * 0.25
                }
            end
        end
    end

    local currentRpm = rpm or state.xmlRpm or 25.0
    if currentRpm <= 0 then
        return
    end

    local rotors = state.rotors
    local numRotors = #rotors
    local volumeNode = volumeData.volume
    local dtSeconds = dt * 0.001
    local angularVelocity = (currentRpm / 60.0) * (2.0 * math.pi)
    state.angle = state.angle + (angularVelocity * dtSeconds)

    local patchSize = 0.7
    local halfPatch = patchSize * 0.5
    local d1x, d1y, d1z = localDirectionToWorld(volumeNode, patchSize, 0, 0)
    local d2x, d2y, d2z = localDirectionToWorld(volumeNode, 0, 0, patchSize)

    local shiftAmount = (160.0 / math.max(1, numRotors * 0.7)) * (currentRpm / 25.0) * dtSeconds

    for i, rotor in ipairs(rotors) do
        local offsetData = state.rotorOffsets[i] or { phase = 0, speedMult = 1.0, radiusScale = 1.0 }
        local direction = (i % 2 == 1) and 1.0 or -1.0
        local rotorAngle = (state.angle * offsetData.speedMult * direction) + offsetData.phase

        if rotor.isHorizontal then
            -- Ignore the animationNode's front bearing position; center the waves along the FillVolume tub
            local centerX = state.volumeCenterX
            local centerZ = state.volumeCenterZ
            local zSlices = { centerZ - 1.1, centerZ, centerZ + 1.1 }
            local sliceShift = shiftAmount / #zSlices

            for s, sliceZ in ipairs(zSlices) do
                local slicePhase = rotorAngle + (s * 1.35)
                local liftX = math.sin(slicePhase) * 0.40 * offsetData.radiusScale
                local rollZ = math.cos(slicePhase) * 0.30

                local xA, yA, zA = localToWorld(volumeNode, (centerX + liftX) - halfPatch, 0, (sliceZ + rollZ) - halfPatch)
                local xB, yB, zB = localToWorld(volumeNode, (centerX - liftX) - halfPatch, 0, (sliceZ - rollZ) - halfPatch)

                fillPlaneAdd(volumeNode, sliceShift, xA, yA, zA, d1x, d1y, d1z, d2x, d2y, d2z)
                fillPlaneAdd(volumeNode, -sliceShift, xB, yB, zB, d1x, d1y, d1z, d2x, d2y, d2z)
            end
        else
            -- Vertical auger: localized circular wave around the rotor's actual (x, z) position
            local baseX = rotor.x or state.volumeCenterX
            local baseZ = rotor.z or state.volumeCenterZ
            local orbitRadiusX = 0.35 * offsetData.radiusScale
            local orbitRadiusZ = 0.35 * offsetData.radiusScale
            local offsetX = math.sin(rotorAngle) * orbitRadiusX
            local offsetZ = math.cos(rotorAngle) * orbitRadiusZ

            local xA, yA, zA = localToWorld(volumeNode, (baseX + offsetX) - halfPatch, 0, (baseZ + offsetZ) - halfPatch)
            local xB, yB, zB = localToWorld(volumeNode, (baseX - offsetX) - halfPatch, 0, (baseZ - offsetZ) - halfPatch)

            fillPlaneAdd(volumeNode, shiftAmount, xA, yA, zA, d1x, d1y, d1z, d2x, d2y, d2z)
            fillPlaneAdd(volumeNode, -shiftAmount, xB, yB, zB, d1x, d1y, d1z, d2x, d2y, d2z)
        end
    end

    if getHasShaderParameter(volumeNode, "uvOffset") then
        volumeData.uvPosition[1] = volumeData.uvPosition[1] + (currentRpm * 0.001) * dtSeconds
        setShaderParameter(volumeNode, "uvOffset", volumeData.uvPosition[1], volumeData.uvPosition[2], volumeData.uvPosition[3], 0, false)
    end
end




--- Resolves rotor Z-positions and average RPM from specific mixAnimationNodes indices
-- @param table vehicle Vehicle instance
-- @param integer volumeNode The FillVolume mesh node
-- @param table animationNodeIndices List of 1-based indices in spec_mixerWagon.mixAnimationNodes (e.g., { 1, 2 })
-- @return table rotorZPositions List of local Z coordinates relative to volumeNode
-- @return float detectedRpm Average RPM read from the specified nodes (or nil if none)
MixerWagon.mrGetRotorsFromIndices = function(vehicle, volumeNode, animationNodeIndices)
    local specMixer = vehicle.spec_mixerWagon
    if specMixer == nil or specMixer.mixAnimationNodes == nil or volumeNode == nil or animationNodeIndices == nil then
        return { { z = 0.0, isHorizontal = false } }, nil
    end

    local rotors = {}
    local totalRpm = 0
    local rpmCount = 0

    for _, index in ipairs(animationNodeIndices) do
        local animNode = specMixer.mixAnimationNodes[index]
        if animNode ~= nil then
            local foundValidNode = false

            -- Detect whether this rotor spins horizontally (X-axis = 1 or Z-axis = 3) or vertically (Y-axis = 2)
            local isHorizontal = false
            if animNode.rotAxis == 1 or animNode.rotAxis == 3 then
                isHorizontal = true
            elseif type(animNode.rotSpeed) == "table" then
                local rx = math.abs(animNode.rotSpeed[1] or 0)
                local ry = math.abs(animNode.rotSpeed[2] or 0)
                local rz = math.abs(animNode.rotSpeed[3] or 0)
                if math.max(rx, rz) > ry then
                    isHorizontal = true
                end
            end

            if type(animNode.nodes) == "table" then
                for nodeId, _ in pairs(animNode.nodes) do
                    if type(nodeId) == "number" and entityExists(nodeId) then
                        local wx, wy, wz = getWorldTranslation(nodeId)
                        local _, _, lz = worldToLocal(volumeNode, wx, wy, wz)
                        table.insert(rotors, { z = lz, isHorizontal = isHorizontal })
                        foundValidNode = true
                    end
                end
            elseif type(animNode.node) == "number" and entityExists(animNode.node) then
                local wx, wy, wz = getWorldTranslation(animNode.node)
                local _, _, lz = worldToLocal(volumeNode, wx, wy, wz)
                table.insert(rotors, { z = lz, isHorizontal = isHorizontal })
                foundValidNode = true
            end

            if foundValidNode then
                local speedRadPerMs = 0
                if type(animNode.rotSpeed) == "number" then
                    speedRadPerMs = math.abs(animNode.rotSpeed)
                elseif type(animNode.rotSpeed) == "table" then
                    speedRadPerMs = math.max(
                        math.abs(animNode.rotSpeed[1] or 0),
                        math.abs(animNode.rotSpeed[2] or 0),
                        math.abs(animNode.rotSpeed[3] or 0)
                    )
                end

                if speedRadPerMs > 0 then
                    local rpm = (speedRadPerMs * 1000.0 / (2.0 * math.pi)) * 60.0
                    totalRpm = totalRpm + rpm
                    rpmCount = rpmCount + 1
                end
            end
        end
    end

    if #rotors == 0 then
        table.insert(rotors, { z = 0.0, isHorizontal = false })
    end

    local detectedRpm = (rpmCount > 0) and (totalRpm / rpmCount) or nil
    return rotors, detectedRpm
end



--- Helper to find the true geometric center (local X, Z) of the FillVolume tub
MixerWagon.mrGetFillVolumeCenter = function(vehicle, volumeData)
    if volumeData == nil or volumeData.volume == nil then
        return 0.0, 0.0
    end

    local volumeNode = volumeData.volume

    -- Method 1: getShapeBoundingSphere returns coordinates in baseNode's LOCAL space
    if volumeData.baseNode ~= nil and entityExists(volumeData.baseNode) and getShapeBoundingSphere ~= nil then
        local lx, ly, lz, radius = getShapeBoundingSphere(volumeData.baseNode)
        if lx ~= nil and radius ~= nil and radius > 0.01 then
            -- Convert from baseNode local -> world -> volumeNode local (handles any parent offset safely)
            local wx, wy, wz = localToWorld(volumeData.baseNode, lx, ly, lz)
            local vx, _, vz = worldToLocal(volumeNode, wx, wy, wz)
            return vx, vz
        end
    end

    -- Method 2: Average the positions of loadInfos / unloadInfos attached to this fillUnit
    local specFillVolume = vehicle.spec_fillVolume
    if specFillVolume ~= nil then
        local sumX, sumZ, count = 0.0, 0.0, 0
        local infoLists = { specFillVolume.loadInfos, specFillVolume.unloadInfos }

        for _, infoList in ipairs(infoLists) do
            if infoList ~= nil then
                for _, info in ipairs(infoList) do
                    if info.fillUnitIndex == volumeData.fillUnitIndex and info.nodes ~= nil then
                        for _, nodeData in ipairs(info.nodes) do
                            if nodeData.node ~= nil and entityExists(nodeData.node) then
                                local wx, wy, wz = getWorldTranslation(nodeData.node)
                                local vx, _, vz = worldToLocal(volumeNode, wx, wy, wz)
                                sumX = sumX + vx
                                sumZ = sumZ + vz
                                count = count + 1
                            end
                        end
                    end
                end
            end
        end

        if count > 0 then
            return sumX / count, sumZ / count
        end
    end

    return 0.0, 0.0
end






