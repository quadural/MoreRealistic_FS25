Baler.MR_MIN_SPEED_LIMIT = 5

Baler.mrLoadMrValues = function(self, xmlFile)

    self.mrIsMrBaler = hasXMLProperty(xmlFile, "vehicle.mrBaler")
    if self.mrIsMrBaler then

        self.mrBalerIdlePower = getXMLFloat(xmlFile, "vehicle.mrBaler#idlePower") or 10
        self.mrBalerPowerIncreaseWithFeedingKilosPerSecond = getXMLFloat(xmlFile, "vehicle.mrBaler#powerIncreaseWithFeedingKilosPerSecond") or 2
        self.mrBalerPowerIncreaseWithBaleMass = getXMLFloat(xmlFile, "vehicle.mrBaler#powerIncreaseWithBaleMass") or 0
        self.mrBalerMaxTonsPerHour = getXMLFloat(xmlFile, "vehicle.mrBaler#maxTonsPerHour") or 50
        self.mrBalerGrassCapacityFx = getXMLFloat(xmlFile, "vehicle.mrBaler#grassCapacityFx") or 1.5
        self.mrBalerUnfinishedBaleThreshold = getXMLFloat(xmlFile, "vehicle.mrBaler#unfinishedBaleThreshold")
        self.mrBalerDensityFactor = getXMLFloat(xmlFile, "vehicle.mrBaler#densityFactor") or 1
        self.mrBalerDensityFactorFillUnitIndex = getXMLFloat(xmlFile, "vehicle.mrBaler#densityFactorFillUnitIndex") or 1

        self.mrBalerEjectionCoMYOffset = getXMLFloat(xmlFile, "vehicle.mrBaler#ejectionCoMYOffset") or 0
        self.mrBalerEjectionCoMZOffset = getXMLFloat(xmlFile, "vehicle.mrBaler#ejectionCoMZOffset") or 0
        self.mrBalerEjectionCoMDuration = 1000 * (getXMLFloat(xmlFile, "vehicle.mrBaler#ejectionCoMDuration") or 3) --seconds to milliseconds
        self.mrEjectedBales = {}

        self.mrBalerCheatingCenterOfMassOfDroppedBales = false
        if (self.mrBalerEjectionCoMYOffset~=0 or  self.mrBalerEjectionCoMZOffset~=0) and self.mrBalerEjectionCoMDuration>0 then
            self.mrBalerCheatingCenterOfMassOfDroppedBales = true
        end


        self.mrBalerIsSquareBaler = false
        self.mrBalerStrokePower = getXMLFloat(xmlFile, "vehicle.mrBaler#strokePower") or 0
        self.mrBalerStrokeSoundOffset = getXMLFloat(xmlFile, "vehicle.mrBaler#strokeSoundOffset") or 0
        self.mrBalerStrokesPerMinute = getXMLFloat(xmlFile, "vehicle.mrBaler#strokesPerMinute") or 0

        if self.mrBalerStrokePower>0 and self.mrBalerStrokesPerMinute>0 then
            self.mrBalerIsSquareBaler = true
            self.mrBalerStrokePowerDuration = 0.4*60*1000/self.mrBalerStrokesPerMinute
            self.mrBalerStrokePowerEndTime = 0
            self.mrBalerFeedingChamberLiters = 0
            self.mrBalerFeedingChamberMinRequiredLevel = getXMLFloat(xmlFile, "vehicle.mrBaler#feedingChamberMinRequiredLevel") or 0

            self.mrBalerNextStrokeTime = 0
            self.mrBalerTimeBetweenEachStroke = 60000/self.mrBalerStrokesPerMinute --ms between each stroke

            self.mrBalerPowerFx = 1
        end

        if self.mrBalerUnfinishedBaleThreshold~=nil then
            self.mrBalerUnfinishedBaleThreshold = math.clamp(self.mrBalerUnfinishedBaleThreshold, 0.5, 0.99) --protection against bad values
        end

        self.mrBalerLastLitersPickedUp = 0
        self.mrBalerLitersPerSecond = 0
        self.mrBalerLastTonsPerHour = 0
        self.mrBalerLastTonsPerHourAvg = 0
        self.mrBalerLastNeededPower = 0
        self.mrBalerSpeedLimit = 999

        self.mrBalerNettingTimer = 0
        self.mrBalerNettingDuration = 1000 * (getXMLFloat(xmlFile, "vehicle.mrBaler#nettingDuration") or 0) --seconds to milliseconds
        self.mrBalerHasNettingDuration = self.mrBalerNettingDuration>0

        self.mrBalerLPSM = RealisticUtils.createLitersPerSecondMeter(2.0)
        self.mrBalerCurrentInputDensity = 0.05

        self.mrBalerLastInputFillType = FillType.UNKNOWN


    end

