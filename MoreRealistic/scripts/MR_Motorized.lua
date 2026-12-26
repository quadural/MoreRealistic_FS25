Motorized.mrRegisterMotorXMLPaths = function(schema, superFunc, baseKey)
    superFunc(schema, baseKey)
    schema:register(XMLValueType.FLOAT, baseKey .. ".motor#mrGovernorRpmRange", "Governor rpm range", 140)
    schema:register(XMLValueType.FLOAT, baseKey .. ".motor#mrInertiaFx", "Engine inertia factor value to apply to auto-compute value", 1)
    schema:register(XMLValueType.FLOAT, baseKey .. ".motor#mrEngineBrakingFx", "Engine braking factor", 1)
    schema:register(XMLValueType.BOOL, baseKey .. ".transmission.directionChange#mrKeepCurrentGear", "keep the same gear while changing direction", false)
    schema:register(XMLValueType.FLOAT, baseKey .. ".transmission#mrReverseGearsRatio", "in reverse, we get the same gears than forward but with a different ratio")
end
Motorized.registerMotorXMLPaths = Utils.overwrittenFunction(Motorized.registerMotorXMLPaths, Motorized.mrRegisterMotorXMLPaths)

Motorized.mrLoadMotor = function(self, superFunc, xmlFile, motorId)

    local key
    local fallbackConfigKey = "vehicle.motorized.motorConfigurations.motorConfiguration(0)"
    -- Sets motorId to default 1 if motor cannot be found.
    key, motorId = ConfigurationUtil.getXMLConfigurationKey(xmlFile, motorId, "vehicle.motorized.motorConfigurations.motorConfiguration", "vehicle.motorized", "motor")
    self.mrGovernorRange = ConfigurationUtil.getConfigurationValue(xmlFile, key, ".motor", "#mrGovernorRpmRange", 150, fallbackConfigKey)
    local motorInertiaFx = ConfigurationUtil.getConfigurationValue(xmlFile, key, ".motor", "#mrInertiaFx", 1, fallbackConfigKey)
    local motorEngineBrakingFx = ConfigurationUtil.getConfigurationValue(xmlFile, key, ".motor", "#mrEngineBrakingFx", nil, fallbackConfigKey)

    self.mrEngineIsBraking = false
    self.mrLastEngineIsBraking = false
    self.mrEngineBrakingPowerToApply = 0
    self.mrEngineBrakingTime = 0 --only for fixed ratio gearbox ? see MR_WheelsUtil.mrUpdateWheelsPhysics function
    self.mrLastFuelUsageS = 0

    local transmissionKey = key .. ".transmission"
    if not xmlFile:hasProperty(transmissionKey) then
        transmissionKey = fallbackConfigKey .. ".transmission"
    end

    self.spec_motorized.mrReverseGearsRatio = xmlFile:getValue(transmissionKey .. "#mrReverseGearsRatio", nil)

    superFunc(self, xmlFile, motorId)

    self.spec_motorized.motor.mrDirectionKeepCurrentGear = xmlFile:getValue(transmissionKey .. ".directionChange#mrKeepCurrentGear", false)



    --try to load inertia from xml or compute its value (we don't especially want the base game inertia value)
    if self.spec_motorized.motor.rotInertia == (self.spec_motorized.motor.peakMotorTorque / 600) then
        --take into account max power rpm and max torque to estimate engine MOI
        --what we want => larger engine (displacement) = more MOI
        self.spec_motorized.motor.rotInertia = motorInertiaFx * (self.spec_motorized.motor.peakMotorTorque/300)*2000/(self.spec_motorized.motor.peakMotorPowerRotSpeed*9.5493)
    end

    if motorEngineBrakingFx==nil then
        self.spec_motorized.motor.mrEngineBrakingPowerFx = RealisticMain.ENGINE_BRAKING_FX_DEFAULT
        if self.mrTransmissionIsHydrostatic then
            self.spec_motorized.motor.mrEngineBrakingPowerFx = RealisticMain.ENGINE_BRAKING_FX_HYDROSTATIC
        end
    else
        self.spec_motorized.motor.mrEngineBrakingPowerFx = motorEngineBrakingFx
    end

    self.spec_motorized.mrLastMinGearRatioSet = 0
    self.spec_motorized.mrLastMaxGearRatioSet = 0
    self.spec_motorized.motor.mrLastGearRatioChangeTime = 0
    self.spec_motorized.mrLastMaxMotorRotSpeedSet = 0
    self.spec_motorized.mrLastMinMotorRotSpeedSet = 0
    self.spec_motorized.mrLastNeutralActive = false

    self.spec_motorized.motor.mrLastMaxSpeedSet = 0

    --20250605 - we don't want a "autoGearChangeTime" == 0, this is not "realistic"
    if self.spec_motorized.motor.autoGearChangeTime==0 then
        self.spec_motorized.motor:setAutoGearChangeTime(700) --700ms
    end

end
Motorized.loadMotor = Utils.overwrittenFunction(Motorized.loadMotor, Motorized.mrLoadMotor)

--20241124 fuel usage is not correct
--example : engine max rpm 2200, engine min rpm 850, current rpm 1500, current load = 100%
--          with Giants engine settings (torque curve), there is no significant difference in power (@1500rpm we got about 96% of the power we got @2200rpm)
--          result = 0.506 => which means : if we are working at 2200rpm (full power) and then at 1500 rpm (full power), we got about the same work rate in the field, but we consume 2 times less fuel @1500 than @2200rpm
--          this is far from being real
--          data from DLG show us (different for each engine/transmission) about 7-9% difference in such case
Motorized.mrUpdateConsumers = function(self, superFunc, dt, accInput)

    local spec = self.spec_motorized

--     local idleFactor = 0.5
--     local rpmPercentage = (spec.motor.lastMotorRpm - spec.motor.minRpm) / (spec.motor.maxRpm - spec.motor.minRpm)
--     local rpmFactor = idleFactor + rpmPercentage * (1-idleFactor)
--     local loadFactor = math.max(spec.smoothedLoadPercentage * rpmPercentage, 0)
--     local motorFactor = 0.5 * ((0.2*rpmFactor) + (1.8*loadFactor) )

    --MR : for some reason, vanilla game xml fuelUsage is about 2 times IRL max fuel usage.
    --motorFactor = 0.5 and then add a factor function of last KW produced and also rpm
    local efficiencyFx = 1 --keep 1 between 0.75 max power rpm and max motor rpm
    if spec.motor.motorRotSpeed<0.75*spec.motor.peakMotorPowerRotSpeed then
        efficiencyFx = 1 + 0.00159*(0.75*spec.motor.peakMotorPowerRotSpeed-spec.motor.motorRotSpeed)--10% more fuel consumption if 600 less rpm
    elseif spec.motor.motorRotSpeed>spec.motor.peakMotorPowerRotSpeed then
        efficiencyFx = 1 + 0.004775*(spec.motor.motorRotSpeed-spec.motor.peakMotorPowerRotSpeed)--15% more fuel consumption if 300 more rpm
    end

    --current power / max power
    local loadFactor = spec.motor.motorAppliedTorque*spec.motor.lastMotorRpm/9.55/spec.motor.peakMotorPower
    local rpmFactor = spec.motor.motorRotSpeed/spec.motor.peakMotorPowerRotSpeed

    if self.mrIsMrVehicle and self.mrMorePowerModeActive then
        loadFactor = loadFactor / RealisticMain.POWERMODE_FACTOR
    end

    local motorFactor = math.min((0.1*rpmFactor+0.9*loadFactor) * efficiencyFx, 1.25) --(1.25 = protection against "funny" value)

    local missionInfo = g_currentMission.missionInfo

    local usageFactor
    if missionInfo.fuelUsage==1 then
        usageFactor=0.5 --2 times less than IRL
    elseif missionInfo.fuelUsage==2 then
        usageFactor = 1 --get IRL usage when "medium" is selected since MR xml = irl fuel usage figures
    else
        usageFactor = 2.5 --2.5 times more than IRL
    end
    if not self.mrIsMrVehicle then
        usageFactor = 0.5 * usageFactor --base game xml = 2 times IRL value, and so, we have to divide by 2 to get something realistic
    end

    local damage = self:getVehicleDamage()
    if damage > 0 then
        usageFactor = usageFactor * (1 + damage * Motorized.DAMAGED_USAGE_INCREASE)
    end

    if self.mrIsMrVehicle and self.mrMorePowerModeActive then
        usageFactor = usageFactor * RealisticMain.POWERMODE_FACTOR
    end

    -- update permanent consumers
    for _,consumer in pairs(spec.consumers) do
        if consumer.permanentConsumption and consumer.usage > 0 then
            local used = usageFactor * motorFactor * consumer.usage * dt

            if consumer.fillType == FillType.DIESEL or consumer.fillType == FillType.ELECTRICCHARGE or consumer.fillType == FillType.METHANE then
                spec.lastFuelUsage = used / dt * 3600000 -- per hour
            elseif consumer.fillType == FillType.DEF then
                spec.lastDefUsage = used / dt * 3600000 -- per hour
            end

            if used ~= 0 then
                consumer.fillLevelToChange = consumer.fillLevelToChange + used
                if math.abs(consumer.fillLevelToChange) > 1 then
                    used = consumer.fillLevelToChange
                    consumer.fillLevelToChange = 0

                    local fillType = self:getFillUnitLastValidFillType(consumer.fillUnitIndex)

                    g_farmManager:updateFarmStats(self:getOwnerFarmId(), "fuelUsage", used)

                    if self:getIsAIActive() then
                        if fillType == FillType.DIESEL or fillType == FillType.DEF then
                            if missionInfo.helperBuyFuel then
                                if fillType == FillType.DIESEL then
                                    local price = used * g_currentMission.economyManager:getCostPerLiter(fillType) * 1.5
                                    g_farmManager:updateFarmStats(self:getOwnerFarmId(), "expenses", price)

                                    g_currentMission:addMoney(-price, self:getOwnerFarmId(), MoneyType.PURCHASE_FUEL, true)
                                end

                                used = 0
                            end
                        end
                    end

                    if fillType == consumer.fillType then
                        self:addFillUnitFillLevel(self:getOwnerFarmId(), consumer.fillUnitIndex, -used, fillType, ToolType.UNDEFINED)
                    end
                end

            end
        end
    end

    -- update air consuming
    if spec.consumersByFillTypeName["AIR"] ~= nil then
        local consumer = spec.consumersByFillTypeName["AIR"]
        local fillType = self:getFillUnitLastValidFillType(consumer.fillUnitIndex)
        if fillType == consumer.fillType then
            local usage = 0

            -- consume air on brake
            --MR : do not rely on moving direction
--             local direction = self.movingDirection * self:getReverserDirection()
--             local forwardBrake = direction > 0 and accInput < 0
--             local backwardBrake = direction < 0 and accInput > 0
--             local brakeIsPressed = self:getLastSpeed() > 1.0 and (forwardBrake or backwardBrake)
            local brakeIsPressed = self.spec_wheels and self.spec_wheels.brakePedal>0 or false
            --END MR
            if brakeIsPressed and self.movingDirection~=0 then
                local delta = math.abs(accInput) * dt * self:getAirConsumerUsage() / 1000
                self:addFillUnitFillLevel(self:getOwnerFarmId(), consumer.fillUnitIndex, -delta, consumer.fillType, ToolType.UNDEFINED)

                usage = delta / dt * 1000 -- per sec
            end

            --refill air fill unit if it is below given level
            local fillLevelPercentage = self:getFillUnitFillLevelPercentage(consumer.fillUnitIndex)
            if fillLevelPercentage < consumer.refillCapacityPercentage then
                consumer.doRefill = true
            elseif fillLevelPercentage == 1 then
                consumer.doRefill = false
            end

            if consumer.doRefill then
                local delta = consumer.refillLitersPerSecond / 1000 * dt
                self:addFillUnitFillLevel(self:getOwnerFarmId(), consumer.fillUnitIndex, delta, consumer.fillType, ToolType.UNDEFINED)

                usage = -delta / dt * 1000 -- per sec
            end

            spec.lastAirUsage = usage
        end
    end

    spec.mrLastFuelUsageS = 0.99*spec.mrLastFuelUsageS + 0.01*spec.lastFuelUsage
    if spec.lastFuelUsage<0.01 and spec.mrLastFuelUsageS<0.01 then
        spec.mrLastFuelUsageS = 0
    end

end
Motorized.updateConsumers = Utils.overwrittenFunction(Motorized.updateConsumers, Motorized.mrUpdateConsumers)


Motorized.mrControlVehicle = function(self, superFunc, acceleratorPedal, maxSpeed, maxAcceleration, minMotorRotSpeed, maxMotorRotSpeed, maxMotorRotAcceleration, minGearRatio, maxGearRatio, maxClutchTorque, neededPtoTorque)

    local spec = self.spec_motorized

    if getIsSleeping(spec.motorizedNode) then
        --awake if player inside vehicle and rpm <> minRpm
        --if math.abs(spec.motor.differentialRotSpeed)>0.03 or spec.motor.lastRealMotorRpm>(spec.motor.minRpm+1) then --0.108kph
        if math.abs(spec.motor.differentialRotSpeed)>0.03 or spec.motor.mrLastMotorObjectRotSpeed>(1+spec.motor.minRpm*math.pi/30) then --0.108kph
            local isEntered = self.getIsEntered ~= nil and self:getIsEntered()
            local isControlled = self.getIsControlled ~= nil and self:getIsControlled()
            if isEntered or isControlled then
                I3DUtil.wakeUpObject(spec.motorizedNode)
            end
        end
    end

    if spec.mrLastMinGearRatioSet~=minGearRatio then
        spec.motor.mrLastGearRatioChangeTime = g_time
    end

    spec.mrLastMinGearRatioSet = minGearRatio
    spec.mrLastMaxGearRatioSet = maxGearRatio
    spec.mrLastMaxMotorRotSpeedSet = maxMotorRotSpeed
    spec.mrLastMinMotorRotSpeedSet = minMotorRotSpeed

    spec.motor.mrLastMaxSpeedSet = maxSpeed -- meters per second

    spec.mrLastNeutralActive = (minGearRatio==0 and maxGearRatio==0)

    if not spec.mrLastNeutralActive then
        --check if pto power is too high = engine brake for the wheels
        local availabletorqueForPTO = spec.motor.lastMotorAvailableTorque
        if neededPtoTorque>(0.01+availabletorqueForPTO) then
            local overTorque = neededPtoTorque - availabletorqueForPTO
            spec.mrEngineBrakingPowerToApply = spec.mrEngineBrakingPowerToApply + overTorque * spec.motor.mrLastMotorObjectRotSpeed
        end
    end

    --20260808- Test = limit the torque delivered to the wheels according to the clutch pedal position.
    --to do that : we have to vary the "neededPtoTorque" here. (not realistic, but this is the only way I found for testing that)
    --manualClutchValue==1 means clutch pedal fully depressed
    --manualClutchValue==0 means clutch pedal is fully released
    --not a good solution since the engine is "struggling" under the virtual load applied to limit the output torque (just for testing purpose)
--     if spec.motor.manualClutchValue>0.01 then
--         if spec.motor.lastMotorAvailableTorque>neededPtoTorque then
--             local limitingTorque = (spec.motor.lastMotorAvailableTorque-neededPtoTorque) * spec.motor.manualClutchValue^0.25
--             neededPtoTorque = neededPtoTorque + limitingTorque
--         end
--     end

    superFunc(self, acceleratorPedal, maxSpeed, maxAcceleration, minMotorRotSpeed, maxMotorRotSpeed, maxMotorRotAcceleration, minGearRatio, maxGearRatio, maxClutchTorque, neededPtoTorque)

end
Motorized.controlVehicle = Utils.overwrittenFunction(Motorized.controlVehicle, Motorized.mrControlVehicle)


Motorized.mrUpdateMotorProperties=function(self)

    local spec = self.spec_motorized
    local motor = spec.motor
    local torques, rotationSpeeds = motor:getTorqueAndSpeedValues()

    -- zero throttle = idle torque to run the engine
    --example : 850rpm idle and 0.001 damping value => 0.09Kn "consumed"
    --example : 1000rpm idle and 0.001 damping value => 0.10Kn "consumed"
    --example : 2000rpm idle and 0.001 damping value => 0.21Kn "consumed"
    --=> consumed torque = rpm * damping value /10

    --default value without scaling =
    --VehicleMotor.DEFAULT_DAMPING_RATE_FULL_THROTTLE = 0.000250
    --VehicleMotor.DEFAULT_DAMPING_RATE_ZERO_THROTTLE_CLUTCH_EN = 0.0015
    --VehicleMotor.DEFAULT_DAMPING_RATE_ZERO_THROTTLE_CLUTCH_DIS = 0.0015
    --
    --DEFAULT_DAMPING_RATE_ZERO_THROTTLE_CLUTCH_DIS => influence idle fuel consumption and sound => fixed value
    --DEFAULT_DAMPING_RATE_ZERO_THROTTLE_CLUTCH_EN => influence engine braking power => should vary according to current rpm ?

    --damping is consuming power, and so, we only want to set the right value when "decelerating" to simulate engine braking power
    local fx = 0.24
    if spec.mrEngineIsBraking and not spec.mrPreventMotorObjectEngineBraking then
        if motor.lastMotorExternalTorque==0 then
            fx = 5*fx
        else
            fx = 4*fx --less damping when the pto is activated
        end
    end

    local dampingRateZeroThrottleClutchDisengaged = fx*motor.peakMotorTorque/1000
    local dampingRateZeroThrottleClutchEngaged = dampingRateZeroThrottleClutchDisengaged--clutch engaged means "disengaged" = no link between engine and transmission
    local dampingRateFullThrottle = 0.01*(motor.peakMotorTorque+motor.lastMotorExternalTorque)/motor.maxRpm --0.000001 -- simplified formula => KW "lost" with damping = damping value * rpm^2 / 95.5

    --MR : limit engine power according to "self.mrTransmissionPowerRatio"
    if self.mrIsMrVehicle and self.mrTransmissionPowerRatio<1 and self.mrLastTurnedOnState==false then
        for i=1, #torques do
            torques[i] = self.mrTransmissionPowerRatio*torques[i]
        end
    end

    --MR : cheating the power for test purpose
    if self.mrIsMrVehicle and self.mrMorePowerModeActive then
        for i=1, #torques do
            torques[i] = RealisticMain.POWERMODE_FACTOR*torques[i]
        end
    end

    setMotorProperties(spec.motorizedNode, motor.mrMinRot, motor.mrMaxRot, motor:getRotInertia(), dampingRateFullThrottle, dampingRateZeroThrottleClutchEngaged, dampingRateZeroThrottleClutchDisengaged, rotationSpeeds, torques)

 end
Motorized.updateMotorProperties = Utils.overwrittenFunction(Motorized.updateMotorProperties, Motorized.mrUpdateMotorProperties)


Motorized.mrUpdateWheelsDriven = function(self)

    if self.isServer and self.spec_wheels ~= nil and #self.spec_wheels.wheels ~= 0 then

        --reset all mrDriven value to 0
        self.spec_wheels.mrNbDrivenWheels = 0
        for _, wheel in pairs(self.spec_wheels.wheels) do
            wheel.physics.mrIsDriven = false
        end

        --parse all differentials to get driven wheels
        if next(self.spec_motorized.differentials) ~= nil then
            for _, diff in pairs(self.spec_motorized.differentials) do
                if diff.diffIndex1IsWheel then
                    self.spec_wheels.wheels[diff.diffIndex1].physics.mrIsDriven = true
                end
                if diff.diffIndex2IsWheel then
                    self.spec_wheels.wheels[diff.diffIndex2].physics.mrIsDriven = true
                end
            end
        end

        --count driven wheels
        for _, wheel in pairs(self.spec_wheels.wheels) do
            if wheel.physics.mrIsDriven then
                self.spec_wheels.mrNbDrivenWheels = self.spec_wheels.mrNbDrivenWheels + 1
            end
        end

    end

end




Motorized.mrLoadDifferentials = function(self, superFunc, xmlFile, configDifferentialIndex)
    superFunc(self, xmlFile, configDifferentialIndex)
    Motorized.mrUpdateWheelsDriven(self)
end
Motorized.loadDifferentials = Utils.overwrittenFunction(Motorized.loadDifferentials, Motorized.mrLoadDifferentials)



---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--MR : better engine sound ?
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
Motorized.mrOnUpdate = function(self, superFunc, dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)

    local reverseSoundsample = nil
    local spec = self.spec_motorized

    --override reverse beep sound management
    if self.isClient then
        reverseSoundsample = spec.samples.reverseDrive
        spec.samples.reverseDrive = nil
    end

    superFunc(self, dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)

    local motorState = self:getMotorState()

    if self.isClient then

        --override reverse beep sound management
        if reverseSoundsample~=nil then
            if g_soundManager:getIsSamplePlaying(spec.motorSamples[1]) then
                --check currently engaged "direction"
                local forwardDirection = self.getReverserDirection == nil and 1 or self:getReverserDirection()
                local isReverseDriving = spec.motor.currentDirection<0 and (self.movingDirection~=forwardDirection or self:getLastSpeed()<1)
                if not isReverseDriving then
                    g_soundManager:stopSample(reverseSoundsample)
                elseif not g_soundManager:getIsSamplePlaying(reverseSoundsample) then
                    g_soundManager:playSample(reverseSoundsample)
                end
            end
            --set back the value of the genuine variable
            spec.samples.reverseDrive = reverseSoundsample
        end

        if motorState == MotorState.STARTING or motorState == MotorState.ON then
            -- update sounds
            local rpm, minRpm, maxRpm = spec.motor:getLastModulatedMotorRpm(), spec.motor.minRpm, spec.motor.maxRpm
            --local rpmPercentage = math.clamp((rpm - minRpm) / (maxRpm - minRpm), 0, 1)

            --MR apply min load percentage function of rpm
            local minLoadPercentage = -1
            if rpm>maxRpm then
                minLoadPercentage = 0.5*rpm/maxRpm
            elseif rpm>minRpm then
                minLoadPercentage = -1 + 1.5*(rpm-minRpm)/(maxRpm-minRpm)
            end

            --20250723 - limit loadPercentage when fuel governor is limiting the power
            local loadPercentage = spec.smoothedLoadPercentage
            loadPercentage = math.max(loadPercentage, minLoadPercentage)


            --if the rpmPercentage is proportionnal to actual rpm = weird : if the sounds is right at 2200rpm, when the engine drop to 1500rpm, it sounds like it is under 1000rpm
            --rpmPercentage = rpmPercentage^0.25
            local minHighTorqueRpm = spec.motor.mrMinEcoRot * 9.5493 --rad/s to rpm => * 30 / math.pi
            local rpmPercentage = 0
            if minHighTorqueRpm>minRpm and minHighTorqueRpm<maxRpm then
                if rpm<=minHighTorqueRpm then
                    --0.5 rpmPercentage @minHighTorqueRpm
                    rpmPercentage = 0.6 * (rpm - minRpm) / (minHighTorqueRpm - minRpm)
                else
                    rpmPercentage = 0.6 + 0.4 * math.sqrt((rpm - minHighTorqueRpm) / (maxRpm - minHighTorqueRpm))
                end
            else
                rpmPercentage = (rpm - minRpm) / (maxRpm - minRpm)
            end
            rpmPercentage = rpmPercentage * (0.95+0.1*math.random()) --add some randomness to avoid the "buzz" sound with cvt/hydrostatic transmission at full speed/rpm //0.95-1.05 factor
            rpmPercentage = math.clamp(rpmPercentage, 0, 1)

            --up to max torque = faster to increase
            --then, rather proportionnal

            g_soundManager:setSamplesLoopSynthesisParameters(spec.motorSamples, rpmPercentage, loadPercentage)
        end
    end

    if self.isServer and spec.motorizedNode~=nil then



        --case : auto start motor disabled and a woodcrusher is working without driver
        local neededPtoTorque = 0
        if motorState == MotorState.ON and not self:getIsAIActive() and self.getIsControlled ~= nil and not self:getIsControlled() then
            neededPtoTorque, _ = PowerConsumer.getTotalConsumedPtoTorque(self)
            if neededPtoTorque>0 then
                neededPtoTorque = neededPtoTorque / spec.motor:getPtoMotorRpmRatio()
                local minRotForPTO, _ = spec.motor:getRequiredMotorRpmRange()
                minRotForPTO = minRotForPTO * math.pi/30
                if not self.mrForcePtoRpm then
                    minRotForPTO = 0.8*minRotForPTO
                end
                self.mrForcePtoRpm = false
                minRotForPTO = math.max(spec.motor.mrMinRot, 125, minRotForPTO) --125 = 1200rpm
                self:controlVehicle(0, 0, 0, minRotForPTO, math.huge, 0.0, 0.0, 0.0, 0.0, neededPtoTorque)
            end
        end

        --update motorizedNode get values
        spec.motor.mrLastMotorObjectRotSpeedPrev2 = spec.motor.mrLastMotorObjectRotSpeedPrev1
        spec.motor.mrLastMotorObjectRotSpeedPrev1 = spec.motor.mrLastMotorObjectRotSpeed
        local lastRpm = spec.motor.mrLastMotorObjectRotSpeed*9.5493 --30/math.pi
        if lastRpm>spec.motor.mrMotorRpmSmoothed then
            spec.motor.mrMotorRpmSmoothed = 0.9*spec.motor.mrMotorRpmSmoothed + 0.1*lastRpm
        else
            spec.motor.mrMotorRpmSmoothed = 0.99*spec.motor.mrMotorRpmSmoothed + 0.01*lastRpm
        end

        spec.motor.mrLastClutchRotSpeedPrev2 = spec.motor.mrLastClutchRotSpeedPrev1
        spec.motor.mrLastClutchRotSpeedPrev1 = spec.motor.mrLastClutchRotSpeed

        local diffRotSpeed
        spec.motor.mrLastMotorObjectRotSpeed, diffRotSpeed, spec.motor.mrLastMotorObjectGearRatio = getMotorRotationSpeed(spec.motorizedNode)
        spec.motor.mrLastClutchRotSpeed = math.abs(diffRotSpeed * spec.motor.mrLastMotorObjectGearRatio)
        --spec.motor.mrLastPtoPower = neededPtoTorque * spec.motor.mrLastMotorObjectRotSpeed --KW

        local needUpdate = spec.mrLastEngineIsBraking~=spec.mrEngineIsBraking or spec.motor.mrIsChangingDirection
        if self.mrTransmissionPowerRatio<1 then
            local turnedOn = self.getIsTurnedOn ~= nil and self:getIsTurnedOn()
            if turnedOn~=self.mrLastTurnedOnState then
                needUpdate = true
                self.mrLastTurnedOnState = turnedOn
            end
        end

        --20260408 - do not allow full increase damping effect when the pto is engaged
        if (spec.motor.mrLastMotorExternalTorqueChange==0 and spec.motor.lastMotorExternalTorque>0) or (spec.motor.lastMotorExternalTorque==0 and spec.motor.mrLastMotorExternalTorqueChange>0) then
            spec.motor.mrLastMotorExternalTorqueChange = spec.motor.lastMotorExternalTorque
            needUpdate = true
        end

        --20260409 - do not allow any increase damping effect when engine rpm is too low(take into account if the pto is engaged too)
        local preventMotorObjectEngineBraking = false
        if (spec.motor.mrLastMotorObjectRotSpeed<(spec.motor.mrMinRot+0.5) or (spec.motor.lastMotorExternalTorque>0 and spec.motor.mrLastMotorObjectRotSpeed<spec.motor.mrLastMinRotForPTO)) then
            preventMotorObjectEngineBraking = true
        end

        if preventMotorObjectEngineBraking~=spec.mrPreventMotorObjectEngineBraking then
            needUpdate = true
            spec.mrPreventMotorObjectEngineBraking = preventMotorObjectEngineBraking
        end

        if needUpdate then
            spec.mrLastEngineIsBraking = spec.mrEngineIsBraking
            self:updateMotorProperties()
            I3DUtil.wakeUpObject(spec.motorizedNode)
        end
    end

end
Motorized.onUpdate = Utils.overwrittenFunction(Motorized.onUpdate, Motorized.mrOnUpdate)

-- see Dashboard.mrRegisterDashboardValueType
Motorized.mrGetDashboardSpeedDir = function(self)
    --Example : starting massey ferguson 8570 combine : we don't want the hydrostatic lever to go from full forward to full reverse when changing direction (manual change direction enabled)
    if self.spec_drivable and self.spec_drivable.idleTurningAllowed and self.spec_drivable.idleTurningActive then
        return 0
    else
        if math.abs(self.lastSignedSpeed)<0.00005 then --avoid jiggles at very low speed while "not" moving (0.00005 = 0.18kph)
            return 0
        else
            return self.lastSignedSpeed*3600 --differentialRotSpeed ?
        end
    end
end

-- see Dashboard.mrRegisterDashboardValueType
Motorized.mrGetDashboardFuelUsage = function(self)
    return self.spec_motorized.mrLastFuelUsageS
end


--getMotorLoadPercentage = used by sound manager for modifier type = "MOTOR_LOAD"
--getMotorRpmPercentage = used by sound manager for modifier type = "MOTOR_RPM"
--vehicle:getGearInfoToDisplay => call motorized:getGearInfoToDisplay => call motor:getGearInfoToDisplay



---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--MR : takes into account "mrReverseGearsRatio" to generate reverse gears from the forward gears (example : Zetor Proxima HS)
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

Motorized.mrLoadGears = function(self, superFunc, xmlFile, gearName, key, motorMaxRpm, axleRatio, direction)

    local gears = superFunc(self, xmlFile, gearName, key, motorMaxRpm, axleRatio, direction)

    if self~=nil and gears==nil and gearName=="backwardGear" then --no gears found in reverse => if mrReverseGearsRatio is defined, load reverse gears from forward config
        local spec = self.spec_motorized
        if spec.mrReverseGearsRatio~=nil and spec.mrReverseGearsRatio~=1 then
            gears = superFunc(self, xmlFile, "forwardGear", key, motorMaxRpm, axleRatio*spec.mrReverseGearsRatio, direction)
            if #gears > 0 then
                for _, gearEntry in pairs(gears) do
                    if gearEntry.name:sub(1, 1) ~= "-" then
                        gearEntry.name = "-" .. gearEntry.name
                    end
                end
            end
        end
    end

    return gears

end
Motorized.loadGears = Utils.overwrittenFunction(Motorized.loadGears, Motorized.mrLoadGears)

