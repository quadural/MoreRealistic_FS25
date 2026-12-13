Combine.MR_MIN_SPEED_LIMIT = 2



Combine.mrLoadMrValues = function(self, xmlFile)

    self.mrIsMrCombine = hasXMLProperty(xmlFile, "vehicle.mrCombine")
    if self.mrIsMrCombine then
        self.mrCombineChopperIdlePower = getXMLFloat(xmlFile, "vehicle.mrCombine#chopperIdlePower") or 0
        self.mrCombineChopperPowerFx = getXMLFloat(xmlFile, "vehicle.mrCombine#chopperPowerFx") or 1
        self.mrCombineUnloadingPower = getXMLFloat(xmlFile, "vehicle.mrCombine#unloadingPower") or 0
        self.mrCombineThreshingIdlePower = getXMLFloat(xmlFile, "vehicle.mrCombine#threshingIdlePower") or 0
        self.mrCombineThreshingPowerFx = getXMLFloat(xmlFile, "vehicle.mrCombine#threshingPowerFx") or 1
        self.mrCombineSpotRate = getXMLFloat(xmlFile, "vehicle.mrCombine#irlSpotTonPerHour") or 0 --autocomputed from motor peakPower in "vehicleMotor if 0"
        self.mrCombineSpeedLimitMax = getXMLFloat(xmlFile, "vehicle.mrCombine#maxFieldThreshingSpeed") or 15
        self.mrCombineStrawFx = getXMLFloat(xmlFile, "vehicle.mrCombine#strawFx") or 1
        self.mrCombineSpeedLimit = 999
        self.mrCombineLastTonsPerHour = 0
        self.mrCombineLastTonsPerHourAvg = 0
        self.mrCombineLastLitersThreshed = 0
        self.mrCombineLitersPerSecond = 0
        self.mrCombineLitersPerSecondS1 = 0
        self.mrCombineLitersPerSecondS2 = 0
        self.mrCombineLitersBuffer = 0
        self.mrCombineLitersBufferTime = 0
        self.mrCombineLastValidFruitTypeDesc = nil
        --self.mrCombineLastRegulatingAccFactor = 1
        --self.mrCombineSpeedBuffer = 0
        --self.mrCombineSpeedBufferCount = 0
        self.mrCombineDistanceBuffer = 0
        self.mrCombineBufferStartTime = 0
        self.mrCombineCapacitySpeedLimitCurrent = 999
    end