end



Baler.mrGetActiveConsumedPtoPower = function(self)
    local spec = self.spec_baler
    local isTurnedOn = self:getIsTurnedOn()
    local neededPower = 0
    local applyStrokePower = false

    if isTurnedOn then

        --remember fillUnit.fillType whenever fillLevel > 0
        local fillUnit = self.spec_fillUnit.fillUnits[spec.fillUnitIndex]
        if fillUnit ~= nil and fillUnit.fillLevel > 0 and fillUnit.fillType ~= FillType.UNKNOWN then
            self.mrBalerLastInputFillType = fillUnit.fillType
        end

        local desc = nil
        if self.mrBalerLastInputFillType ~= nil and self.mrBalerLastInputFillType ~= FillType.UNKNOWN then
            desc = g_fillTypeManager:getFillTypeByIndex(self.mrBalerLastInputFillType)
        end


        -- Power to "rotate" the bale (still uses fillUnit.fillLevel)
        if desc ~= nil and fillUnit ~= nil and fillUnit.fillLevel > 0 and self.mrBalerPowerIncreaseWithBaleMass > 0 then
            local mass = fillUnit.fillLevel * desc.massPerLiter
            neededPower = neededPower + self.mrBalerPowerIncreaseWithBaleMass * mass
        end

        --update liters per second pickedup
        self.mrBalerLitersPerSecond = self.mrBalerLPSM:update(self.mrBalerLastLitersPickedUp)
        self.mrBalerLastLitersPickedUp = 0

        local currentMaxBalerTonsPerHour = self.mrBalerMaxTonsPerHour
        local powerFx = 1
        local currentKilosPerSecond = 0

        if desc~=nil then
            self.mrBalerCurrentInputDensity = desc.massPerLiter * 1000 -- 1000 => massPerLiter is in tons, we want kilos
            currentKilosPerSecond = self.mrBalerLitersPerSecond * self.mrBalerCurrentInputDensity
            if desc.name=="GRASS_WINDROW" or desc.name=="GRASS" then
                self.mrBalerCurrentInputDensity = self.mrBalerCurrentInputDensity * RealisticMain.BALE_GRASS_MASS_FX
                currentKilosPerSecond = currentKilosPerSecond * RealisticMain.BALE_GRASS_MASS_FX
                currentMaxBalerTonsPerHour = currentMaxBalerTonsPerHour * self.mrBalerGrassCapacityFx
                powerFx = math.sqrt(1 / self.mrBalerGrassCapacityFx)
            end
        end

        self.mrBalerLastTonsPerHour = currentKilosPerSecond * 3.6  --3.6 = kilos per seconds to tons per hour
        self.mrBalerLastTonsPerHourAvg = 0.995*self.mrBalerLastTonsPerHourAvg + 0.005*self.mrBalerLastTonsPerHour

        --power of the feeding system
        if desc~=nil and self.mrBalerPowerIncreaseWithFeedingKilosPerSecond>0 then
            neededPower = neededPower + currentKilosPerSecond * self.mrBalerPowerIncreaseWithFeedingKilosPerSecond * powerFx
        end

        --idle power
        neededPower = neededPower + self.mrBalerIdlePower

        --stroke "instant" power (for square baler)
        if self.mrBalerIsSquareBaler then

            self.mrPowerConsumerAllowPowerSurge = false

            local fx = 0.25

            if g_time>=self.mrBalerNextStrokeTime then
                applyStrokePower = true

                local step = math.max(self.mrBalerTimeBetweenEachStroke, 1)
                while self.mrBalerNextStrokeTime <= g_time do
                    self.mrBalerNextStrokeTime = self.mrBalerNextStrokeTime + step
                end
                self.mrBalerStrokePowerEndTime = g_time + self.mrBalerStrokePowerDuration
                self.mrBalerPowerFx = 1
                --empty the feeding chamber
                if not self.spec_baler.hasUnloadingAnimation and self.mrBalerFeedingChamberLiters > self.mrBalerFeedingChamberMinRequiredLevel then
                    local deltaTime = self:getTimeFromLevel(self.mrBalerFeedingChamberLiters)
                    self:moveBales(deltaTime)
                    -- Line 146: replace activeFillType with self.mrBalerLastInputFillType
                    self:addFillUnitFillLevel(self:getOwnerFarmId(), self.spec_baler.fillUnitIndex, self.mrBalerFeedingChamberLiters, self.mrBalerLastInputFillType, ToolType.UNDEFINED)
                    self.mrBalerPowerFx = 3  --3x more power at stroke time when the feeding system is actually feeding the plunger
                    if self.mrBalerFeedingChamberMinRequiredLevel>0 then
                        self.mrBalerPowerFx = self.mrBalerPowerFx * math.pow(self.mrBalerFeedingChamberLiters / self.mrBalerFeedingChamberMinRequiredLevel, 0.5) --the greater the "flake", the more power required
                    end
                    self.mrBalerFeedingChamberLiters = 0
                end

            elseif g_time<self.mrBalerStrokePowerEndTime then
                applyStrokePower = true
                fx = fx * (self.mrBalerStrokePowerEndTime-g_time)/self.mrBalerStrokePowerDuration -- fx to scale the power => less and less power required after the "stroke"
            else
                self.mrBalerPowerFx = 1
            end

            if applyStrokePower then
                self.mrPowerConsumerAllowPowerSurge = true
                fx = fx * self.mrBalerPowerFx * (1 + self.mrBalerLastTonsPerHourAvg/currentMaxBalerTonsPerHour)
                neededPower = neededPower + self.mrBalerStrokePower * fx
            end

        end

        if self.mrBalerSpeedLimit==999 then
            self.mrBalerSpeedLimit = self.speedLimit
        end



        --0.9 factor to prevent going above "mrBalerMaxTonsPerHour" most of the time. "mrBalerMaxTonsPerHour" should really be a "high" limit.
        local invCapacityFx
        --local powFx
        --**************
        --PROBLEM : when using the "lastSpeedReal" = if we are not working, but pto is on, when making a turn, the baler "lastSpeedReal" is lower than the tractor speed = we limit the tractor speed for nothing
        --local currentSpd = self.lastSpeedReal*3600--math.min(self.mrBalerSpeedLimit, self.lastSpeedReal*3600+1)

        --PROBLEM : when using the self.mrBalerSpeedLimit, the response time is "horrible" (ping-pong effect)
        --local currentSpd = self.mrBalerSpeedLimit

        --using the rootvehicle speed
        local rootAttacherVehicle = self.rootVehicle --return self when there is only one vehicle
        local currentSpd = rootAttacherVehicle.lastSpeedReal*3600

        if self.mrBalerLastTonsPerHour<=0 then
            self.mrBalerSpeedLimit = 99
        else
            -- 1. Calculate the ideal target speed based on 90% max capacity
            local currentTons = math.max(1, self.mrBalerLastTonsPerHour)
            invCapacityFx = 0.9 * currentMaxBalerTonsPerHour / currentTons

            -- Use a higher exponent (0.45) so targetSpeedLimit actually clears fixed-gear upshift thresholds
            local targetSpeedLimit = currentSpd * math.pow(invCapacityFx, 0.45)

            -- 2. Measure distance from maxTonsPerHour (0.0 = at/over max, 1.0 = empty)
            local distanceRatio = math.clamp(1.0 - (currentTons / currentMaxBalerTonsPerHour), 0.0, 1.0)

            -- 3. Scale responsiveness: snappy when far from max (0.35), very slow near max (0.02)
            local minResponse = 0.02 -- Creep speed near max capacity (prevents ping-pong)
            local maxResponse = 0.35 -- Snappy response when far below max capacity
            local responseRate = minResponse + (maxResponse - minResponse) * (distanceRatio ^ 2)

            -- Safety override: if actually exceeding maxTonsPerHour, react fast to slow down
            if not self.mrBalerIsSquareBaler and currentTons > currentMaxBalerTonsPerHour then
                responseRate = 0.30
            end

            -- 4. Smoothly move previous speedLimit toward targetSpeedLimit
            self.mrBalerSpeedLimit = self.mrBalerSpeedLimit + (targetSpeedLimit - self.mrBalerSpeedLimit) * responseRate

        end

        self.mrBalerSpeedLimit = math.clamp(self.mrBalerSpeedLimit, Baler.MR_MIN_SPEED_LIMIT, self.speedLimit)

    else -- not turned on

        self.mrBalerLastLitersPickedUp = 0
        self.mrBalerLitersPerSecond = 0
        self.mrBalerLastTonsPerHour = 0
        self.mrBalerLastTonsPerHourAvg = 0
        self.mrBalerSpeedLimit = 999
        self.mrBalerLastNeededPower = 0
        self.mrBalerLPSM:reset()
        self.mrBalerLastInputFillType = FillType.UNKNOWN

    end

    if self.mrBalerLastNeededPower==0 or applyStrokePower then
        self.mrBalerLastNeededPower = neededPower
    elseif self.mrBalerNettingTimer>0 then
        self.mrBalerLastNeededPower = neededPower --reset power consumption function of liters per second when unloading bale (allows more engine power available for reversing if needed)
    else
        self.mrBalerLastNeededPower = 0.99*self.mrBalerLastNeededPower + 0.01*neededPower
    end

    return self.mrBalerLastNeededPower

