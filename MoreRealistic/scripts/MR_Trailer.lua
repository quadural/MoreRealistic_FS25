Trailer.mrLoadMrValues = function(self, xmlFile)

    self.mrIsMrTrailer = hasXMLProperty(xmlFile, "vehicle.mrTrailer")
    if self.mrIsMrTrailer then
        self.mrTrailerPtoPowerMin = getXMLFloat(xmlFile, "vehicle.mrTrailer#ptoPowerMin") or 5
        self.mrTrailerPtoPowerPerTon = getXMLFloat(xmlFile, "vehicle.mrTrailer#ptoPowerPerTon") or 1
        self.mrTrailerPtoAskForMaxTorqueRpm = getXMLFloat(xmlFile, "vehicle.mrTrailer#ptoAskForMaxTorqueRpm") or true
    end

end

Trailer.mrOnPostLoad = function(self, xmlFile, baseKey)
    if self.mrIsMrTrailer then
        if self.spec_powerConsumer ~= nil and self.spec_powerConsumer.mrXmlPtoRpmValue==nil then
            self.spec_powerConsumer.ptoRpm = 400
        end
    end
end
Trailer.onPostLoad = Utils.appendedFunction(Trailer.onPostLoad, Trailer.mrOnPostLoad)


Trailer.mrGetActiveConsumedPtoPower = function(self)

    local neededPower = 0
    local spec = self.spec_trailer

    if spec ~= nil and spec.tipState == Trailer.TIPSTATE_OPENING then
        -- Verify the tipping animation is actually moving upward (speed > 0)
        local tipSide = spec.tipSides[spec.currentTipSideIndex]
        local isLifting = true

        if tipSide ~= nil and tipSide.animation ~= nil and tipSide.animation.name ~= nil then
            isLifting = self:getIsAnimationPlaying(tipSide.animation.name) and (self:getAnimationSpeed(tipSide.animation.name) > 0)
        end

        if isLifting then
            neededPower = self.mrTrailerPtoPowerMin

            if self.mrTrailerPtoPowerPerTon>0 then

                -- Calculate current cargo mass in metric tonnes (t)
                local totalMassTonnes = 0
                local fillUnits = self:getFillUnits()

                if fillUnits ~= nil then
                    for fillUnitIndex, _ in pairs(fillUnits) do
                        local fillLevel = self:getFillUnitFillLevel(fillUnitIndex)
                        if fillLevel > 0 then
                            local fillTypeIndex = self:getFillUnitFillType(fillUnitIndex)
                            local fillTypeDesc = g_fillTypeManager:getFillTypeByIndex(fillTypeIndex)

                            if fillTypeDesc ~= nil and fillTypeDesc.massPerLiter ~= nil then
                                -- Note: In FS, massPerLiter is stored in metric tonnes per liter (e.g., Wheat ~ 0.00079 t/L)
                                totalMassTonnes = totalMassTonnes + (fillLevel * fillTypeDesc.massPerLiter)
                            end
                        end
                    end
                end

                -- Add power proportional to the current load mass
                neededPower = neededPower + totalMassTonnes * self.mrTrailerPtoPowerPerTon

            end

            if self.mrTrailerPtoAskForMaxTorqueRpm then
                local rootAttacherVehicle = self:getRootVehicle()
                if rootAttacherVehicle~=nil and rootAttacherVehicle.spec_motorized~=nil and rootAttacherVehicle.spec_motorized.motor.ptoMotorRpmRatio>0 then
                    self.spec_powerConsumer.ptoRpm = rootAttacherVehicle.spec_motorized.motor.mrPeakTorqueRpm/rootAttacherVehicle.spec_motorized.motor.ptoMotorRpmRatio
                end
            end

            self.mrPowerConsumerForcePtoRpm = true

        end

    end

    return neededPower
end




Trailer.mrGetDischargeNodeEmptyFactor = function(self, superFunc, superFunc0, dischargeNode)

    local result = superFunc(self, superFunc0, dischargeNode)

    if result>0 then
        --advanced factor function of animationTime ?
        local tipSide = self.spec_trailer.dischargeNodeIndexToTipSide[dischargeNode.index]
        if tipSide ~= nil and tipSide.animation~=nil and tipSide.animation.name ~= nil and tipSide.mrAdvUnloading then
            local animTime = self:getAnimationTime(tipSide.animation.name)
            local fillLevel = self:getFillUnitFillLevelPercentage(dischargeNode.fillUnitIndex)
            local factor = Trailer.mrCalculateUnloadFactor(fillLevel, animTime)
            return  result * factor
        end
    end

    return result

end
Trailer.getDischargeNodeEmptyFactor = Utils.overwrittenFunction(Trailer.getDischargeNodeEmptyFactor, Trailer.mrGetDischargeNodeEmptyFactor)


--fillLevel between 0 and 1
--tipTime between 0 and 1
function Trailer.mrCalculateUnloadFactor(fillLevel, tipTime)
    if fillLevel <= 0 or tipTime <= 0 then
        return 0
    end

    local maxAngle = 40.0
    local reposeAngle = 27.0
    local currentAngle = tipTime * maxAngle

    -- 1. Initial "slump" flow when the door first opens at low angles (0..27 deg)
    -- When full (fillLevel = 1), opening the door immediately dumps ~35% of max speed
    -- If nearly empty (e.g. fillLevel = 0.2), the grain sits away from the door until tipped
    local initialSlumpFactor = math.max(0.0, (fillLevel - 0.15) / 0.85) * 0.35

    -- 2. Bed slide factor (0.0 below 27 deg -> 1.0 at 40 deg)
    local slideFactor = 0.0
    if currentAngle > reposeAngle then
        local sinCurrent = math.sin(math.rad(currentAngle - reposeAngle))
        local sinMax = math.sin(math.rad(maxAngle - reposeAngle))
        slideFactor = math.sqrt(math.min(1.0, math.max(0.0, sinCurrent / sinMax)))
    end

    -- Combine initial slump with the bed slide (smoothly ramps from initialSlumpFactor up to 1.0)
    local angleFactor = initialSlumpFactor + (1.0 - initialSlumpFactor) * slideFactor

    -- 3. Fill factor (stays 1.0 until fill drops below 35%, then tapers smoothly)
    local taperThreshold = 0.35
    local normalizedFill = math.min(1.0, math.max(0.0, fillLevel / taperThreshold))
    local fillFactor = normalizedFill ^ 0.75

    return math.max(0.1, angleFactor * fillFactor)
end





Trailer.mrInitSpecialization = function()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("Trailer")
    local key = "vehicle.trailer.trailerConfigurations.trailerConfiguration(?).trailer"
    schema:register(XMLValueType.BOOL, key .. ".tipSide(?)#mrAdvUnloading", "Tip side advanced unloading speed depending on the animation time and fill level")
    schema:setXMLSpecializationType()
end
Trailer.initSpecialization = Utils.appendedFunction(Trailer.initSpecialization, Trailer.mrInitSpecialization)


Trailer.mrLoadtipSide = function(self, superFunc, xmlFile, key, entry)
    local result = superFunc(self, xmlFile, key, entry)
    if result then
        entry.mrAdvUnloading = xmlFile:getValue(key .. "#mrAdvUnloading")
    end
    return result
end
Trailer.loadTipSide = Utils.overwrittenFunction(Trailer.loadTipSide, Trailer.mrLoadtipSide)