end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- apply RealisticMain.COMBINE_CAPACITY_FX factor to combine harvester pipe discharge speed
-- otherwise, in high yeld crops, the grain tank is filling "faster" than the pipe unloading rate (not true, but we could gain 20-25% more than the full grain tank until the pipe has finished unloading
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Combine.mrOnPostLoad = function(self, superFunc, savegame)

    superFunc(self, savegame)

    if self.mrIsMrCombine and self.spec_dischargeable~=nil then
        for i=1, #self.spec_dischargeable.dischargeNodes do
            self.spec_dischargeable.dischargeNodes[i].emptySpeed = self.spec_dischargeable.dischargeNodes[i].emptySpeed * RealisticMain.COMBINE_CAPACITY_FX
        end
    end

end
Combine.onPostLoad = Utils.overwrittenFunction(Combine.onPostLoad, Combine.mrOnPostLoad)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- apply power consumption function of Ton per hour
-- try to set the best speed limit (near the limit of the combine with the current header and crop)
-- take into account the yield => poor yield = high harvesting speed / best yield = lower harvesting speed)
--
-- 20250831 - new way of limiting combine harvester speed
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Combine.mrGetActiveConsumedPtoPower = function(self)
    local spec = self.spec_combine
    local isTurnedOn = self:getIsTurnedOn()
    local neededPower = 0
    local increaseFx = 1

    --pipe
    if self.spec_dischargeable.currentDischargeState~=Dischargeable.DISCHARGE_STATE_OFF then
        neededPower = neededPower + self.mrCombineUnloadingPower
        if self:getIsAIActive() then
            increaseFx = 0.3 --limited speed increase when the ai is driving the combine and unloading
        end
    end

    if isTurnedOn then

        local fruitCapacityFx = 1
        local fruitThreshingFx = 1
        local fruitChopperFx = 1

        local fruitTypeDesc = nil

        --get fruit capacityFx, ThreshingFx and ChopperFx from FruitTypeDesc
        if spec.lastValidInputFruitType~=nil then
            fruitTypeDesc = g_fruitTypeManager:getFruitTypeByIndex(spec.lastValidInputFruitType)
            if fruitTypeDesc~=nil then
                self.mrCombineLastValidFruitTypeDesc = fruitTypeDesc
            end
        end
        if fruitTypeDesc==nil then
            fruitTypeDesc = self.mrCombineLastValidFruitTypeDesc
        end
        if fruitTypeDesc~=nil then
            fruitCapacityFx = fruitTypeDesc.mrCapacityFx or 1
            fruitThreshingFx = fruitTypeDesc.mrThreshingFx or 1
            fruitChopperFx = fruitTypeDesc.mrChopperFx or 1
        end

        self.mrCombineLitersBuffer = self.mrCombineLitersBuffer + self.mrCombineLastLitersThreshed
        self.mrCombineLastLitersThreshed = 0

        self.mrCombineDistanceBuffer = self.mrCombineDistanceBuffer + self.lastMovedDistance --meters

        --self.mrCombineSpeedBuffer = self.mrCombineSpeedBuffer + self.lastSpeedReal
        --self.mrCombineSpeedBufferCount = self.mrCombineSpeedBufferCount + 1

        --sample every 750 millisecond
        if g_time>self.mrCombineLitersBufferTime then
            local maxTime = 750
            --local totalTime = maxTime + g_time - self.mrCombineLitersBufferTime
            local totalTime = g_time - self.mrCombineBufferStartTime
            self.mrCombineLitersPerSecond = 1000*self.mrCombineLitersBuffer / totalTime
            self.mrCombineLitersPerSecondS1 = 0.5*self.mrCombineLitersPerSecondS1 + 0.5*self.mrCombineLitersPerSecond --smooth1
            self.mrCombineLitersPerSecondS2 = 0.8*self.mrCombineLitersPerSecondS2 + 0.2*self.mrCombineLitersPerSecond --smooth2

            --local avgSpeed = 3600 * self.mrCombineSpeedBuffer / self.mrCombineSpeedBufferCount
            local avgSpeed = self.mrCombineDistanceBuffer / totalTime --meters per millisecond
            avgSpeed = avgSpeed * 3600 --kph


            self.mrCombineLitersBuffer = 0
            self.mrCombineDistanceBuffer = 0
            self.mrCombineBufferStartTime = g_time
            --self.mrCombineSpeedBuffer = 0
            --self.mrCombineSpeedBufferCount = 0

            self.mrCombineLitersBufferTime = g_time + maxTime

            --conversion : tons per hour to liter per second
            local maxCapacity = self.mrCombineSpotRate*0.35*RealisticMain.COMBINE_CAPACITY_FX*fruitCapacityFx --Metric Ton per hour to Liters per second. Base "fruit" = wheat // 1000/0.79/3600 liters for wheat = 0.35
            if self.mrCombineLitersPerSecondS1<0.1*maxCapacity then
                self.mrCombineCapacitySpeedLimitCurrent = 999
            else
                local capacityFx = 0
                --in the game, compared to IRL, we harvest "cell size" by "cell size" => which means at lower speed, we can get "0 0 something 0 0" etc
                --so we have to smooth the liters per seconds at low harvest speed
                if avgSpeed>11 then
                    capacityFx = maxCapacity / math.max(0.1, self.mrCombineLitersPerSecond)
                elseif avgSpeed>8 then
                    capacityFx = math.pow(maxCapacity / math.max(0.1, self.mrCombineLitersPerSecondS1), 0.6)
                else
                    capacityFx = math.pow(maxCapacity / math.max(0.1, self.mrCombineLitersPerSecondS2), 0.25)
                end

                self.mrCombineCapacitySpeedLimitCurrent = avgSpeed * capacityFx
            end
        end

        --threshingSystem
        neededPower = neededPower + self.mrCombineThreshingIdlePower
        if self.mrCombineLitersPerSecondS2>0.1 then
            neededPower = neededPower + self.mrCombineThreshingPowerFx * self.mrCombineLitersPerSecondS2 * 6 * fruitThreshingFx / RealisticMain.COMBINE_CAPACITY_FX
        end

        --chopper
        if spec.isSwathActive==false then
            neededPower = neededPower + self.mrCombineChopperIdlePower
            if self.mrCombineLitersPerSecondS2>0.1 then
                neededPower = neededPower + self.mrCombineChopperPowerFx * self.mrCombineLitersPerSecondS2 * 2.85 * fruitChopperFx / RealisticMain.COMBINE_CAPACITY_FX --about 1KW per ton per hour for wheat (fruitChopperFx==1). 1ton per hour for Wheat = 0.35 liters per second => factor 2.85 to get 1KW
            end
        end

        --update mrCombineSpeedLimit

        --local peakWantedPower = 0.8*self.spec_powerConsumer.sourceMotorPeakPower
        local engineLoad = 0

        local maxSpeedLimit = self.mrCombineSpeedLimitMax
        self.mrCombineSpeedLimit = math.min(maxSpeedLimit, self.mrCombineSpeedLimit)


        --check needed power not too high
        --overloadedFx = math.sqrt(neededPower/peakWantedPower)

        --20260306 - now rely on the engine smooth load percent
        if self.spec_motorized then
            engineLoad = self.spec_motorized.smoothedLoadPercentage
        else
            local attacherVehicle = self:getAttacherVehicle()
            if attacherVehicle ~= nil and attacherVehicle.spec_motorized then
                engineLoad = attacherVehicle.spec_motorized.smoothedLoadPercentage
            end
        end

        --check max capacity
        --overloadedFx = math.max(overloadedFx, self.mrCombineLitersPerSecondS1/maxCapacity)

        if self.mrCombineSpeedLimit>self.mrCombineCapacitySpeedLimitCurrent then
            --we are going too fast compared to the combine harvesting capacity (nothing to do with power = IRL the combine would be plugged or losing grain)
            local spd = math.pow(self.mrCombineSpeedLimit-self.mrCombineCapacitySpeedLimitCurrent, 2) --20260602 => close to limit = little changing. Far from wanted limit = quick changing
            self.mrCombineSpeedLimit = math.max(self.mrCombineSpeedLimit-spd*g_physicsDtLastValidNonInterpolated/2000, self.mrCombineCapacitySpeedLimitCurrent, Combine.MR_MIN_SPEED_LIMIT) --deceleration = 2 seconds to reach the difference
        elseif self.mrCombineLitersPerSecond==0 then
            --no more crop ?
            self.mrCombineSpeedLimit = math.min(self.mrCombineSpeedLimit+increaseFx*g_physicsDtLastValidNonInterpolated/500, maxSpeedLimit) -- acc = 2kph per second
        elseif engineLoad>1.01 then
            --engine overloaded = lower the speedlimit
            --local spd = overloadedFx-1
            self.mrCombineSpeedLimit = math.max(self.mrCombineSpeedLimit-g_physicsDtLastValidNonInterpolated/20000, Combine.MR_MIN_SPEED_LIMIT) --acc = 0.05kph per second
        elseif engineLoad<0.96 then
            --no enough engine load -> increase speed limit
            local spd = 1-engineLoad
            self.mrCombineSpeedLimit = math.min(self.mrCombineSpeedLimit+spd*increaseFx*g_physicsDtLastValidNonInterpolated/1000, self.mrCombineCapacitySpeedLimitCurrent, maxSpeedLimit) --acc = 0.5kph per second @50% engine load
        end

        --update last ton per hour rate
        if spec.lastCuttersOutputFillType~=nil and spec.lastCuttersOutputFillType~=FillType.UNKNOWN then
            local fillTypeDesc = g_fillTypeManager:getFillTypeByIndex(spec.lastCuttersOutputFillType)
            self.mrCombineLastTonsPerHour = fillTypeDesc.massPerLiter * self.mrCombineLitersPerSecondS2 * 3600
        end

        if self.mrCombineLastTonsPerHourAvg == 0 then
            self.mrCombineLastTonsPerHourAvg = self.mrCombineLastTonsPerHour
        else
            self.mrCombineLastTonsPerHourAvg = 0.995*self.mrCombineLastTonsPerHourAvg + 0.005*self.mrCombineLastTonsPerHour
        end

    else --not isTurnedOn
        self.mrCombineLitersPerSecond = 0
        self.mrCombineLitersPerSecondS1 = 0
        self.mrCombineLitersPerSecondS2 = 0
        self.mrCombineSpeedLimit = 999
        self.mrCombineLastValidFruitTypeDesc = nil
        --self.mrCombineLastRegulatingAccFactor = 1
        self.mrCombineCapacitySpeedLimitCurrent = 999
        self.mrCombineLastTonsPerHourAvg = 0
    end

    return neededPower