end


--update mrBalerLastLitersPickedUp
Baler.mrProcessBalerArea = function(self, superFunc, workArea, dt)
    local liters1, liters2 = superFunc(self, workArea, dt)

    if self.isServer and self.mrIsMrBaler then
        self.mrBalerLastLitersPickedUp = self.mrBalerLastLitersPickedUp + liters1
    end

    return liters1, liters2
end
Baler.processBalerArea = Utils.overwrittenFunction(Baler.processBalerArea, Baler.mrProcessBalerArea)




--update unfinishedBaleThreshold if needed
Baler.mrGetCanUnloadUnfinishedBale = function(self, superFunc)
    Baler.mrUpdateUnfinishedBaleThresholdCapacity(self)
    return superFunc(self)
end
Baler.getCanUnloadUnfinishedBale = Utils.overwrittenFunction(Baler.getCanUnloadUnfinishedBale, Baler.mrGetCanUnloadUnfinishedBale)


Baler.mrUpdateUnfinishedBaleThresholdCapacity = function(self)
    if self.mrBalerUnfinishedBaleThreshold~=nil then
        self.spec_baler.canUnloadUnfinishedBale = true
        self.spec_baler.unfinishedBaleThreshold = self:getFillUnitCapacity(self.spec_baler.fillUnitIndex) * self.mrBalerUnfinishedBaleThreshold
    end
