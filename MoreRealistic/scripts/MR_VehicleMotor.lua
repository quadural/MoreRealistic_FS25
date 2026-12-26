
VehicleMotor.mrNew = function(vehicle, superFunc, minRpm, maxRpm, maxForwardSpeed, maxBackwardSpeed, torqueCurve, brakeForce, forwardGears, backwardGears, minForwardGearRatio, maxForwardGearRatio, minBackwardGearRatio, maxBackwardGearRatio, ptoMotorRpmRatio, minSpeed)

    --MR : add governor range to the engine torque curve

    --fix HF16 problem (maxRpm different than last torque curve rpm)
    local lastTime = torqueCurve.keyframes[#torqueCurve.keyframes].time
    local lastTorque = torqueCurve:get(lastTime)

    --20250428 -- add check for small engines : ex=Piaggio Ape50
    local firstTorque = torqueCurve:get(torqueCurve.keyframes[1].time)
    local minTorque = 0.05*firstTorque

    --20250723 -- only for mr vehicles
    if vehicle.mrIsMrVehicle then
        if lastTorque>minTorque then
            maxRpm = lastTime+vehicle.mrGovernorRange
            --20250610 - add another point just before the last one
            torqueCurve:addKeyframe({0.8*lastTorque, time = lastTime+0.4*vehicle.mrGovernorRange})
            torqueCurve:addKeyframe({minTorque, time = maxRpm})
        end
    else
        --small governor range
        if lastTorque>minTorque then
            maxRpm = lastTime+100
            torqueCurve:addKeyframe({lastTorque*0.5, time = maxRpm})
        end
    end

    local newMotor = superFunc(vehicle, minRpm, maxRpm, maxForwardSpeed, maxBackwardSpeed, torqueCurve, brakeForce, forwardGears, backwardGears, minForwardGearRatio, maxForwardGearRatio, minBackwardGearRatio, maxBackwardGearRatio, ptoMotorRpmRatio, minSpeed)


    newMotor.mrLastMinMotorRot = 0
    newMotor.mrLastMotorObjectRotSpeed = 0
    newMotor.mrLastMotorObjectRotSpeedPrev1 = 0
    newMotor.mrLastMotorObjectRotSpeedPrev2 = 0
    newMotor.mrMotorRpmSmoothed = 0
    newMotor.mrLastClutchRotSpeed = 0
    newMotor.mrLastClutchRotSpeedPrev1 = 0
    newMotor.mrLastClutchRotSpeedPrev2 = 0
    newMotor.mrLastMotorObjectGearRatio = 0
    newMotor.mrIsChangingDirection = false
    newMotor.mrLastDirection = newMotor.currentDirection
    newMotor.mrMinRot = newMotor.minRpm * math.pi / 30
    newMotor.mrMaxRot = newMotor.maxRpm * math.pi / 30
    newMotor.mrMinEcoRot = 0
    newMotor.mrMinEcoRpm = 0
    newMotor.mrPeakTorqueRot = 0
    newMotor.mrPeakTorqueRpm = 0
    newMotor.lowBrakeForceLocked = true
    newMotor.mrClutchingMaxRot = (newMotor.mrMinRot+newMotor.mrMaxRot)/2.6

    --filling powerBand rpm limits (at least 94% max power)
    newMotor.mrPowerBandMaxRpm = 0
    newMotor.mrPowerBandMinRpm = 0
    newMotor.mrPeakPowerRpm = newMotor.peakMotorPowerRotSpeed*30/math.pi

    local rpm = minRpm
    local bestTq = 0
    while rpm<maxRpm do
        local tq = torqueCurve:get(rpm)

        if tq>bestTq then
            bestTq = tq
            newMotor.mrPeakTorqueRpm = rpm
            newMotor.mrPeakTorqueRot = rpm*math.pi/30
        end

        if newMotor.mrMinEcoRot==0 and tq>0.93*newMotor.peakMotorTorque then
            newMotor.mrMinEcoRpm = rpm
            newMotor.mrMinEcoRot = rpm*math.pi/30
        end

        local power = tq*rpm*math.pi/30
        if newMotor.mrPowerBandMinRpm==0 and power>=0.94*newMotor.peakMotorPower then
            newMotor.mrPowerBandMinRpm = rpm
        elseif newMotor.mrPowerBandMinRpm~=0 and power<0.94*newMotor.peakMotorPower then
            newMotor.mrPowerBandMaxRpm = rpm-25
            break
        end
        rpm = rpm + 25
    end

    --20250607 - if powerband is too narrow => check with 90%
    if (newMotor.mrPowerBandMaxRpm-newMotor.mrPowerBandMinRpm)<250 then
        newMotor.mrPowerBandMaxRpm = 0
        newMotor.mrPowerBandMinRpm = 0
        rpm = minRpm
        while rpm<maxRpm do
            local power = torqueCurve:get(rpm)*rpm*math.pi/30
            if newMotor.mrPowerBandMinRpm==0 and power>=0.9*newMotor.peakMotorPower then
                newMotor.mrPowerBandMinRpm = rpm
            elseif newMotor.mrPowerBandMinRpm~=0 and power<0.9*newMotor.peakMotorPower then
                newMotor.mrPowerBandMaxRpm = rpm-25
                break
            end
            rpm = rpm + 25
        end
    end



    newMotor.mrBestStartGearSelected = 0
    newMotor.mrBestStartGearWaitingForStandstill = true
    newMotor.mrTransmissionLastShiftGlobalRatio = 0
    newMotor.mrTransmissionLastShiftDirection = 0
--     newMotor.mrTransmissionLastShiftDirectionTimer = 0
--     newMotor.mrTransmissionLastShiftDirectionTime = 1500 try new gear/group combo for at least 1.5s before shifting in the opposite direction (up or down)

    newMotor.mrTransmissionZeroAccShiftingTimer = 0
    newMotor.mrTransmissionZeroAccShiftingTime = 300 -- allow less brutal down shifting while "engine braking"

    newMotor.mrPreventAutoGearShiftTimer = 0
    newMotor.mrPreventAutoGroupShiftTimer = 0
    newMotor.mrPreventAutoGearShiftTime = 2500
    newMotor.mrPreventAutoGroupShiftTime = 2500

    newMotor.mrTransmissionLugTime = 0
    newMotor.mrTransmissionLugMaxTime = 600

    --newMotor.mrTransmissionNeedShiftUpTime = 0
    --newMotor.mrTransmissionNeedShiftUpMaxTime = 400

    newMotor.mrClutchSlippingTime = 4000 --max clutch slipping time

    newMotor.mrManualGearShifterActivated = false
    newMotor.mrManualGroupShifterActivated = false

    if vehicle.mrIsMrCombine then
        if vehicle.mrCombineSpotRate==0 then
            vehicle.mrCombineSpotRate = newMotor.peakMotorPower / 6
        end
    end

    newMotor.mrCvtRatioIncRate = 0 --only for mr CVT transmission

    newMotor.mrLastMotorExternalTorqueChange = 0
    newMotor.mrLastMinRotForPTOidle = 0
    newMotor.mrLastMinRotForPTO = 0
    --newMotor.mrLastPtoPower = 0

    --newMotor.mrNewGearPrev1 = 0
    --newMotor.mrNewGearPrev2 = 0

    newMotor.mrGearboxAvgAbsAccPedal = 0

    newMotor.mrTransmissionTakeOffTimerNeeded = true
    newMotor.mrTransmissionTakeOffTimerTime = 800 --we try the bestStartGear for 800ms before trying to get something better
    newMotor.mrTransmissionLastStartGearboxGlobalRatio = 100 -- 100 ratio means 3.77kph @1000rpm

    return newMotor

end
VehicleMotor.new = Utils.overwrittenFunction(VehicleMotor.new, VehicleMotor.mrNew)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--problem1 = when driving in manual mode for the transmission, the game is "unplayable" with the starting Challenger MT655. First reverse gear is very slow, and everytime you reverse, you have to shift up 6-7 times to get a normal reverse speed
--problem2 = when playing with manual clutch : we can use the key/button to change direction without using the clutch => not wanted
--problem3 = when driving in manual mode for the transmission, when the game load, the selected gear = neutral and the currentDirection = 1 => if we press the change direction button, the game select the reverse direction first
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrChangeDirection = function(self, superFunc, direction, force)

    local targetDirection
    if direction == nil then
        if self.gear == 0 and self.targetGear == 0 and (self.backwardGears ~= nil or self.forwardGears ~= nil) then --fix for problem3
            force = true
            targetDirection = 1
        else
            targetDirection = -self.currentDirection
        end
    else
        targetDirection = direction
    end

    if self.backwardGears == nil and self.forwardGears == nil then
        self.currentDirection = targetDirection
        SpecializationUtil.raiseEvent(self.vehicle, "onGearDirectionChanged", self.currentDirection)
        return
    end

    local changeAllowed = (self.directionChangeUseGroup and not self.gearGroupChangedIsLocked)
                       or (self.directionChangeUseGear and not self.gearChangedIsLocked)
                       or (not self.directionChangeUseGear and not self.directionChangeUseGroup)
    if changeAllowed then
        if targetDirection ~= self.currentDirection or force then

            if self.gear~=nil and self.gear~=0 then
                if self.mrDirectionKeepCurrentGear then
                    --MR : keep the same gear when changing direction
                    self.directionChangeGearIndex = self.gear
                    self.directionLastGear = self.gear
                elseif self.currentDirection < 0 then
                    --MR : keep the last selected reverse gear
                    self.directionChangeGearIndex = self.gear
                end
            end

            --MR : check if really allowed
            if self.directionChangeTime>0 then --0 = power shuttle (no clutch needed)
                if self.directionChangeUseGroup and not self:getIsGearGroupChangeAllowed() then
                    SpecializationUtil.raiseEvent(self.vehicle, "onClutchCreaking", true, true)
                    return
                elseif self.directionChangeUseGear and not self:getIsGearChangeAllowed() then
                    SpecializationUtil.raiseEvent(self.vehicle, "onClutchCreaking", true, false)
                    return
                end
            end

            self.currentDirection = targetDirection

            if self.directionChangeTime == 0 then
                if self:getUseAutomaticGearShifting() then
                    self.directionChangeTimer = 0
                end
            elseif self.directionChangeTime > 0 then
                self.directionChangeTimer = self.directionChangeTime
                self.gear = 0
                self.minGearRatio = 0
                self.maxGearRatio = 0
            end

            local oldGearGroupIndex = self.activeGearGroupIndex
            if self.currentDirection < 0 then
                if self.directionChangeUseGear then
                    self.directionLastGear = self.targetGear
                    if not self:getUseAutomaticGearShifting() or not self.lastManualShifterActive then
                        self.targetGear = self.directionChangeGearIndex
                    end

                    self.currentGears = self.backwardGears or self.forwardGears
                elseif self.directionChangeUseGroup then
                    self.directionLastGroup = self.activeGearGroupIndex
                    if not self:getUseAutomaticGearShifting() then
                        self.activeGearGroupIndex = self.directionChangeGroupIndex
                    end
                end
            else
                if self.directionChangeUseGear then
                    if not self:getUseAutomaticGearShifting() or not self.lastManualShifterActive then
                        if self.directionLastGear > 0 then
                            if self.mrDirectionKeepCurrentGear or not self:getUseAutomaticGearShifting() then
                                self.targetGear = self.directionLastGear
                            else
                                self.targetGear = self.defaultForwardGear
                            end
                        else
                            self.targetGear = self.defaultForwardGear
                        end
                    end

                    self.currentGears = self.forwardGears
                elseif self.directionChangeUseGroup and not self:getUseAutomaticGearShifting() then
                    if self.directionLastGroup > 0 then
                        self.activeGearGroupIndex = self.directionLastGroup
                    else
                        self.activeGearGroupIndex = self.defaultGearGroup
                    end
                end
            end

            if not self:getUseAutomaticGearShifting() then
                SpecializationUtil.raiseEvent(self.vehicle, "onGearDirectionChanged", self.currentDirection)

                local directionMultiplier = self.directionChangeUseGear and self.currentDirection or 1
                SpecializationUtil.raiseEvent(self.vehicle, "onGearChanged", self.gear * directionMultiplier, self.targetGear * directionMultiplier, self.directionChangeTime, self.previousGear)

                if self.activeGearGroupIndex ~= oldGearGroupIndex then
                    SpecializationUtil.raiseEvent(self.vehicle, "onGearGroupChanged", self.activeGearGroupIndex, self.directionChangeTime)
                end
            end

            if self.directionChangeTime == 0 and not self:getUseAutomaticGearShifting() then
                self:applyTargetGear()
            end

        end
    end


end
VehicleMotor.changeDirection = Utils.overwrittenFunction(VehicleMotor.changeDirection, VehicleMotor.mrChangeDirection)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--problem = when driving in manual mode for the transmission, when driving in reverse, if we "shift up", the game decrease the speed (shift a gear down).
--This is not natural and not convenient, especially when driving a tractor with a powershuttle
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrShiftGear = function(self, superFunc, up)
    if not self.gearChangedIsLocked then
        if self:getIsGearChangeAllowed() then
            local newGear
            if self.targetGear==0 then --in neutral
                newGear = 1
                if up then
                    self:changeDirection(1)
                else
                    self:changeDirection(-1)
                end
            else
                if up then
                    newGear = self.targetGear + 1
                    if self.currentDirection > 0 or self.backwardGears == nil then
                        if newGear > #self.forwardGears then
                            newGear = #self.forwardGears
                        end
                    elseif self.currentDirection < 0 or self.backwardGears ~= nil then
                        if newGear > #self.backwardGears then
                            newGear = #self.backwardGears
                        end
                    end
                else
                    newGear = self.targetGear - 1
                end
            end

            if newGear ~= self.targetGear then
                self:setGear(newGear)
                self.lastManualShifterActive = false
                self.mrManualGearShifterActivated = true
            end
        else
            SpecializationUtil.raiseEvent(self.vehicle, "onClutchCreaking", true, false)
        end
    end
end
VehicleMotor.shiftGear = Utils.overwrittenFunction(VehicleMotor.shiftGear, VehicleMotor.mrShiftGear)


VehicleMotor.mrGetMinMaxGearRatio = function(self, superFunc)
    local minRatio = self.minGearRatio
    local maxRatio = self.maxGearRatio
    return minRatio, maxRatio
end
VehicleMotor.getMinMaxGearRatio = Utils.overwrittenFunction(VehicleMotor.getMinMaxGearRatio, VehicleMotor.mrGetMinMaxGearRatio)






---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--few adjustment for sound, remove useless code with MR, fix small visual bug
--motor engine sound rpm = look at the call to "setLastRpm" function below
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrUpdate = function(self, superFunc, dt)
    local vehicle = self.vehicle
    if next(vehicle.spec_motorized.differentials) ~= nil and vehicle.spec_motorized.motorizedNode ~= nil then
        local lastMotorRotSpeed = self.motorRotSpeed
        local lastDiffRotSpeed = self.differentialRotSpeed
        self.motorRotSpeed, self.differentialRotSpeed, self.gearRatio = getMotorRotationSpeed(vehicle.spec_motorized.motorizedNode)

        --MR
        if self.gearShiftMode ~= VehicleMotor.SHIFT_MODE_MANUAL_CLUTCH and not self.mrTransmissionIsHydrostatic then
            -- dynamically adjust the max gear ratio while starting in a gear and have not reached the min. differential speed
            -- this simulates clutch slipping and allows a smooth acceleration
            if (self.backwardGears or self.forwardGears) and self.gearRatio ~= 0 and self.maxGearRatio ~= 0 then
                if self.lastAcceleratorPedal ~= 0 then
                    local slippingWantedRot = MathUtil.lerp(self.mrMinRot, self.mrClutchingMaxRot, math.abs(self.lastAcceleratorPedal))
                    local minDifferentialSpeed = slippingWantedRot / math.abs(self.maxGearRatio) * math.pi / 30
                    if math.abs(self.differentialRotSpeed) < minDifferentialSpeed * 0.75 then
                        self.clutchSlippingTimer = self.mrClutchSlippingTime
                        self.clutchSlippingGearRatio = self.gearRatio
                    else
                        self.clutchSlippingTimer = math.max(self.clutchSlippingTimer - dt, 0)
                    end
                else
                    self.clutchSlippingTimer = 0
                end
            end
        end

        --[[
        if not self:getUseAutomaticGearShifting() then
            local accelerationPedal = self.lastAcceleratorPedal * self.currentDirection

            -- calculate additional rpm if clutch is engaged and user is pressing the accelerator pedal
            local clutchValue = 0
            if (self.minGearRatio == 0 and self.maxGearRatio == 0) or self.manualClutchValue > 0.1 then
                clutchValue = 1
            end
            local direction = clutchValue * accelerationPedal
            if direction == 0 then
                direction = -1
            end

            --MR local accelerationSpeed = direction > 0 and (self.motorRotationAccelerationLimit * 0.02) or self.dampingRateZeroThrottleClutchEngaged * 30 * math.pi
            local accelerationSpeed = direction > 0 and (self.motorRotationAccelerationLimit * 0.002) or self.dampingRateZeroThrottleClutchEngaged * 30 * math.pi
            local minRotSpeed = self.minRpm * math.pi / 30
            local maxRotSpeed = self.maxRpm * math.pi / 30
            self.motorRotSpeedClutchEngaged = math.min(math.max(self.motorRotSpeedClutchEngaged + direction * accelerationSpeed * dt, minRotSpeed), minRotSpeed + (maxRotSpeed - minRotSpeed) * accelerationPedal)
            self.motorRotSpeed = math.max(self.motorRotSpeed, self.motorRotSpeedClutchEngaged)
        end
        --]]

        if g_physicsDtNonInterpolated > 0.0 and not getIsSleeping(vehicle.rootNode) then
            self.lastMotorAvailableTorque, self.lastMotorAppliedTorque, self.lastMotorExternalTorque = getMotorTorque(vehicle.spec_motorized.motorizedNode)
        end

        self.motorAvailableTorque, self.motorAppliedTorque, self.motorExternalTorque = self.lastMotorAvailableTorque, self.lastMotorAppliedTorque, self.lastMotorExternalTorque

        -- apply virtual pto torque factor
        self.motorAppliedTorque = self.motorAppliedTorque - self.motorExternalTorque
        self.motorExternalTorque = math.min(self.motorExternalTorque * self.externalTorqueVirtualMultiplicator, self.motorAvailableTorque - self.motorAppliedTorque)
        self.motorAppliedTorque = self.motorAppliedTorque + self.motorExternalTorque

        local motorRotAcceleration, differentialRotAcceleration = 0, 0
        if g_physicsDtNonInterpolated > 0 then
            motorRotAcceleration = (self.motorRotSpeed - lastMotorRotSpeed) / (g_physicsDtNonInterpolated * 0.001)
            differentialRotAcceleration = (self.differentialRotSpeed - lastDiffRotSpeed) / (g_physicsDtNonInterpolated * 0.001)
        end

        self.motorRotAcceleration = motorRotAcceleration
        self.motorRotAccelerationSmoothed = 0.8 * self.motorRotAccelerationSmoothed + 0.2 * motorRotAcceleration

        self.differentialRotAcceleration = differentialRotAcceleration
        self.differentialRotAccelerationSmoothed = 0.95 * self.differentialRotAccelerationSmoothed + 0.05 * differentialRotAcceleration

        self.requiredMotorPower = math.huge
    else
        local _, gearRatio = self:getMinMaxGearRatio()
        self.differentialRotSpeed = WheelsUtil.computeDifferentialRotSpeedNonMotor(vehicle)
        self.motorRotSpeed = math.max(math.abs(self.differentialRotSpeed * gearRatio), 0)
        self.gearRatio = gearRatio
    end

    -- the clamped motor rpm always is higher-equal than the required rpm by the pto
    --local ptoRpm = math.min(PowerConsumer.getMaxPtoRpm(self.vehicle)*self.ptoMotorRpmRatio, self.maxRpm)
    -- smoothing for raise/fall of ptoRpm
    if self.lastPtoRpm == nil then
        self.lastPtoRpm = self.minRpm
    end
    local ptoRpm = PowerConsumer.getMaxPtoRpm(self.vehicle)*self.ptoMotorRpmRatio
    if ptoRpm > self.lastPtoRpm then
        self.lastPtoRpm = math.min(ptoRpm, self.lastPtoRpm + self.maxRpm*dt/2000)
    elseif ptoRpm < self.lastPtoRpm then
        self.lastPtoRpm = math.max(self.minRpm, self.lastPtoRpm - self.maxRpm*dt/1000)
    end

    -- client will recieve this value from the server
    if self.vehicle.isServer then
        --MR local clampedMotorRpm = math.max(self.motorRotSpeed*30/math.pi, math.min(self.lastPtoRpm, self.maxRpm), self.minRpm)
        local clampedMotorRpm = self:getNonClampedMotorRpm() --we don't want a "clamped motor rpm" (this is not realistic)
        self:setLastRpm(clampedMotorRpm)

        self.equalizedMotorRpm = clampedMotorRpm

        local rawLoadPercentage = self:getMotorAppliedTorque() / math.max(self:getMotorAvailableTorque(), 0.0001)
        self.rawLoadPercentageBuffer = self.rawLoadPercentageBuffer + rawLoadPercentage
        self.rawLoadPercentageBufferIndex = self.rawLoadPercentageBufferIndex + 1
        if self.rawLoadPercentageBufferIndex >= 2 then
            self.rawLoadPercentage = self.rawLoadPercentageBuffer / 2
            self.rawLoadPercentageBuffer = 0
            self.rawLoadPercentageBufferIndex = 0
        end

        if self.rawLoadPercentage < 0.01 and self.lastAcceleratorPedal < 0.2
        and not ((self.backwardGears or self.forwardGears) and self.gear == 0 and self.targetGear ~= 0) then
            -- while rolling but not currently changing gears
            self.rawLoadPercentage = -1
        else
            -- normal driving load is at 0 while motor is at idle load to keep it running and at 1 while it's at max load
            local idleLoadPct = 0.05 -- TODO change to real idle percentage
            self.rawLoadPercentage = (self.rawLoadPercentage - idleLoadPct) / (1 - idleLoadPct)
        end

        local accelerationPercentage = math.min((self.vehicle.lastSpeedAcceleration * 1000 * 1000 * self.vehicle.movingDirection) / self.accelerationLimit, 1)
        if accelerationPercentage < 0.95 and self.lastAcceleratorPedal > 0.2 then
            self.accelerationLimitLoadScale = 1
            self.accelerationLimitLoadScaleTimer = self.accelerationLimitLoadScaleDelay
        else
            if self.accelerationLimitLoadScaleTimer > 0 then
                self.accelerationLimitLoadScaleTimer = self.accelerationLimitLoadScaleTimer - dt

                local alpha = math.max(self.accelerationLimitLoadScaleTimer / self.accelerationLimitLoadScaleDelay, 0)
                self.accelerationLimitLoadScale = math.sin((1 - alpha) * 3.14) * 0.85
            end
        end

        if accelerationPercentage > 0 then
            self.rawLoadPercentage = math.max(self.rawLoadPercentage, accelerationPercentage * self.accelerationLimitLoadScale)
        end

        -- while we are not accelerating the constantAccelerationCharge is at 1, so the max. raw load from the engine is used. If we are accelerating we use only 80% of the load
        --MR : not realistic ? when accelerating, we can also load the engien to 100%
--         self.constantAccelerationCharge = 1 - math.min((math.abs(self.vehicle.lastSpeedAcceleration) * 1000 * 1000) / self.accelerationLimit, 1)
--         if self.rawLoadPercentage > 0 then
--             self.rawLoadPercentage = self.rawLoadPercentage * MAX_ACCELERATION_LOAD + self.rawLoadPercentage * (1 - MAX_ACCELERATION_LOAD) * self.constantAccelerationCharge
--         end

        --this is not MR at all
--         if self.backwardGears or self.forwardGears then
--             if self:getUseAutomaticGearShifting() then
--                 -- if we are in automatic mode and we are stuck in one gear for a while we try to reduce the shifting time
--                 -- like this are are not loosing too much speed while shifting and more gears are an option
--                 -- especially helpfull if we picked the wrong gear in field work
--                 if self.constantRpmCharge > 0.99 then
--                     if self.maxRpm - clampedMotorRpm < 50 then
--                         self.gearChangeTimeAutoReductionTimer = math.min(self.gearChangeTimeAutoReductionTimer  + dt, self.gearChangeTimeAutoReductionTime)
--                         self.gearChangeTime = self.gearChangeTimeOrig * (1 - self.gearChangeTimeAutoReductionTimer / self.gearChangeTimeAutoReductionTime)
--                     else
--                         self.gearChangeTimeAutoReductionTimer = 0
--                         self.gearChangeTime = self.gearChangeTimeOrig
--                     end
--                 else
--                     self.gearChangeTimeAutoReductionTimer = 0
--                     self.gearChangeTime = self.gearChangeTimeOrig
--                 end
--             end
--         end
    end

    self:updateSmoothLoadPercentage(dt, self.rawLoadPercentage)

    self.idleGearChangeTimer = math.max(self.idleGearChangeTimer - dt, 0)

    if self.forwardGears or self.backwardGears then
        self:updateStartGearValues(dt)

        local clutchPedal = self:getClutchPedal()
        self.lastSmoothedClutchPedal = self.lastSmoothedClutchPedal * 0.9 + clutchPedal * 0.1
        --MR fix visual bug = left foot keeps going from pedal clutch to idle
        if self.lastSmoothedClutchPedal<0.01 then
            self.lastSmoothedClutchPedal = 0
        end
    else
        self.lastSmoothedClutchPedal = 0
    end

    self.lastModulationTimer = self.lastModulationTimer + dt * -0.0009 --MODULATION_SPEED
    self.lastModulationPercentage = math.sin(self.lastModulationTimer) * math.sin((self.lastModulationTimer + 2) * 0.3) * 0.8 + math.cos(self.lastModulationTimer * 5) * 0.2

end
VehicleMotor.update = Utils.overwrittenFunction(VehicleMotor.update, VehicleMotor.mrUpdate)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--we don't want the engine rpm to fluctuate for nothing. This doesn't feel realistic and it is not needed with MR engine
--getLastModulatedMotorRpm is the function called to display rpm needle in cab
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetLastModulatedMotorRpm = function(self, superFunc)
    --superFunc(self)
    return self.lastMotorRpm
end
VehicleMotor.getLastModulatedMotorRpm = Utils.overwrittenFunction(VehicleMotor.getLastModulatedMotorRpm, VehicleMotor.mrGetLastModulatedMotorRpm)



---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- Manage CombineSpeedLimit function of material rate
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetSpeedLimit = function(self, superFunc)
    local spdLimit = superFunc(self)
    if self.vehicle.mrIsMrCombine then
        spdLimit = math.min(spdLimit, self.vehicle.mrCombineSpeedLimit)
    end
    if self.vehicle.mrIsMrBaler then
        spdLimit = math.min(spdLimit, self.vehicle.mrBalerSpeedLimit)
    end
    return spdLimit
end
VehicleMotor.getSpeedLimit = Utils.overwrittenFunction(VehicleMotor.getSpeedLimit, VehicleMotor.mrGetSpeedLimit)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- simplified version for MR with sub-function to enhance readability
-- 20250427 - not so "simple" once every case are managed
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrUpdateGear = function(self, acceleratorPedal, brakePedal, dt)

    if not self.vehicle.mrWheelShapesCreated then
        return
    end

    local changingDirection = false
    local justChangedDirection = false
    if self.currentDirection~=self.mrLastDirection then
        justChangedDirection = true
        self.mrLastDirection = self.currentDirection
    end

    local applyStartGearNeeded = false --if true, we don't wait to call "self:applyTargetGear()"
    self.lastAcceleratorPedal = acceleratorPedal

    local waitingForTimer = false
    local needShifting = false
    if self.gearChangeTimer >= 0 then --there is a timer for gear change running
        self.gearChangeTimer = self.gearChangeTimer - dt --updating the timer (decrease remaining time)
        waitingForTimer = true
        if self.gearChangeTimer<0 then
            needShifting = true
        end
    end
    if self.groupChangeTimer >= 0 then --there is a timer for group change running
        self.groupChangeTimer = self.groupChangeTimer - dt --updating the timer (decrease remaining time)
        waitingForTimer = true
        if self.groupChangeTimer<0 then
            needShifting = true
        end
    end
    if self.directionChangeTimer >= 0 then --there is a timer for direction change running
        self.directionChangeTimer = self.directionChangeTimer - dt --updating the timer (decrease remaining time)
        waitingForTimer = true
        if self.directionChangeTimer<0 then
            needShifting = true
            changingDirection = true
        end
    end

    if needShifting and self.gearChangeTimer < 0 and self.groupChangeTimer < 0 and self.directionChangeTimer < 0 then --check if this is gear change time
        if self.targetGear ~= 0 then
            --20261121 - do not allow shift gear up when accpedal is less than 0.15 -- Example : player is fully accelerating, gearbox autoshift logic decide to shift 1 or 2 gears up. But this is a slow gearbox. When the shift time is ready, the player has released the acc pedal because he wants to slow down
            if not changingDirection and self.gear==0 and self.previousGear>0 and self.targetGear>self.previousGear and math.abs(acceleratorPedal)<0.15 and self:getUseAutomaticGearShifting() and not self.mrManualGearShifterActivated and not self.mrManualGroupShifterActivated then
                --cancel gear change ?
                self.targetGear = self.previousGear
            end
            self:applyTargetGear()
            --reset all timers = stop them since we already apply new gear / group
            self.gearChangeTimer = -1
            self.groupChangeTimer = -1
            self.directionChangeTimer = -1
            self.autoGearChangeTimer = self.autoGearChangeTime
        end
    end

    if justChangedDirection and self:getUseAutomaticGearShifting() then
        --reset all timers, we want the autogear to select the right starting gear for the new direction
        --self.gearChangeTimer = -1
        --self.groupChangeTimer = -1
        --self.directionChangeTimer = -1
        self.mrPreventAutoGearShiftTimer = 0
        self.mrPreventAutoGroupShiftTimer = 0
        --self.mrTransmissionLastShiftDirectionTimer = 0
        self.autoGearChangeTimer = 0
        self.previousGear = 0
        self.mrBestStartGearSelected = 0
        waitingForTimer = false

        if self.mrDirectionKeepCurrentGear and self.directionChangeGearIndex~=0 then
            --keep the same gear when changing direction
            justChangedDirection = false
            self.mrBestStartGearSelected = self.directionChangeGearIndex
        end

    end

    if self.mrBestStartGearSelected~=0 and (acceleratorPedal==0 or self:getManualClutchPedal() > 0.6) then
        self.autoGearChangeTimer = 500 -- use the start gear for 500ms before trying to get a better gear
    end

    if not waitingForTimer then
        local gearSign = 0
        if acceleratorPedal > 0 then
            if self.minForwardGearRatio ~= nil then
                self.minGearRatio = self.minForwardGearRatio
                self.maxGearRatio = self.maxForwardGearRatio
            else
                gearSign = 1
            end
        elseif acceleratorPedal < 0 then
            if self.minBackwardGearRatio ~= nil then
                self.minGearRatio = -self.minBackwardGearRatio
                self.maxGearRatio = -self.maxBackwardGearRatio
            else
                gearSign = -1
            end
        else
            if self.maxGearRatio > 0 then
                if self.minForwardGearRatio == nil then
                    gearSign = 1
                end
            elseif self.maxGearRatio < 0 then
                if self.minBackwardGearRatio == nil then
                    gearSign = -1
                end
            end
        end

        local newGear = self.gear

        if self.backwardGears or self.forwardGears then
            self.autoGearChangeTimer = math.max(0, self.autoGearChangeTimer - dt)
            if self:getUseAutomaticGearShifting() and self:getManualClutchPedal() <= 0.5 then

                --self.mrTransmissionLastShiftDirectionTimer = math.max(0, self.mrTransmissionLastShiftDirectionTimer - dt)

--                 if self.mrTransmissionLastShiftDirectionTimer==0 then
--                     self.mrTransmissionLastShiftDirection = 0
--                 end

                --20250606 - prevent autoshifting gears for 2.5s if player select a gear himself
                if self.mrManualGearShifterActivated then
                    self.mrManualGearShifterActivated = false
                    self.mrPreventAutoGearShiftTimer = self.mrPreventAutoGearShiftTime
                end

                --20250616 - prevent autoshifting groups for 2.5s if player select a group himself
                if self.mrManualGroupShifterActivated then
                    self.mrManualGroupShifterActivated = false
                    self.mrPreventAutoGroupShiftTimer = self.mrPreventAutoGroupShiftTime
                end

                self.mrPreventAutoGearShiftTimer = math.max(0, self.mrPreventAutoGearShiftTimer - dt)
                self.mrPreventAutoGroupShiftTimer = math.max(0, self.mrPreventAutoGroupShiftTimer - dt)

                -- the users action to accelerate will always allow shifting
                -- this is just to avoid shifting while vehicle is not moving, but shifting conditions change (attaching tool, lowering/lifting tool etc.)
                -- 20250420 - we don't rely on "getIsAutomaticShiftingAllowed" anymore => not correct :"jointDesc.isMoving" is always true for "JOINTTYPE_TRAILER" for example
                if self.autoGearChangeTimer == 0 and (self.mrPreventAutoGearShiftTimer<=0 or self.mrPreventAutoGroupShiftTimer<=0 or justChangedDirection) then

                    --20250529 - use differentialRotSpeed instead of vehicle.lastSpeed => if slipping a lot, prevent starting in 3, shifting in 4, but losing all speed (while wheels are still slipping a lot) and shift back in 3 etc etc etc
                    if math.abs(self.differentialRotSpeed) < 0.03 or Vehicle.mrGetIdleTurningActive(self.vehicle) or justChangedDirection then -- rot 0.03 = 1.03kph

                        if acceleratorPedal==0 or justChangedDirection or self.mrBestStartGearSelected==0 then
                            local force = justChangedDirection
                            if self.mrBestStartGearWaitingForStandstill and self.differentialRotSpeed==0 then
                                force = true
                                self.mrBestStartGearWaitingForStandstill = false
                            end
                            newGear = VehicleMotor.mrManageUpdateStartGear(self, gearSign, force)
                            applyStartGearNeeded = true
                            self.mrTransmissionLastStartGearboxGlobalRatio = self.currentGears[newGear].ratio
                            if self.gearGroups ~= nil then
                                self.mrTransmissionLastStartGearboxGlobalRatio = self.mrTransmissionLastStartGearboxGlobalRatio * self.gearGroups[self.activeGearGroupIndex].ratio
                            end
                        end

                        --takeOffTimer needed
                        self.mrTransmissionTakeOffTimerNeeded = true

                    else
                        if math.abs(self.vehicle.lastSpeed) > 0.0003 then --0.0003 = 1.08kph // avoid shifting up gears while not moving (against a wall/tree for example)
                            if self.mrBestStartGearSelected~=0 then
                                self.autoGearChangeTimer = self.autoGearChangeTime --avoid changing gears right after switching from standstill to moving
                                self.mrBestStartGearSelected = 0
                            end
                        end

                        if self.mrTransmissionTakeOffTimerNeeded then
                            self.mrTransmissionTakeOffTimerNeeded = false
                            self.autoGearChangeTimer = self.mrTransmissionTakeOffTimerTime
                        end

                        if self.gear ~= 0 then
                            if self.autoGearChangeTimer == 0 then
                                if self:getUseAutomaticGroupShifting() and self.gearGroups ~= nil then
                                    local newGroup
                                    if self.gearChangeTime<=self.groupChangeTime then
                                        newGear, newGroup = VehicleMotor.mrFindBestGearCombination(self, self.gear, self.currentGears, self.mrPreventAutoGearShiftTimer<=0, self.gearChangeTime, self.activeGearGroupIndex, self.gearGroups, self.mrPreventAutoGroupShiftTimer<=0, self.groupChangeTime, acceleratorPedal, dt)
                                    else
                                        newGroup, newGear = VehicleMotor.mrFindBestGearCombination(self, self.activeGearGroupIndex, self.gearGroups, self.mrPreventAutoGroupShiftTimer<=0, self.groupChangeTime, self.gear, self.currentGears, self.mrPreventAutoGearShiftTimer<=0, self.gearChangeTime, acceleratorPedal, dt)
                                    end
                                    if newGroup~=self.activeGearGroupIndex then
                                        --do not wait to shift group
                                        self:setGearGroup(newGroup)
                                    end

                                elseif self.mrPreventAutoGearShiftTimer<=0 then
                                    newGear, _ = VehicleMotor.mrFindBestGearCombination(self, self.gear, self.currentGears, true, self.gearChangeTime, nil, nil, false, 0, acceleratorPedal, dt)
                                end
                            end
                        end
                    end
                end

            end --end use auto shift

        end
        if newGear ~= self.gear then

            --// 2026-11-21 = check accpedal too. we don't want to select a starting gear while braking for example
            --// 2026-12-18 : check clutch pedal too. We don't want to select a starting gear while the wheels are not driven by the engine
            if newGear<self.gear and math.abs(acceleratorPedal)>0.3 and math.abs(self.vehicle.lastSpeed) < 0.0003 and self:getManualClutchPedal()<0.1 then --0.0003 = 1.08kph
                self.mrBestStartGearSelected = newGear
            end

            self.targetGear = newGear
            self.previousGear = self.gear
            self.gear = 0
            self.minGearRatio = 0
            self.maxGearRatio = 0
            self.autoGearChangeTimer = self.autoGearChangeTime
            self.gearChangeTimer = self.gearChangeTime
            self.lastGearChangeTime = g_time

            local directionMultiplier = self.directionChangeUseGear and self.currentDirection or 1
            SpecializationUtil.raiseEvent(self.vehicle, "onGearChanged", self.gear * directionMultiplier, self.targetGear * directionMultiplier, self.gearChangeTimer, self.previousGear)

            if applyStartGearNeeded then
                if justChangedDirection and self.directionChangeTime>0 then
                    self.gearChangeTimer = -1
                    self.groupChangeTimer = -1
                    self.directionChangeTimer = self.directionChangeTime
                else
                    self:applyTargetGear()
                    --reset all timers = stop them since we already apply new gear / group
                    self.gearChangeTimer = -1
                    self.groupChangeTimer = -1
                    self.directionChangeTimer = -1
                end
            else
                self.mrBestStartGearWaitingForStandstill = true
            end

        end

        if applyStartGearNeeded and (acceleratorPedal==0  or justChangedDirection or self:getManualClutchPedal() > 0.6) then
            --self.mrTransmissionLastShiftDirection = 1 --do not allow auto shift down right after a starting gear is selected
            --self.mrTransmissionLastShiftDirectionTimer = self.mrTransmissionLastShiftDirectionTime
            --self.autoGearChangeTimer = 800 -- use the start gear for 800ms before trying to get a better gear
            self.mrBestStartGearSelected = newGear
        end

    end

    if self.gearShiftMode == VehicleMotor.SHIFT_MODE_MANUAL_CLUTCH then
        if self.backwardGears or self.forwardGears then

            local ratio = 0
            if self.currentGears[self.gear] ~= nil then
                local tarRatio = self.currentGears[self.gear].ratio * self:getGearRatioMultiplier()
                local differentialRotSpeed = math.max(math.abs(self.differentialRotSpeed), 0.01)
                local curRatio = math.min(self.motorRotSpeed / differentialRotSpeed, 2*math.abs(tarRatio))
                --curRatio = math.min(self.motorRotSpeed / math.max(self.differentialRotSpeed, 0.00001), 5000)
                ratio = MathUtil.lerp(math.abs(tarRatio), math.abs(curRatio), math.min(self.manualClutchValue^0.5, 0.9) / 0.9 * 0.5)
                ratio = ratio * math.sign(tarRatio)

            end


            self.minGearRatio, self.maxGearRatio = ratio, ratio

            if self.manualClutchValue == 0 and self.maxGearRatio ~= 0 then
                --local factor = (1 + self.differentialRotSpeed * self.maxGearRatio) / (0.1 + self.mrLastMotorObjectRotSpeed)
                local factor = 1
                if self.mrLastMotorObjectRotSpeed < (self.mrMinRot-1) then
                    factor = self.differentialRotSpeed * self.maxGearRatio / self.mrMinRot --clutch rpm against min rpm
                end
                if factor < 0.85 then
                    self.stallTimer = self.stallTimer + dt
                    if self.stallTimer > 300 then
                        self.vehicle:stopMotor()
                        self.lowBrakeForceLocked = true
                    end
                else
                    self.stallTimer = 0
                end
            else
                self.stallTimer = 0
            end
        end
    end

end


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--new function to separate code from updateGear
--fix problem = with manual direction change activated, when changing direction there is no new call to getBestStartGear
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrManageUpdateStartGear = function(self, gearSign, force)

    local newGear = self.gear
    local directionChanged = false
    local trySelectBestGear = false

    if gearSign < 0 and (self.currentDirection == 1 or self.gear == 0) then
        self:changeDirection(-1, true)
        directionChanged = true
    elseif gearSign > 0 and (self.currentDirection == -1 or self.gear == 0) then
        self:changeDirection(1, true)
        directionChanged = true
    elseif self.lastAcceleratorPedal ~= 0 and not Vehicle.mrGetIdleTurningActive(self.vehicle) then
        trySelectBestGear = true
    elseif self.mrBestStartGearSelected==0 then
        trySelectBestGear = true
    elseif self.mrBestStartGearSelected~=0 and not force and self.mrPreventAutoGearShiftTimer<=0 then
        return self.mrBestStartGearSelected
    end

    if directionChanged or force then
        self.mrBestStartGearSelected = 0 --reset best start gear and previous gear when changing direction
        self.previousGear = 0
        self.mrTransmissionLugTime = 0
        trySelectBestGear = true
    end

    if trySelectBestGear and self.mrPreventAutoGearShiftTimer<=0 then
        local bestGear, maxFactorGroup = VehicleMotor.mrGetBestStartGear(self, self.currentGears)
        newGear = bestGear

        if self:getUseAutomaticGroupShifting() and self.mrPreventAutoGroupShiftTimer<=0 then
            if maxFactorGroup ~= nil and maxFactorGroup ~= self.activeGearGroupIndex then
                self:setGearGroup(maxFactorGroup)
            end
        end
    end

    return newGear
end


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = checking both groups and gears if both are "autoshifted". No more "startGearThreshold"
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetBestStartGear = function(self, gears)

    local directionMultiplier = self.directionChangeUseGroup and 1 or self.currentDirection

    local bestGear, bestGroup = 1, 1
    local bestFactor = math.huge

    --20260919 - this function can be called while the tractor is already moving (changing direction at high speed for example)
    local minRatioWanted = self.mrClutchingMaxRot / math.max(4.444, math.abs(self.differentialRotSpeed)) --16kph = 4.444m/s => we want to limit the ratio at about 16kph @max engine rpm
    local maxRatioWanted = self.mrMaxRot / math.max(0.5, math.abs(self.differentialRotSpeed)) --we don't want to "block" the wheels/transmission

    local found = false

    if self.gearGroups ~= nil and self:getUseAutomaticGroupShifting() then
        --checking group and gear

        if self.gearChangeTime<=self.groupChangeTime then --gear shifting faster than group shifting
            for j=#self.gearGroups, 1, -1 do
                if found then
                    break
                end
                local groupRatio = self.gearGroups[j].ratio * directionMultiplier
                --check that the group is in the right direction

                if not self.directionChangeUseGroup or math.sign(groupRatio) == self.currentDirection then
                    for i=#gears, 1, -1  do
                        local factor = VehicleMotor.mrGetStartGearFactor(self, gears[i].ratio * groupRatio, minRatioWanted, maxRatioWanted)
                        if factor <= 1 then
                            bestGear = i
                            bestGroup = j
                            found = true
                            break
                        elseif factor < bestFactor then
                            bestFactor = factor
                            bestGear = i
                            bestGroup = j
                        end
                    end
                end
            end
        else --gear shifting slower than group shifting
            for i=#gears, 1, -1  do
                if found then
                    break
                end
                for j=#self.gearGroups, 1, -1 do
                    local groupRatio = self.gearGroups[j].ratio * directionMultiplier
                    if not self.directionChangeUseGroup or math.sign(groupRatio) == self.currentDirection then
                        local factor = VehicleMotor.mrGetStartGearFactor(self, gears[i].ratio * groupRatio, minRatioWanted, maxRatioWanted)
                        if factor <= 1 then
                            bestGear = i
                            bestGroup = j
                            found = true
                            break
                        elseif factor < bestFactor then
                            bestFactor = factor
                            bestGear = i
                            bestGroup = j
                        end
                    end
                end
            end
        end
    else
        --checking gears only, according to the current group
        local gearRatioMultiplier = self:getGearRatioMultiplier()
        for i=#gears, 1, -1 do
            local factor = VehicleMotor.mrGetStartGearFactor(self, gears[i].ratio * gearRatioMultiplier, minRatioWanted, maxRatioWanted)
            if factor <= 1 then
                bestGear = i
                break
            elseif factor < bestFactor then
                bestFactor = factor
                bestGear = i
            end
        end
    end

    return bestGear, bestGroup
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- VehicleMotor:getStartInGearFactor => can be called a lot of time = it needs to be very "fast" computing wise
--we don't take into account the slope factor or pull factor or implement draftforce
--we only care about available power and mass on driven wheels
--for starting gear, we want the "smaller" (highest gear) allowing the tractor to slip without moving
--once moving, the "updateGear" function will take care of finding the best gear for the job
--the lower the return value, the better the gear as a "startGear"
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetStartGearFactor = function(self, ratio, minRatioWanted, maxRatioWanted)

    local absRatio = math.abs(ratio)

    --driven wheels are not touching the ground
    if self.vehicle.spec_wheels.mrTotalWeightOnDrivenWheels<0.1 then
        --the closer to 7kph at 1000rpm, the better the result => ratio close to 53.85 (kph = 0.377 * engine rpm/ratio)
        local diff = 53.85-absRatio
        return 1 + diff*diff
    end


    if absRatio<minRatioWanted or absRatio>maxRatioWanted then
        return 1000+absRatio
    end

    -- if we cannot run the gear with at least 25% rpm with the current speed limit we skip it
    if self:getRequiredRpmAtSpeedLimit(ratio) < (self.minRpm + (self.maxRpm - self.minRpm) * 0.25) then
        return 9999
    end

    --local maxAvailableTorque = self.peakMotorTorque - self.lastMotorExternalTorque
    --local rimPull = absRatio*self.startGearValues.availablePower/self.peakMotorPowerRotSpeed
    local rimPull = absRatio * (self.peakMotorTorque - self.lastMotorExternalTorque)
    local slipFx = rimPull / (self.vehicle.spec_wheels.mrTotalWeightOnDrivenWheels)

    --we only want gear ratios that nearly allow the tractor to slip without moving
    --20260911 - take into account the current speed
    --if slipFx<0.87 then
    local lastSpd = self.vehicle:getLastSpeed()
    lastSpd = math.min(20, lastSpd)
    if slipFx<(0.75-0.01*lastSpd) then --0kph = 0.75 // 10kph = 0.65 // 20kph = 0.55
        return 1+1/absRatio --we return a value greater than 1 and the larger the ratio, the smaller the value so that, if no correct gear ratio is found for starting, we would take the gear with the highest ratio possible (usually, the first gear)
    end

    --the higher the gear (small ratio), the higher factor we return (but we want to be enough small to be under startGearThreshold)
    return 1/absRatio

end


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = we only need availablePower
-- Far easier for the cpu to handle
-- Cherry on the cake : it seems to fix the "memory usage going to the sky" when debugmode is active and GIANTS Studio is remote connected.
-- No more 32GB+ memory usage by "GIANTS Engine"
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrUpdateStartGearValues = function(self, superFunc, dt)
    if self.vehicle.mrTransmissionManagedByMR then --20260927 - AutoDrive can't use MR transmission autoshift logic.
        local neededPtoTorque = PowerConsumer.getTotalConsumedPtoTorque(self.vehicle, nil, nil, true) / self:getPtoMotorRpmRatio()
        local ptoPower = self.peakMotorPowerRotSpeed * neededPtoTorque
        self.startGearValues.availablePower = self.peakMotorPower - ptoPower
    else
        superFunc(self, dt)
    end
end
VehicleMotor.updateStartGearValues = Utils.overwrittenFunction(VehicleMotor.updateStartGearValues, VehicleMotor.mrUpdateStartGearValues)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = we want to keep trace of the shift direction when getIsAutomaticShiftingAllowed() is true
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrApplyTargetGear = function(self, superFunc)

    local gearRatioMultiplier = self:getGearRatioMultiplier()
    self.gear = self.targetGear
    if self.gearShiftMode ~= VehicleMotor.SHIFT_MODE_MANUAL_CLUTCH then
        if self.currentGears[self.gear] ~= nil then
            self.minGearRatio = self.currentGears[self.gear].ratio * gearRatioMultiplier
            self.maxGearRatio = self.minGearRatio

            --if self.vehicle:getIsAutomaticShiftingAllowed() then
            local newGlobalRatio = self.minGearRatio
            if math.sign(newGlobalRatio)~=math.sign(self.mrTransmissionLastShiftGlobalRatio) then
                self.mrTransmissionLastShiftDirection = 0
            elseif newGlobalRatio==self.mrTransmissionLastShiftGlobalRatio then
                self.mrTransmissionLastShiftDirection = 0
            elseif math.abs(newGlobalRatio)>math.abs(self.mrTransmissionLastShiftGlobalRatio) then
                self.mrTransmissionLastShiftDirection = -1 --downshift
            else
                self.mrTransmissionLastShiftDirection = 1 --upshift
            end
            self.mrTransmissionLastShiftGlobalRatio = newGlobalRatio
            --if self.mrTransmissionLastShiftDirection~=0 then
                --activate timer
                --self.mrTransmissionLastShiftDirectionTimer = self.mrTransmissionLastShiftDirectionTime
            --end
            --end

        else
            self.minGearRatio = 0
            self.maxGearRatio = 0
        end

        self.startDebug = 0
        self.mrPreventAutoGearShiftTimer = self.autoGearChangeTime
    end

    self.gearChangeTime = self.gearChangeTimeOrig

    local directionMultiplier = self.directionChangeUseGear and self.currentDirection or 1
    SpecializationUtil.raiseEvent(self.vehicle, "onGearChanged", self.gear * directionMultiplier, self.targetGear * directionMultiplier, 0, self.previousGear)

end
VehicleMotor.applyTargetGear = Utils.overwrittenFunction(VehicleMotor.applyTargetGear, VehicleMotor.mrApplyTargetGear)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = applyTargetGear applies the pending group and gear
-- problem = if manual gears and powershift group, it means that if a gear change is pending (or direction change), and we shift a group, the gear and group are shifted right now without waiting for timers
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrSetGearGroup = function(self, superFunc, groupIndex, isLocked)
    local lastActiveGearGroupIndex = self.activeGearGroupIndex
    self.activeGearGroupIndex = groupIndex
    self.gearGroupChangedIsLocked = isLocked

    if self.activeGearGroupIndex ~= lastActiveGearGroupIndex then
        if self.groupType == VehicleMotor.TRANSMISSION_TYPE.POWERSHIFT and self.activeGearGroupIndex > lastActiveGearGroupIndex then
            self.loadPercentageChangeCharge = 1
        end

        if self.directionChangeUseGroup then
            self.currentDirection = self.activeGearGroupIndex == self.directionChangeGroupIndex and -1 or 1
        end

        if self.gearShiftMode ~= VehicleMotor.SHIFT_MODE_MANUAL_CLUTCH then
            if self.groupType == VehicleMotor.TRANSMISSION_TYPE.DEFAULT then
                self.groupChangeTimer = self.groupChangeTime
                self.gear = 0
                self.minGearRatio = 0
                self.maxGearRatio = 0
            elseif self.groupType == VehicleMotor.TRANSMISSION_TYPE.POWERSHIFT then
                --problem = if a gear change is pending, this call would shift both the group and gear
                --self:applyTargetGear()
                self.groupChangeTimer = 10
            end
        end

        SpecializationUtil.raiseEvent(self.vehicle, "onGearGroupChanged", self.activeGearGroupIndex, self.groupType == VehicleMotor.TRANSMISSION_TYPE.DEFAULT and self.groupChangeTime or 0)
    end
end
VehicleMotor.setGearGroup = Utils.overwrittenFunction(VehicleMotor.setGearGroup, VehicleMotor.mrSetGearGroup)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = shiftGroup is only called by player, not by automatic gear/group shifting. We want to memorize that
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrShiftGroup = function(self, superFunc, up)
    if not self.gearGroupChangedIsLocked then
        if self:getIsGearGroupChangeAllowed() then
            self.mrManualGroupShifterActivated = true
        end
    end
    superFunc(self, up)
end
VehicleMotor.shiftGroup = Utils.overwrittenFunction(VehicleMotor.shiftGroup, VehicleMotor.mrShiftGroup)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = when PTO is active = no turbo ?
-- self.lastMotorRpm = rpm for sound (look at VehicleMotor:update to check where this function is called
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrSetLastRpm = function(self, superFunc, lastRpm)
    local oldMotorRpm = self.lastMotorRpm

    self.lastRealMotorRpm = lastRpm

    --MR : no need for interpolation
    self.lastMotorRpm = self.lastRealMotorRpm

    -- calculate turbo speed scale depending on rpm and motor load
    --local rpmPercentage = (self.lastMotorRpm - math.max(self.lastPtoRpm or self.minRpm, self.minRpm)) / (self.maxRpm - self.minRpm)
    local rpmPercentage = (self.lastMotorRpm - self.minRpm) / (self.maxRpm - self.minRpm)
    local targetTurboRpm = rpmPercentage * self:getSmoothLoadPercentage()
    self.lastTurboScale = self.lastTurboScale * 0.95 + targetTurboRpm * 0.05

    if self.lastAcceleratorPedal == 0 or (self.minGearRatio == 0 and self.autoGearChangeTime > 0) then
        self.blowOffValveState = self.lastTurboScale
    else
        self.blowOffValveState = 0
    end

    self.constantRpmCharge = 1 - math.min(math.abs(self.lastMotorRpm - oldMotorRpm) * 0.15, 1)
end
VehicleMotor.setLastRpm = Utils.overwrittenFunction(VehicleMotor.setLastRpm, VehicleMotor.mrSetLastRpm)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = even on full-powershift and CVT, there can be a clutch pedal
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetManualClutchPedal = function(self, superFunc)
    return self.manualClutchValue
end
VehicleMotor.getManualClutchPedal = Utils.overwrittenFunction(VehicleMotor.getManualClutchPedal, VehicleMotor.mrGetManualClutchPedal)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = describe the torque down to 0rpm => 0 Nm @0 rpm (IRL, would be 0 torque at higher rpm)
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetTorqueAndSpeedValues = function(self, superFunc)
    local rotationSpeeds = {}
    local torques = {}
    local torqueCurve = self:getTorqueCurve()
    if self.gearShiftMode == VehicleMotor.SHIFT_MODE_MANUAL_CLUTCH then
        if self.minRpm>0 and torqueCurve.keyframes[1].time>0 then --protection for genuine vehicles with "minrpm" set to zero but no electric torque curve defined in the xml (example : merlo EWS25)
            table.insert(rotationSpeeds, 0)
            table.insert(torques, 0)
        end
    end
    for _,v in ipairs(torqueCurve.keyframes) do
        table.insert(rotationSpeeds, v.time*math.pi/30)
        table.insert(torques, self:getTorqueCurveValue(v.time))
    end

    return torques, rotationSpeeds
end
VehicleMotor.getTorqueAndSpeedValues = Utils.overwrittenFunction(VehicleMotor.getTorqueAndSpeedValues, VehicleMotor.mrGetTorqueAndSpeedValues)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = impossible to start engine if clutch is not depressed and a gear is engaged (it would wear down or destroy the starter
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetCanMotorRun = function(self, superFunc)
    if self.gearShiftMode == VehicleMotor.SHIFT_MODE_MANUAL_CLUTCH then
        if not self.vehicle:getIsMotorStarted() then
            if self.backwardGears or self.forwardGears then
                if self.manualClutchValue == 0 and self.maxGearRatio ~= 0 then
--                     local factor = 1
--                     local motorRpm = self:getNonClampedMotorRpm()
--                     if motorRpm > 0 then
--                         factor = (self:getClutchRpm() + 50) / motorRpm
--                     end

--                     if factor < 0.2 then
                        return false, VehicleMotor.REASON_CLUTCH_NOT_ENGAGED
--                     end
                end
            end
        end
    end

    return true
end
VehicleMotor.getCanMotorRun = Utils.overwrittenFunction(VehicleMotor.getCanMotorRun, VehicleMotor.mrGetCanMotorRun)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = 20260827 - new function to select the "best" gear while moving. better handle semi-powershift gearboxes
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrFindBestGearCombination = function(self, curGear1, gearbox1, gearbox1active, gearbox1ChangeTime, curGear2, gearbox2, gearbox2active, gearbox2ChangeTime, acceleratorPedal, dt)

    --protection against stupid values
    if curGear1==0 then
        curGear1 = 1
    elseif curGear1>#gearbox1 then
        curGear1 = #gearbox1
    end

    if gearbox2active then
        if curGear2==0 then
            curGear2 = 1
        elseif curGear2>#gearbox2 then
            curGear2 = #gearbox2
        end
    end

    local gearFound = false
    local newGear1 = curGear1
    local newGear2 = curGear2
    local absAccPedal = math.abs(acceleratorPedal)
    self.mrGearboxAvgAbsAccPedal = 0.99*self.mrGearboxAvgAbsAccPedal + 0.01*absAccPedal
    local accPedalIdle = absAccPedal<0.05
    --local rpmMargin = 2*self.gearRatio --the smaller the gear (high gear ratio), the greater the margin since we can loose more rpm at low speed than high speed during shifting time
    local maxRpmNotGoverned = self.maxRpm-self.vehicle.mrGovernorRange
    local maxRpmWhenDownShifting = math.max(self.mrPowerBandMaxRpm, maxRpmNotGoverned) --some engine are "peaky" => the power is available at very high rpm. and so, the mrPowerBandMaxRpm can be greater than the maxRpmNotGoverned (should be rare)
    local curGear1Ratio = gearbox1[curGear1].ratio
    local curGear2Ratio = 1
    if gearbox2active then
        curGear2Ratio = gearbox2[curGear2].ratio
    end

    local curGear1Sign = math.sign(curGear1Ratio)
    local curGear2Sign = math.sign(curGear2Ratio)

    curGear1Ratio = math.abs(curGear1Ratio)
    curGear2Ratio = math.abs(curGear2Ratio)

    local curGlobalRatio = curGear1Ratio * curGear2Ratio
    local keepGear = false
    local ptoMode = false
    local maxRpmNeededForPto = 0

    --adjust with acceleratorPedal value
    --accPedal 0 means we want to decelerate = we want high rpm
    local minRpmWanted = 0
    local maxRpmWanted = 0
    local electronicallyLimited = false

    if accPedalIdle then
        minRpmWanted = 0.5*(self.mrPowerBandMinRpm+self.mrPowerBandMaxRpm) * math.min(math.abs(self.vehicle.lastSpeed)*1000, 1) --20250416 - no need to shift down up to the first gear when decelerating => max minRpmWanted reached at 3.6kph
        maxRpmWanted = maxRpmNotGoverned
    else
        minRpmWanted = self.mrPowerBandMinRpm --MathUtil.lerp(self.minRpm, self.mrPowerBandMinRpm, 0.5+0.5*absAccPedal)
        maxRpmWanted = self.mrPowerBandMaxRpm --

        if absAccPedal>0.25 and absAccPedal<0.7 then --acc between 25% and 70% means the operator want to keep he current gear
            minRpmWanted = MathUtil.lerp(self.minRpm, self.mrPowerBandMinRpm, 0.25+0.5*absAccPedal)
            maxRpmWanted = MathUtil.lerp(0.9*self.mrPowerBandMinRpm, self.mrPowerBandMaxRpm, absAccPedal)
            keepGear = true
        end

    end

    local engineRpm = 10*(self.mrLastMotorObjectRotSpeed + self.mrLastMotorObjectRotSpeedPrev1 + self.mrLastMotorObjectRotSpeedPrev2)/math.pi -- avg engine speed over 3 frames to avoid "funny" value (example : when tractor bouncing on windrows)
    local clutchRpm = 10*(self.mrLastClutchRotSpeed + self.mrLastClutchRotSpeedPrev1 + self.mrLastClutchRotSpeedPrev2)/math.pi -- avg engine speed over 3 frames to avoid "funny" value
    local forceLug = false


    if clutchRpm < 0.9 * engineRpm then --clutch is slipping => shift gear down to give it a hand
        engineRpm = 0.5 * engineRpm + 0.5 * clutchRpm
        forceLug = true
    end

    if engineRpm<self.minRpm and not accPedalIdle then
        forceLug = true
    elseif self.lastMotorExternalTorque>0 then
        ptoMode = true
        local minRpmForPTO, _ = self:getRequiredMotorRpmRange()
        minRpmWanted = 0.9*minRpmForPTO
        maxRpmNeededForPto = minRpmForPTO+100
        maxRpmWanted = maxRpmNotGoverned
        if engineRpm<minRpmWanted then
            forceLug = true --not enough rpm for the pto tool
        elseif clutchRpm<minRpmWanted then
            forceLug = true --not enough rpm for the pto tool
            engineRpm = clutchRpm
        end
    end

    --20250615 check if we are going too fast => shift gear down if possible in such a case to get more engine stopping power
    if (gearbox1active and curGear1>1) or (gearbox2active and curGear2>1) then
        local toolSpdLimit = self:getSpeedLimit() --kph
        if toolSpdLimit<99 then --toolSpdLimit==inf when no tool limit
            if 3600*math.abs(self.vehicle.lastSpeed)>math.max(1+toolSpdLimit, 1.1*toolSpdLimit) then --speedLimit in kph

                if gearbox1active and curGear1>1 and curGear1Sign==math.sign(gearbox1[curGear1-1].ratio) then
                    local newEngineRpmTmp = math.abs(engineRpm * curGear2Ratio * gearbox1[curGear1-1].ratio/curGlobalRatio)
                    if newEngineRpmTmp<1.05*maxRpmWhenDownShifting then
                        gearFound = true
                        newGear1 = curGear1-1
                    end
                elseif gearbox2active and curGear2>1 and curGear2Sign==math.sign(gearbox2[curGear2-1].ratio) then
                    for i=#gearbox1, 1, -1 do
                        if curGear1Sign==math.sign(gearbox1[i].ratio) then
                            local newEngineRpmTmp = math.abs(engineRpm * gearbox1[i].ratio * gearbox2[curGear2-1].ratio/curGlobalRatio)
                            if newEngineRpmTmp<1.05*maxRpmWhenDownShifting then
                                gearFound = true
                                newGear1 = i
                                newGear2 = curGear2-1
                                break
                            end
                        end
                    end
                end

            end
        end
    end


    if not gearFound and not forceLug and engineRpm>=minRpmWanted and engineRpm<=maxRpmWanted then
            --nothing to do, all is good
        if keepGear then
            gearFound = true --everything is good, no need to change gear
        else
            if absAccPedal==1 then
                electronicallyLimited = (1000*math.abs(self.vehicle.lastSpeed))>=self.mrLastMaxSpeedSet
                if electronicallyLimited then
                    gearFound = false --allow searching for a better "fuel efficiency" gear when at the speed limit // this code not useful but allow us to set a breakpoint for debug purpose (we could write : "gearFound = not electronicallyLimited" without if)
                else
                    gearFound = true --everything is good, no need to change gear
                end
            end
        end
    end

    --20250422 - new way of determining if we should shift down or not = check the "motorRotAcceleration" and the totalTime we are below wantedRpm
    --if motorRotAcc is positive and we are not so low in rpm = don't shift down and keep the current gear

    if not gearFound and (forceLug or engineRpm<minRpmWanted) then

        --increment "lug" time
        if accPedalIdle and curGlobalRatio>=self.mrTransmissionLastStartGearboxGlobalRatio then --no need to shift down, the current gear is small enough to take off
            self.mrTransmissionLugTime = 0
        elseif forceLug then
            if self.mrLastMotorObjectRotSpeed>self.mrPeakTorqueRot and self.mrTransmissionLastShiftDirection==1 and (g_time-self.mrLastGearRatioChangeTime)<4000 then
                --wait for the engine to recover if possible
            else
                self.mrTransmissionLugTime = self.mrTransmissionLugTime + 3*dt --forcelug = 3 times faster to shift down
            end
        elseif self.mrLastMotorObjectRotSpeed>self.mrPeakTorqueRot and self.mrTransmissionLastShiftDirection==1 and (g_time-self.mrLastGearRatioChangeTime)<5000 then
            --no increase of the lug time
            self.mrTransmissionLugTime = 0
        elseif not accPedalIdle and self.mrLastMotorObjectRotSpeed<self.mrMinEcoRot and self.mrTransmissionLastShiftDirection==-1 and (g_time-self.mrLastGearRatioChangeTime)<500 then
            self.mrTransmissionLugTime = self.mrTransmissionLugTime + 5*dt --5 times faster to shift down
        elseif self.motorRotAcceleration<10 or (curGlobalRatio<self.mrTransmissionLastStartGearboxGlobalRatio and engineRpm/minRpmWanted<0.75) then --less than 100rpm/s
            self.mrTransmissionLugTime = self.mrTransmissionLugTime + dt
        end

        if self.mrTransmissionLugTime>self.mrTransmissionLugMaxTime then

            --we are running at too low rpm
            --=> shift down
            local maxNewPowerFx = 0
            local expectedNewRpm = 0

            if gearbox1active and curGear1>1 and curGear1Sign==math.sign(gearbox1[curGear1-1].ratio) then
                --check one gear down
                local newEngineRpmTmp = math.abs(engineRpm * curGear2Ratio * gearbox1[curGear1-1].ratio/curGlobalRatio)
                if newEngineRpmTmp>maxRpmWhenDownShifting then
                    --no need to try a lower gear on the slower gearbox
                    maxNewPowerFx = 1
                else
                    maxNewPowerFx = self.torqueCurve:get(engineRpm)*engineRpm --only shift down if we got more power doing so
                    local newPowerFx = self.torqueCurve:get(newEngineRpmTmp)*newEngineRpmTmp
                    if accPedalIdle or newPowerFx>maxNewPowerFx then
                        newGear1 = curGear1-1
                        gearFound = true
                        maxNewPowerFx = newPowerFx
                        expectedNewRpm = newEngineRpmTmp
                    end

                    --check 3 more gear down if necessary
                    for i=2, 4 do
                        if not gearFound then
                            break
                        elseif curGear1>i and curGear1Sign==math.sign(gearbox1[curGear1-i].ratio) then
                            newEngineRpmTmp = math.abs(engineRpm * curGear2Ratio * gearbox1[curGear1-i].ratio/curGlobalRatio)
                            if newEngineRpmTmp>maxRpmWhenDownShifting then
                                --no need to try a lower gear on the slower gearbox
                                maxNewPowerFx = 1
                                break --and no need to check another gear down
                            else
                                newPowerFx = self.torqueCurve:get(newEngineRpmTmp)*newEngineRpmTmp
                                if accPedalIdle or newPowerFx>1.05*maxNewPowerFx then
                                    newGear1 = curGear1-i
                                    gearFound = true
                                    maxNewPowerFx = newPowerFx
                                    expectedNewRpm = newEngineRpmTmp
                                end
                            end
                        end
                    end
                end
            end

            if maxNewPowerFx==0 or (gearFound and not accPedalIdle and expectedNewRpm<self.mrMinEcoRpm) then
                --slow gearbox
                --check one gear down
                if gearbox2active and curGear2>1 and curGear2Sign==math.sign(gearbox2[curGear2-1].ratio) then
                    --check gearbox2
                    local currentPowerFx = self.torqueCurve:get(engineRpm)*engineRpm
                    for i=#gearbox1, 1, -1 do
                        if curGear1Sign==math.sign(gearbox1[i].ratio) then
                            local newEngineRpmTmp = math.abs(engineRpm * gearbox1[i].ratio * gearbox2[curGear2-1].ratio/curGlobalRatio)
                            if newEngineRpmTmp<maxRpmWhenDownShifting then
                                local newPowerFx = self.torqueCurve:get(newEngineRpmTmp)*newEngineRpmTmp
                                if accPedalIdle or newPowerFx>currentPowerFx then --only shift down if we got more power doing so
                                    newGear1 = i
                                    newGear2 = curGear2-1
                                    gearFound = true
                                    expectedNewRpm = newEngineRpmTmp
                                    break
                                end
                            end
                        end
                    end

                    --check 3 more gear down if necessary but without shifting the fast gearbox
                    if gearFound and expectedNewRpm<self.mrMinEcoRpm then
                        for i=2, 4 do
                            if not gearFound then
                                break
                            elseif curGear2>i and curGear2Sign==math.sign(gearbox2[curGear2-i].ratio) then
                                local newEngineRpmTmp = math.abs(engineRpm * gearbox1[newGear1].ratio * gearbox2[curGear2-i].ratio/curGlobalRatio)
                                if newEngineRpmTmp<maxRpmWhenDownShifting then
                                    local newPowerFx = self.torqueCurve:get(newEngineRpmTmp)*newEngineRpmTmp
                                    if accPedalIdle or newPowerFx>1.05*maxNewPowerFx then
                                        newGear2 = curGear2-i
                                        gearFound = true
                                        maxNewPowerFx = newPowerFx
                                    end
                                end
                            end
                        end
                    end

                end
            end

            if gearFound then
                self.mrTransmissionLugTime = 0
            end

        end

    else
        --reset lug time
        self.mrTransmissionLugTime = 0
    end

    --20260908  - check if there is a "moveDown" action running (implement lowering into the ground)
    if not gearFound and self.vehicle.mrPreventAutoShiftTimer~=nil and self.vehicle.mrPreventAutoShiftTimer>0 then
        gearFound = true
    end

    --20261223 - no need to check for a gear up if ptomode is active and engine rpm is below what we want
    if ptoMode and engineRpm<=maxRpmNeededForPto then
        gearFound = true
    end

    if not gearFound and absAccPedal>0.7 and engineRpm>0.5*(minRpmWanted+maxRpmWanted)*(0.5+0.5*absAccPedal)  then --only try changing gear up if acc above 70%
        --check one gear up

        local toolSpdLimit = self:getSpeedLimit() --kph
        local minTotalGearRatioPossible = 0  --we don't want to shift up if we end with a gear too "quick" to keep the speedlimit and the min engine rpm wanted
        if toolSpdLimit>0 and toolSpdLimit<99 then
            minTotalGearRatioPossible = 0.37699*minRpmWanted/toolSpdLimit -- formula = 3.6 * rpm * pi / (30 * kph)
        end

        --special case = very low speed, very high rpm = we check if we can shift up 2 gears without touching the current "group" (example : A1 to C1 for a powerquad transmission. // I1 to I3 for a powersynchron transmission)
        --checking the "slow" gearbox" first in such case
        --ratio 140 means about 2.7kph @1000rpm
        if gearbox1active and gearbox2active and curGear1>1 and curGlobalRatio>140 and curGear2<(#gearbox2-1) and curGear2Sign==math.sign(gearbox2[curGear2+2].ratio) and engineRpm>1.02*maxRpmWhenDownShifting then
            local newGlobalRatio = curGear1Ratio * gearbox2[curGear2+2].ratio
            if newGlobalRatio>=minTotalGearRatioPossible and newGlobalRatio>47 then --47 means about 8kph @1000rpm
                local newEngineRpmTmp = math.abs(engineRpm * newGlobalRatio/curGlobalRatio)
                local currentPowerFx = self.torqueCurve:get(engineRpm)*engineRpm
                local newPowerFx = self.torqueCurve:get(newEngineRpmTmp)*newEngineRpmTmp
                if newPowerFx>=2*currentPowerFx then
                    newGear2 = curGear2+2
                    gearFound = true
                end
            end
        end

        if not gearFound then

            if gearbox1active and curGear1<#gearbox1 and curGear1Sign==math.sign(gearbox1[curGear1+1].ratio) then

                --self.mrTransmissionNeedShiftUpTime = self.mrTransmissionNeedShiftUpTime + dt
                --if self.mrTransmissionNeedShiftUpTime>self.mrTransmissionNeedShiftUpMaxTime then

                    local reserve = 0
                    local realEngineRpm
                    if ptoMode then
                        reserve = 0.05 --in pto mode, we want to be sure we have plenty power to shift up a gear
                        realEngineRpm = engineRpm
                        engineRpm = math.min(engineRpm, self.mrMotorRpmSmoothed) --to check if we can shift up, we rely on the smotth rpm value of the engine
                    end

                    local minPowerFx = 0.5 + 0.08*gearbox1ChangeTime/1000

                    local newGlobalRatio
                    local newEngineRpmTmp
                    local currentLoadFx = 1
                    if self.mrGearboxAvgAbsAccPedal<0.9 or electronicallyLimited then
                        currentLoadFx = self.smoothedLoadPercentage
                    end
                    local currentPowerFx = self.torqueCurve:get(engineRpm)*engineRpm
                    local newPowerFx
                    local bestScore = 0

                    for i=curGear1+1, #gearbox1 do
                        if curGear1Sign ~= math.sign(gearbox1[i].ratio) then
                            break
                        else
                            newGlobalRatio = curGear2Ratio * gearbox1[i].ratio
                            if newGlobalRatio<minTotalGearRatioPossible then
                                break
                            else
                                newEngineRpmTmp = math.abs(engineRpm * newGlobalRatio/curGlobalRatio)

                                if not ptoMode or newEngineRpmTmp>=minRpmWanted or (realEngineRpm>maxRpmWhenDownShifting and newEngineRpmTmp>=self.mrPowerBandMinRpm) then
                                    newPowerFx = self.torqueCurve:get(newEngineRpmTmp)*newEngineRpmTmp
                                    local score

                                    if newPowerFx>=(minPowerFx+reserve+0.5*currentLoadFx)*currentPowerFx then --powershift logic = shift up as soon as we get more power

                                        --we don't want too "harsh" shift up
                                        --Example : challenger MT665 going from 10 to 15th gear
                                        --But we want to be able to skip several gears is needed => example : MF 5700S dyna6, starting in 1A and then shiftup all the way to 1F
                                        --Solution = limit the difference in "kph" between the current gear and the target gear
                                        --speed(m/s) = engine rot (rad/s) / ratio
                                        --speed1 - speed2 = engine rot * (1/ratio1 - 1/ratio2)
                                        --diffSpeed = maxEngineRpmNotGoverned * (1/ratio1 - 1/ratio2)

                                        --only work when we check higher gears - skip the first one that is correct (we don't want to remain in a gear because of the "diffSpeed" check)
                                        if bestScore~=0 and i>(curGear1+2) then --allow to skip 2 gears before checking the "diffspeed"
                                            local diffSpeed = maxRpmNotGoverned * 0.10472 * (1/newGlobalRatio - 1/curGlobalRatio) --pi / 30 = 0.10472
                                            if diffSpeed>2 then --2m/s = 7.2kph
                                                break
                                            end
                                        end

                                        if newEngineRpmTmp>=self.mrPowerBandMinRpm then
                                            score = 100 + i --10 + gearNumber => we want the highest gear possible to avoid shift up each gear if not required
                                        elseif newEngineRpmTmp>=self.mrMinEcoRpm then
                                            --in case we don't find a "maxPowerBand" gear, we can use an "ecoRpm" gear
                                            if newPowerFx>=2*currentPowerFx then
                                                score = 100 + i
                                            else
                                                score = 10 + i
                                            end
                                        elseif newPowerFx>7*currentPowerFx then
                                            score = 100 + i
                                        else
                                            score = i --in case no "maxPowerBand" gear is found, no "ecoRpm" gear is found, we can take any gear, provided the new powerFx is greater than the current one
                                        end
                                        if score>=bestScore then
                                            bestScore = score
                                            newGear1 = i
                                            --selectedNewEngineRpm = newEngineRpmTmp
                                        elseif bestScore~=0 then --we got a worse score than the previous one (score<bestScore and bestScore not 0) = no need to proceed further
                                            break
                                        end
                                    end
                                end
                            end
                        end
                    end --end for

                    --20250422 - check if we are under wantedRpmMin
                    --if selectedNewEngineRpm<minRpmWanted then
                        --timer to allow the engine to rev up (it should since we give it more power)
                        --self.mrTransmissionLastShiftDirection = 1
                        --self.mrTransmissionLastShiftDirectionTimer = self.mrTransmissionLastShiftDirectionTime
                    --end

                --end

            elseif gearbox2active and curGear2<#gearbox2 and curGear2Sign==math.sign(gearbox2[curGear2+1].ratio) then
                --gearbox2 is the "slower" gearbox => shift up logic here


                local reserve = 0
                if ptoMode then
                    reserve = 0.05 + 0.05*gearbox2ChangeTime/1000 --in pto mode, we want to be sure we have plenty power to shift up a gear
                    engineRpm = math.min(engineRpm, self.mrMotorRpmSmoothed) --to check if we can shift up, we rely on the smotth rpm value of the engine
                end

                local minPowerFx = 0.5 + 0.08*gearbox2ChangeTime/1000

                --only shift gear up when we get more power
                local currentLoadFx = 1
                if self.mrGearboxAvgAbsAccPedal<0.9 or electronicallyLimited then
                    currentLoadFx = self.smoothedLoadPercentage
                end
                local currentPowerFx = self.torqueCurve:get(engineRpm)*engineRpm
                local newPowerFx = 0
                local bestScore = 0




                for i=curGear1, 1, -1 do
                    if curGear1Sign~=math.sign(gearbox1[i].ratio) then
                        break
                    else
                        local newGlobalRatio = gearbox1[i].ratio * gearbox2[curGear2+1].ratio
                        if newGlobalRatio>=minTotalGearRatioPossible then
                            local newEngineRpmTmp = math.abs(engineRpm * newGlobalRatio/curGlobalRatio)
                            if newEngineRpmTmp>=maxRpmWhenDownShifting then
                                break --no need to check another gear down
                            else
                                newPowerFx = self.torqueCurve:get(0.9*newEngineRpmTmp)*0.9*newEngineRpmTmp --0.9 factor because this is the slow gearbox => we loose speed while shifting gear, the "landing" rpm will be lower than expected
                                if not ptoMode or newEngineRpmTmp>=minRpmWanted or (newEngineRpmTmp>self.mrPeakTorqueRpm and newPowerFx>2*currentPowerFx) then

                                    local score

                                    if newPowerFx>=(minPowerFx+reserve+0.5*currentLoadFx)*currentPowerFx then
                                        if newEngineRpmTmp>=self.mrPowerBandMinRpm then
                                            score = 100 + i --10 + gearNumber => we want the highest gear possible to avoid shift up each gear if not required
                                        elseif newEngineRpmTmp>=self.mrMinEcoRpm then
                                            --in case we don't find a "maxPowerBand" gear, we can use an "ecoRpm" gear
                                            if newPowerFx>=2*currentPowerFx then
                                                score = 100 + i
                                            else
                                                score = 10 + i
                                            end
                                        else
                                            --in case no "maxPowerBand" gear is found, no "ecoRpm" gear is found, we can take any gear, provided the new powerFx is greater than the current one
                                            local powerRatio = newPowerFx/math.max(1, currentPowerFx)
                                            if powerRatio>5 then
                                                score = i
                                            else
                                                score = powerRatio
                                            end
                                        end
                                        if score>=bestScore then
                                            bestScore = score
                                            newGear1 = i
                                            newGear2 = curGear2+1
                                        elseif bestScore~=0 then --we got a worse score than the previous one (score<bestScore and bestScore not 0) = no need to proceed further
                                            break
                                        end
                                    end
                                end
                            end
                        end
                    end
                end --end for



            end --end gearbox2active

        end

    else
        --self.mrTransmissionNeedShiftUpTime = 0
    end

    return newGear1, newGear2

end