end


Combine.mrAddCutterArea = function(self, superFunc, area, liters, inputFruitType, outputFillType, strawRatio, farmId, cutterLoad)

    --2025/10/24 - remove PrecisionFarming yield boost
    if FS25_precisionFarming~=nil then
        liters = liters * 0.85
    end

    local slot, prevLiters, prevInputLiters

    if self.mrIsMrCombine then
        --we want to store the number of liters threshed by "frame"
        self.mrCombineLastLitersThreshed = self.mrCombineLastLitersThreshed + liters
        --taking into account the strawFx parameter (example : more straw for a straw walker combine compared to a rotary one)
        if self.mrCombineStrawFx~=1 then
            local spec = self.spec_combine
            if spec.processing ~= nil then
                local inputBuffer = spec.processing.inputBuffer
                slot = inputBuffer.buffer[inputBuffer.fillIndex]
                if slot ~= nil then
                    prevLiters = slot.liters
                    prevInputLiters = slot.inputLiters
                end
            end
        end
    end

    local result =  superFunc(self, area, liters, inputFruitType, outputFillType, strawRatio, farmId, cutterLoad)

    if slot~=nil then
        local addedLiters = slot.liters - prevLiters
        if addedLiters > 0 then
            slot.liters = prevLiters + (addedLiters * self.mrCombineStrawFx)
            slot.inputLiters = prevInputLiters + ((slot.inputLiters - prevInputLiters) * self.mrCombineStrawFx)
        end
    end

    return result

end
Combine.addCutterArea = Utils.overwrittenFunction(Combine.addCutterArea, Combine.mrAddCutterArea)