end



--manage netting timer
--rest ejectedBales to default center of mass
Baler.mrOnUpdateTick = function(self, superFunc, dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)

    if self.mrBalerHasNettingDuration and self:getIsTurnedOn() then
        if self.mrBalerNettingTimer>0 then
            self.mrBalerNettingTimer = self.mrBalerNettingTimer - dt
            if self.mrBalerNettingTimer<=0 then
                self.mrBalerNettingTimer = -1
                self:setIsUnloadingBale(true)
                self.mrBalerNettingTimer = 0
            end
        end
    end

    if self.isServer and self.mrBalerCheatingCenterOfMassOfDroppedBales and self.mrEjectedBales ~= nil and #self.mrEjectedBales > 0 then
        for i = #self.mrEjectedBales, 1, -1 do
            local data = self.mrEjectedBales[i]
            data.timer = data.timer - dt

            if data.baleObject.nodeId == nil or data.baleObject.nodeId == 0 or not entityExists(data.nodeId) then
                table.remove(self.mrEjectedBales, i)
            elseif data.timer <= 0 then
                setCenterOfMass(data.nodeId, data.origCoM[1], data.origCoM[2], data.origCoM[3])
                setAngularDamping(data.nodeId, data.origAngDamping)
                table.remove(self.mrEjectedBales, i)
            end
        end
    end

    superFunc(self, dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)

end
Baler.onUpdateTick = Utils.overwrittenFunction(Baler.onUpdateTick, Baler.mrOnUpdateTick)


--do not allow unloading during the netting time
Baler.mrIsUnloadingAllowed = function(self, superFunc)
    Baler.mrUpdateUnfinishedBaleThresholdCapacity(self)--update unfinishedBaleThreshold if needed
    if self.mrBalerHasNettingDuration and self.mrBalerNettingTimer>0 then
        return false
    else
        return superFunc(self)
    end
end
Baler.isUnloadingAllowed = Utils.overwrittenFunction(Baler.isUnloadingAllowed, Baler.mrIsUnloadingAllowed)


--wait for the netting time before actually unloading the bale
Baler.mrSetIsUnloadingBale = function(self, superFunc, isUnloadingBale, noEventSend)

    if self.mrBalerHasNettingDuration and isUnloadingBale and self.mrBalerNettingTimer==0 and not noEventSend then
        self.mrBalerNettingTimer = self.mrBalerNettingDuration
        --reset power consumption function of liters per second when unloading bale (allows more engine power available for reversing if needed)
        self.mrBalerLPSM:reset()
    else
        superFunc(self, isUnloadingBale, noEventSend)
    end

end
Baler.setIsUnloadingBale = Utils.overwrittenFunction(Baler.setIsUnloadingBale, Baler.mrSetIsUnloadingBale)


--for "square balers", we don't want the bales to move "continuously". We want the bales to move at each stroke like IRL (otherwise, this is really weird to witness)
Baler.mrOnEndWorkAreaProcessing = function(self, superFunc, dt, hasProcessed)
    local workAreaParams = self.spec_baler.workAreaParameters

    if self.isServer and self.mrIsMrBaler and workAreaParams.lastPickedUpLiters > 0 then
        local inputFillType = workAreaParams.lastPickedUpFillType
        if inputFillType ~= nil and inputFillType ~= FillType.UNKNOWN then
            self.mrBalerLastInputFillType = inputFillType
        end
    end

    if self.mrBalerIsSquareBaler and not self.spec_baler.hasUnloadingAnimation and workAreaParams.lastPickedUpLiters > 0 then
        local tempLiters = workAreaParams.lastPickedUpLiters
        workAreaParams.lastPickedUpLiters = 0.00001
        self.mrBalerFeedingChamberLiters = self.mrBalerFeedingChamberLiters + tempLiters

        superFunc(self, dt, hasProcessed)

        workAreaParams.lastPickedUpLiters = tempLiters
    else
        superFunc(self, dt, hasProcessed)
    end
end
Baler.onEndWorkAreaProcessing = Utils.overwrittenFunction(Baler.onEndWorkAreaProcessing, Baler.mrOnEndWorkAreaProcessing)




--we want to synchronize the "stroke" sound with the "stroke" animation
--20260819 - we don't rely on the animation time anymore : can't keep the synchronization right
Baler.mrOnTurnedOn = function(self, superFunc)

    superFunc(self)

    if self.isServer and self.mrBalerIsSquareBaler then
        self.mrBalerNextStrokeTime = g_time + self.mrBalerStrokeSoundOffset
    end

end
Baler.onTurnedOn = Utils.overwrittenFunction(Baler.onTurnedOn, Baler.mrOnTurnedOn)

--[[
--fix bug : when a player is joigning the game and another player is already baling. The joigning player can get a "bug" =>
LUA call stack:
  =[C]:-1 delete
  =dataS/scripts/vehicles/specializations/Baler.lua:2256 deleteDummyBale
  =dataS/scripts/vehicles/specializations/Baler.lua:1994 createBale
  =dataS/scripts/vehicles/specializations/events/BalerCreateBaleEvent.lua:66 run
  =dataS/scripts/vehicles/specializations/events/BalerCreateBaleEvent.lua:45 readStream
  =dataS/scripts/network/Client.lua:504 packetReceived
  =dataS/scripts/network/ConnectionManager.lua:27 packetReceived

  --]]
Baler.mrDeleteDummyBale = function(self, superFunc, dummyBaleData)
    if dummyBaleData ~= nil then
        if dummyBaleData.currentBale ~= nil then
            if entityExists(dummyBaleData.currentBale) then --Mr : check if the object actually exist
                delete(dummyBaleData.currentBale)
            end
            dummyBaleData.currentBale = nil
        end
        if dummyBaleData.sharedLoadRequestId ~= nil then
            g_i3DManager:releaseSharedI3DFile(dummyBaleData.sharedLoadRequestId)
            dummyBaleData.sharedLoadRequestId = nil
        end
    end
end
Baler.deleteDummyBale = Utils.overwrittenFunction(Baler.deleteDummyBale, Baler.mrDeleteDummyBale)


--cheating the center of gravity of the dropped bale to avoid the weird bale sticky behavior (bale sticks to the end of the baler and land on the ground in a "bad" position)
Baler.mrDropBale = function(self, superFunc, baleIndex)

    if not self.mrBalerCheatingCenterOfMassOfDroppedBales then
        superFunc(self, baleIndex)
        return
    end

    local spec = self.spec_baler
    local bale = spec.bales[baleIndex]
    local baleObject = bale ~= nil and bale.baleObject or nil
    local applyCoMCheat = false

    if self.isServer and baleObject ~= nil then
        local baleTypeDef = spec.baleTypes[spec.currentBaleTypeIndex]
        applyCoMCheat = self.mrBalerIsSquareBaler or (baleTypeDef ~= nil and not baleTypeDef.isRoundBale)
    end

    superFunc(self, baleIndex)

    if applyCoMCheat and baleObject.nodeId ~= nil and baleObject.nodeId ~= 0 and entityExists(baleObject.nodeId) then
        local origX, origY, origZ = getCenterOfMass(baleObject.nodeId)
        local origAngDamping = getAngularDamping(baleObject.nodeId)

        setCenterOfMass(baleObject.nodeId, origX, origY + self.mrBalerEjectionCoMYOffset, origZ + self.mrBalerEjectionCoMZOffset)
        setAngularDamping(baleObject.nodeId, 0.85)

        table.insert(self.mrEjectedBales, {
            baleObject = baleObject,
            nodeId = baleObject.nodeId,
            timer = self.mrBalerEjectionCoMDuration,
            origCoM = {origX, origY, origZ},
            origAngDamping = origAngDamping
        })
    end
end
Baler.dropBale = Utils.overwrittenFunction(Baler.dropBale, Baler.mrDropBale)






