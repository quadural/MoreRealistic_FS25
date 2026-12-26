WheelPhysics.mrNew = function(wheel, superFunc)

    local self = superFunc(wheel)

    self.mrTireGroundRollingResistanceCoeff = 0.01
    self.mrLastTireLoad = 0
    self.mrLastTireLoadS = 0
    self.mrLastTireLoadS2 = 0
    self.mrLastWheelSpeed = 0
    self.mrLastWheelSpeedS = 0
    self.mrLastLongSlip = 0
    self.mrLastLongSlipS = 0
    self.mrLastLatSlip = 0
    self.mrDynamicFrictionScale = 1
    self.mrDynamicFrictionScaleS = 1
    self.mrLastBrakeForce = 0
    self.mrIsDriven = false
    self.mrABS = false
    self.mrTotalWidth = 0
    self.mrFrictionNeedUpdate = true
    self.mrLastCrr = 0
    self.mrLastPressureFx = 0
    --self.mrLastContactNormalRatio = 1
    self.mrScaleRR = 1
    self.mrTrackFx = 1
    self.mrNoGroundDisplacementWhenLowered = false --should be set to true for implement's wheels that are touching the ground in working position and are part of the workarea of the implement (example : vaderstad nz extreme 1425)
    self.mrLastEngineBrakeForce = 0

    self.mrAdvancedSpringLastAvgLoad = 0
    self.mrAdvancedSpringCurveFx = 0.5
    self.mrAdvancedSpringExpectedLoad = 0

    self.mrSpecialCoeff = 1 --for Brexius function
    self.mrLastDamping = 0

    return self

end
WheelPhysics.new = Utils.overwrittenFunction(WheelPhysics.new, WheelPhysics.mrNew)

WheelPhysics.mrRegisterXMLPaths = function(schema, superFunc, key)
    superFunc(schema, key)
    --add mrABS param
    schema:register(XMLValueType.BOOL, key .. ".physics#mrABS", "Prevent locking of the wheel during braking", false)
    schema:register(XMLValueType.BOOL, key .. ".physics#mrKeepMass", "Prevent replacing xml mass with mr autocompute wheel mass", false)
    schema:register(XMLValueType.FLOAT, key .. ".physics#mrFrictionScale", "Allow to set a given friction scale")
    schema:register(XMLValueType.FLOAT, key .. ".physics#mrForcePointRatio", "Allow to set a given force point ratio")
    schema:register(XMLValueType.FLOAT, key .. ".physics#mrForcePointPositionX", "Allow to force the x position of the forcepoint of the wheelshape")
    schema:register(XMLValueType.FLOAT, key .. ".physics#mrScaleRR", "Allow to apply a scale factor to the rolling resistance of this wheel", 1)
    schema:register(XMLValueType.FLOAT, key .. ".physics#mrTrackFx", "Allow to specify a factor for the track surface area. Can also be used to cheat a wheel")
    schema:register(XMLValueType.BOOL, key .. ".physics#mrNoGroundDisplacementWhenLowered", "should be set to true for implement's wheels that are touching the ground in working position and are part of the workarea of the implement (example : vaderstad nz extreme 1425)")

    schema:register(XMLValueType.FLOAT, key .. ".physics#mrAdvancedSpringExpectedLoad", "load at which we apply the spring value of the xml. Value in tons")
    schema:register(XMLValueType.FLOAT, key .. ".physics#mrAdvancedSpringCurveFx", "pow function factor, when modifying spring according to current load vs expected load")

end
WheelPhysics.registerXMLPaths = Utils.overwrittenFunction(WheelPhysics.registerXMLPaths, WheelPhysics.mrRegisterXMLPaths)


WheelPhysics.mrLoadFromXML = function(self, superFunc, xmlObject)

    --MR : wheels masses are a little bit "off" from Giants.
    --Example : 650/85R38, tyre + rim = 320kg + 180kg = about 530kg IRL (we can verify that by looking at https://shop.deere.com/ , or reading nebraska test reports
    --but base game mass of the whole wheel = 398kg
    --Some wheels are right though : for example, the "narrow" 480/80R50 wheels are set to 409kilos in the game (about 420kilos IRL)
    -- other data sources = https://www.allpneus.com/
    -- Problem = wheels masses are something very important in a tractor simulator, and so, we are trying to get some closer to IRL figures here
    if superFunc(self, xmlObject) then

        --override default "0.3" forcepointratio
--         if self.vehicle.mrIsMrVehicle and self.forcePointRatio>=0.2999 and self.forcePointRatio<=0.3001 then
--             self.forcePointRatio=0.5 --default MR forcePointValue (far from being realistic, we don't want to penalize too much casual players)
--         end


        self.mrForcePointRatio = xmlObject:getValue(".physics#mrForcePointRatio")
        if self.mrForcePointRatio~=nil then
            self.forcePointRatio = self.mrForcePointRatio
        elseif self.vehicle.mrIsMrVehicle and self.radius>=0.2  then
            --we want the force point about 10cm above the ground
            self.forcePointRatio = (self.radius-0.1)/self.radius
        end

        self.mrTotalWidth = self.width

        --add some randomness to the damping value
        self.rotationDamping = (0.5+math.random())*self.rotationDamping --50% to 150% base value
        self.mrRotationDamping = self.rotationDamping
        --load mrABS
        self.mrABS = xmlObject:getValue(".physics#mrABS", false)

        self.mrFrictionScale = xmlObject:getValue(".physics#mrFrictionScale")
        self.mrForcePointPositionX = xmlObject:getValue(".physics#mrForcePointPositionX")

        self.mrScaleRR = xmlObject:getValue(".physics#mrScaleRR") or 1

        --check if we override base game mass by self-computed MR mass
        local keepMass = xmlObject:getValue(".physics#mrKeepMass", false)
        if not keepMass then
            --check if we can get a "better" wheel mass
            local rimDimension = xmlObject:getValue(".outerRim#widthAndDiam", nil, true)
            if rimDimension~=nil then
                local category = nil
                if xmlObject.externalXMLFile~=nil then
                    category = xmlObject.externalXMLFile:getValue("wheel.metadata#category", nil, true)
                end
                local rimRadius = 0.5*MathUtil.inchToM(rimDimension[2])
                local newMass = WheelsUtil.mrGetMassFromDimension(self.width, self.radius, rimRadius, category)
                if newMass>0 then
                    self.mass = newMass
                    self.baseMass = self.mass
                end
            end
        end

        self.mrTrackFx = xmlObject:getValue(".physics#mrTrackFx")

        if self.mrTrackFx==nil then
            if self.tireType==WheelsUtil.getTireType("crawler") then
                self.mrTrackFx = 3 --default value for tracks
            else
                self.mrTrackFx = 1 --default value for wheel
            end
        end

        self.mrNoGroundDisplacementWhenLowered = xmlObject:getValue(".physics#mrNoGroundDisplacementWhenLowered", false)

        self.mrAdvancedSpringExpectedLoad = 9.81*(xmlObject:getValue(".physics#mrAdvancedSpringExpectedLoad") or 0) --tons in xml to KN in lua
        self.mrAdvancedSpringCurveFx = xmlObject:getValue(".physics#mrAdvancedSpringCurveFx") or 0.5

        return true
    end
    return false
end
WheelPhysics.loadFromXML = Utils.overwrittenFunction(WheelPhysics.loadFromXML, WheelPhysics.mrLoadFromXML)

WheelPhysics.mrLoadAdditionalWheel = function(self, superFunc, xmlObject)
    superFunc(self, xmlObject)
    local xmlMass = xmlObject:getValue(".physics#mass", 0)
    local rimDimension = xmlObject:getValue(".outerRim#widthAndDiam", nil, true)
    local width = xmlObject:getValue(".physics#width", 0)
    local wheelRadius = xmlObject:getValue(".physics#radius", 0)

    if xmlMass>0 and rimDimension~=nil then
        --compute total wheel mass from tire and rim dimension
        local rimRadius = 0.5*MathUtil.inchToM(rimDimension[2])
        local category = nil
        if xmlObject.externalXMLFile~=nil then
            category = xmlObject.externalXMLFile:getValue("wheel.metadata#category", nil, true)
        end
        local newMass = WheelsUtil.mrGetMassFromDimension(width, wheelRadius, rimRadius, category)
        if newMass>0 then
            --1.33 factor because there is some addtionnal parts to attach dual/triple wheels to inner wheels (the rim can be different too)
            self.mass = self.mass - xmlMass + 1.33*newMass
        end
    end

    self.mrTotalWidth = self.mrTotalWidth + width

end
WheelPhysics.loadAdditionalWheel = Utils.overwrittenFunction(WheelPhysics.loadAdditionalWheel, WheelPhysics.mrLoadAdditionalWheel)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- update dynamic friction
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrPostUpdate = function(self, dt)
    WheelPhysics.mrUpdateDynamicFriction(self, dt)
end
WheelPhysics.postUpdate = Utils.prependedFunction(WheelPhysics.postUpdate, WheelPhysics.mrPostUpdate)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- update tire special coeff for Brixius function
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrPostLoad = function(self)
    self.mrSpecialCoeff = RealisticUtilsRR.mrGetTireSpecialCoeff(self.mrTotalWidth, self.radius, self.wheel, self.mrTrackFx)
end
WheelPhysics.postLoad = Utils.appendedFunction(WheelPhysics.postLoad, WheelPhysics.mrPostLoad)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- make use of mrDynamicFrictionScale instead of frictionScale
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrUpdateTireFriction = function(self, superFunc)
    if self.vehicle.isServer and self.vehicle.isAddedToPhysics then
        self.frictionScale = self.mrDynamicFrictionScale --update for debug display only
        self.mrLastFrictionApplied = self.tireGroundFrictionCoeff*self.mrDynamicFrictionScale
        setWheelShapeTireFriction(self.wheel.node, self.wheelShape, self.maxLongStiffness, self.maxLatStiffness, self.maxLatStiffnessLoad, self.tireGroundFrictionCoeff*self.mrDynamicFrictionScale)
        self.isFrictionDirty = false
    end
end
WheelPhysics.updateTireFriction = Utils.overwrittenFunction(WheelPhysics.updateTireFriction, WheelPhysics.mrUpdateTireFriction)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- 20250525 - rely on tyre spec and current load now
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrUpdateDynamicFriction = function(self, dt)

    if self.mrFrictionScale~=nil then
        self.mrDynamicFrictionScale = self.mrFrictionScale
        return
    end

    if self.mrIsDriven then
        if self.mrLastBrakeForce>0 then
            if self.mrDynamicFrictionScale~=1.2 then
                self.mrDynamicFrictionScale = 1.2
                self.isFrictionDirty = true
            end
        else

            local newDynamicFrictionScale = 1
            local maxScale = 10 --no limit
            local absSlip = math.abs(self.vehicle.spec_wheels.mrAvgDrivenWheelsSlip)--math.abs(self.mrLastLongSlipS)

            if self.hasSnowContact then
                newDynamicFrictionScale = 1
            elseif self.mrLastGroundType==WheelsUtil.GROUND_ROAD then
                if absSlip>=0.3 then
                    newDynamicFrictionScale = 0.9
                else
                    newDynamicFrictionScale = 2.1-4*absSlip
                end
            elseif self.mrLastGroundType==WheelsUtil.GROUND_HARD_TERRAIN then
                maxScale = WheelPhysics.mrGetMaxDynamicScale(self, 1.5)
                if absSlip>=0.3 then
                    newDynamicFrictionScale = 0.9
                else
                    newDynamicFrictionScale = 1.755-2.85*absSlip
                end
            elseif self.mrLastGroundType==WheelsUtil.GROUND_SOFT_TERRAIN then
                maxScale = WheelPhysics.mrGetMaxDynamicScale(self, 1.2)
                if absSlip>=0.5 then
                    newDynamicFrictionScale = 1
                else
                    newDynamicFrictionScale = 1.6-1.2*absSlip
                end
            elseif self.mrLastGroundType==WheelsUtil.GROUND_FIELD then
                if self.mrLastGroundSubType==1 then --firmer ground field (eg: harvest state)
                    maxScale = WheelPhysics.mrGetMaxDynamicScale(self, 0.9)
                    if absSlip>=0.5 then
                        newDynamicFrictionScale = 1
                    else
                        newDynamicFrictionScale = 1.4-0.8*absSlip
                    end
                else --"soft" field
                    maxScale = WheelPhysics.mrGetMaxDynamicScale(self, 0.8)
                    if absSlip>=0.5 then
                        newDynamicFrictionScale = 1
                    else
                        newDynamicFrictionScale = 1.1-0.2*absSlip
                    end
                end
            end


            newDynamicFrictionScale = math.min(newDynamicFrictionScale, maxScale)


            --20250515 - add some more friction when wheels are rotated
            newDynamicFrictionScale = newDynamicFrictionScale * (1+0.3*math.abs(self.steeringAngle))

            --20250701 - add contact normal ratio
            --newDynamicFrictionScale = math.max(self.mrLastContactNormalRatio*newDynamicFrictionScale, minFx)

            self.mrDynamicFrictionScaleS = 0.9*self.mrDynamicFrictionScaleS + 0.1*newDynamicFrictionScale

            if math.abs(self.mrDynamicFrictionScaleS-self.mrDynamicFrictionScale)>0.02 then
                self.mrDynamicFrictionScale = self.mrDynamicFrictionScaleS
                self.isFrictionDirty = true
            end

        end

    else
        --not mrIsDriven
        local wantedFriction = 1.2 * math.clamp(self.vehicle.lastSpeed*67, 1, 1.5) --total factor = x1.8 @80kph

        --20260313 - add more friction for woodcrusher wheels when at work
        if self.vehicle.spec_woodCrusher~=nil then
            if self.vehicle:getIsTurnedOn() then
                wantedFriction = 3*wantedFriction
            end
        end

        if math.abs(self.mrDynamicFrictionScale-wantedFriction)>0.1 then
            self.isFrictionDirty = true
            self.mrDynamicFrictionScale = wantedFriction
        end
    end

end

WheelPhysics.mrGetMaxDynamicScale = function(self, minScale)
    --limit "dynamic help" for narrow tires
    --we don't want player to keep narrow tire for every task
    local maxDynamicScale = 100*self.mrTotalWidth*self.radius*self.mrTrackFx/math.max(0.1, self.mrLastTireLoadS)
    maxDynamicScale = math.max(minScale, maxDynamicScale)
    return maxDynamicScale
end




WheelPhysics.mrUpdatePhysics = function(self, superFunc, brakeForce, torque)
    if self.vehicle.isServer and self.vehicle.isAddedToPhysics then

        local damping = 0.03 * self.mass
        local bForce = 0
        local rrForce = 0
        local engineBrakeForce = 0
        if not self.wheelShapeCreated then
            bForce = brakeForce
        else
            local tireLoad = getWheelShapeContactForce(self.wheel.node, self.wheelShape)
            local wheelSpeed = 0

            if tireLoad==nil then
                tireLoad = 0
            end

            if self.hasGroundContact then

                --update wheel speed (m/s)
                wheelSpeed = getWheelShapeAxleSpeed(self.wheel.node, self.wheelShape) * self.radius
                wheelSpeed = wheelSpeed or 0 --m/s

                if self.mrIsDriven then
                    --update wheel slip
                    self.mrLastLongSlip, self.mrLastLatSlip = getWheelShapeSlip(self.wheel.node, self.wheelShape)
                    self.mrLastLongSlipS = self.mrLastLongSlipS * 0.9 + self.mrLastLongSlip * 0.1
                    damping = self.mass * (0.03 + 0.07*math.clamp(self.mrLastLongSlipS-0.1, 0, 1)) --more damping when slipping

                    --20250609 - trying to help the differential system to stabilize
                    -- when it goes crazy, we lose a lot of power (Eg : frame1 => wheel left = 50rpm and wheel right = 10rpm // frame2 => wheel left = 10rpm and wheel right = 50rpm // etc, etc,etc)
                    -- best example I could see = MT655 going at 7-8kph with lemken smaragdt (shallow mode) instead of 10-12kph (for no reason, wetness was 0, and 95% of the field was done at the right speed)
                    if wheelSpeed>1 and wheelSpeed>1.5*self.vehicle.spec_wheels.mrAvgDrivenWheelsSpeed then
                        damping = damping * 2
                    end

                    --20250701 - adding getWheelShapeContactNormal to help get better result for dynamicFrictionScale
--                     local _,ny,_ = getWheelShapeContactNormal(self.wheel.node, self.wheelShape)
--                     if ny~=nil then
--                         self.mrLastContactNormalRatio = ny
--                     else
--                         self.mrLastContactNormalRatio = 1
--                     end
                end
                rrForce = RealisticUtilsRR.mrGetRollingResistance(self, wheelSpeed, tireLoad, self.mrTireGroundRollingResistanceCoeff) --20250725 - do not take into account wheelshape weight for rolling resistance
                --tireLoad = tireLoad + wheelWeight

                local absWheelSpd = math.abs(wheelSpeed)
                if not self.mrIsDriven and absWheelSpd<0.5 then
                    --20260403 - see end of "mrGetRollingResistance" function
                    damping = (10-18*absWheelSpd)*damping
                elseif self.mrIsDriven and self.vehicle.spec_motorized.mrLastNeutralActive then
                    --transmission losses
                    --no reduce damping
                elseif self.vehicle.lastSpeedReal>0.006 then --6m/s = 21.6kph
                    damping = 0
                elseif self.vehicle.lastSpeedReal>0.002 then --2m/s = 7.2kph
                    damping = damping * math.max(0, 1.5-250*self.vehicle.lastSpeedReal) --0.25*1000 = 250
                end

            else
                --no ground contact = "random" damping (see loadFromXML)
                damping = self.mrRotationDamping
                if self.mrIsDriven then
                    damping = 3*damping --more damping since there is transmission losses
                end
            end
            self.mrLastTireLoad = tireLoad --KN
            self.mrLastTireLoadS = 0.99*self.mrLastTireLoadS + 0.01*tireLoad
            if self.mrLastTireLoadS2==0 then
                self.mrLastTireLoadS2 = tireLoad
            else
                self.mrLastTireLoadS2 = 0.999*self.mrLastTireLoadS2 + 0.001*tireLoad
            end
            self.mrLastWheelSpeedS = 0.9*self.mrLastWheelSpeedS + 0.1*wheelSpeed
            self.mrLastWheelSpeed = wheelSpeed

            bForce = brakeForce * self.brakeFactor

            if bForce==0 then
                --attachable not attached = apply some brake force even if the brakeFactor is 0
                if self.vehicle.spec_attachable~=nil and self.vehicle.spec_attachable.detachingInProgress then
                    if self.wheel.wheelChocks and #self.wheel.wheelChocks>0 then
                        bForce = self.mrLastTireLoad
                    else
                        bForce = 0.1 * self.mrLastTireLoad
                    end
                end
            end

            if self.mrIsDriven and self.vehicle.spec_motorized.mrEngineBrakingPowerToApply>0 then
                if self.mrLastTireLoad>0 and self.vehicle.spec_wheels.mrTotalWeightOnDrivenWheels>0 then
                    --force * speed = power => force = power / speed
                    local engineBrake = self.vehicle.spec_motorized.mrEngineBrakingPowerToApply*self.mrLastTireLoad/self.vehicle.spec_wheels.mrTotalWeightOnDrivenWheels
                    --max engine brake "power" down to 1.8kph
                    engineBrakeForce = engineBrake/math.max(0.5, math.abs(wheelSpeed))
                    if engineBrakeForce>self.mrLastEngineBrakeForce then
                        --do not give the full engine brake force to the wheel right away = there is a "response time" from the engine. Far smoother gameplay experience when "playing" with the power shuttle quickly
                        local fx = 0.01 + 0.01*math.min(math.abs(wheelSpeed),10)
                        engineBrakeForce = (1-fx)*self.mrLastEngineBrakeForce + fx*engineBrakeForce
                    end
                end
            end

        end

        self.mrLastEngineBrakeForce = engineBrakeForce
        self.mrLastBrakeForce = bForce

        --20261114 - 20% more brake force at still
        if bForce>0 and self.mrLastWheelSpeed<0.2 and self.vehicle.lastSpeedReal<0.002 then --0.2m/s = 0.72kph
            bForce = bForce * 1.2
        end

        local totalForce = rrForce+bForce+engineBrakeForce

        --limit brakeforce to normal force * friction to avoid blocking wheel => ALB (auto load balance / anti lock brake regulator)
        if self.wheelShapeCreated and (self.mrIsDriven or self.mrABS) and self.mrLastWheelSpeed>0.5 then --20261114 - full brake power at very low speed
            if totalForce>self.restLoad then --minimum force = restLoad (10% of restLoad weight since normal (vertical) force = 9.81*restload)
                totalForce = math.min(totalForce, self.mrLastTireLoad*self.tireGroundFrictionCoeff)
                totalForce = math.max(totalForce, self.restLoad)
            end
        end

        self.mrLastDamping = damping

        --brakeForce to force = value * radius (in fact, brakeForce param of this function = brake torque => force * radius = torque)
        setWheelShapeProps(self.wheel.node, self.wheelShape, 0, totalForce*self.radius, self.steeringAngle, damping)

        --brakeForce = 0
        setWheelShapeAutoHoldBrakeForce(self.wheel.node, self.wheelShape, math.max(bForce, 1) * self.autoHoldBrakeFactor) --what for ?

    end
end
WheelPhysics.updatePhysics = Utils.overwrittenFunction(WheelPhysics.updatePhysics, WheelPhysics.mrUpdatePhysics)



WheelPhysics.mrUpdateFriction = function(self, superFunc, dt, groundWetness)

    local lastSpeed = self.vehicle:getLastSpeed() --kph
    if lastSpeed>0.2 or self.mrLastWheelSpeedS>0.1 then
        self.mrFrictionNeedUpdate = true
    end

    if self.mrFrictionNeedUpdate then

        local isOnField = self.densityType ~= FieldGroundType.NONE
        local isRoad = self.contact ~= WheelContactType.GROUND and self.contact ~= WheelContactType.GROUND_HEIGHT
        local groundType, groundSubType = WheelsUtil.mrGetGroundType(isOnField, isRoad, self.groundDepth, self.densityType, self.lastTerrainAttribute)

        local snowScale = 0
        if self.hasSnowContact then
            groundWetness = 0
            snowScale = 1
        else
            groundWetness = Weather.mrGetGroundWetness(groundType)
        end

        local coeff = WheelsUtil.getTireFriction(self.tireType, groundType, groundWetness, snowScale)

        self.mrLastGroundSubType = groundSubType
        self.mrLastGroundType = groundType
        self.mrLastFrictionCoeff = coeff

        self.mrFrictionNeedUpdate = false

        if coeff ~= self.tireGroundFrictionCoeff then
            self.tireGroundFrictionCoeff = coeff
            self.isFrictionDirty = true
            --MR : update rolling resistance coeff too
            self.mrTireGroundRollingResistanceCoeff = WheelsUtil.mrGetTireRollingResistance(self.tireType, groundType, groundWetness, snowScale)
        end

    end

end
WheelPhysics.updateFriction = Utils.overwrittenFunction(WheelPhysics.updateFriction, WheelPhysics.mrUpdateFriction)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- 20250725 : wheelshape mass is not taken into account for physics.
-- Example : tractor with frontloader and masses in the rear wheels are tipping the same as the version without masses in the wheels
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrUpdateBase = function(self, superFunc)
    if self.vehicle.isServer and self.vehicle.isAddedToPhysics then
        local positionX, positionY, positionZ = self.positionX-self.directionX*self.deltaY, self.positionY-self.directionY*self.deltaY, self.positionZ-self.directionZ*self.deltaY

        --#debug if VehicleDebug.state == VehicleDebug.DEBUG_ATTRIBUTES then
        --#debug     local x1, y1, z1 = localToWorld(self.wheel.node, self.positionX, self.positionY, self.positionZ)
        --#debug     local x2, y2, z2 = localToWorld(self.wheel.node, positionX, positionY, positionZ)
        --#debug     drawDebugLine(x1, y1, z1, 1, 0, 0, x2, y2, z2, 0, 1, 0, false)
        --#debug end

        if self.wheelShape == 0 then
            self.wheelShapeCreationFrameIndex = g_updateLoopIndex
            self.wheelShapeCreated = false
        end

        local spring = self.spring * self.springMultiplier
        local damperCompressionLowSpeed = self.damperCompressionLowSpeed * self.dampingMultiplier
        local damperCompressionHighSpeed = self.damperCompressionHighSpeed * self.dampingMultiplier
        local damperRelaxationLowSpeed = self.damperRelaxationLowSpeed * self.dampingMultiplier
        local damperRelaxationHighSpeed = self.damperRelaxationHighSpeed * self.dampingMultiplier

        local collisionGroup = WheelPhysics.COLLISION_GROUP
        local collisionMask = self.collisionMask or WheelPhysics.COLLISION_MASK

        ----------------------------------------------------------------------------------------------------
        -- MR MODIFICATION ---------------------------------------------------------------------------------
        ----------------------------------------------------------------------------------------------------

        --MR : greater wheel mass to simulate inertia
        local mass = 2*self.wheel:getMass()

        --20260307 - additionnal "mass inertia" for crawler (IRL = crawler is a whole but in the game, it is represented by 2 or 3 wheelshape
        --if self.tireType==WheelsUtil.getTireType("crawler") then
        --   mass = 2 * mass
        ---end

        self.mrRotationDamping = 2*self.rotationDamping

        self.wheelShape = createWheelShape(self.wheel.node, positionX, positionY, positionZ, self.radius, self.suspTravel, spring, damperCompressionLowSpeed, damperCompressionHighSpeed, self.damperCompressionLowSpeedThreshold, damperRelaxationLowSpeed, damperRelaxationHighSpeed, self.damperRelaxationLowSpeedThreshold, mass, collisionGroup, collisionMask, self.wheelShape)

        -- 20250825 : better wheelshape forcePoint (x direction, especially visible while cornering with duals)
        local posX = self.positionX
        if self.mrForcePointPositionX~=nil then
            posX = self.mrForcePointPositionX
        else
            if self.positionX>0.1 then
                posX = posX + 0.5*self.wheelShapeWidth --right wheel ?
            elseif self.positionX<-0.1 then
                posX = posX - 0.5*self.wheelShapeWidth --left wheel ?
            end
        end

        local forcePointY = positionY - self.radius * self.forcePointRatio
        local steeringX, steeringY, steeringZ = localToLocal(getParent(self.wheel.repr), self.wheel.node, self.wheel.startPositionX, self.wheel.startPositionY+self.deltaY, self.wheel.startPositionZ)
        setWheelShapeForcePoint(self.wheel.node, self.wheelShape, posX, forcePointY, positionZ)


        ----------------------------------------------------------------------------------------------------
        -- END MR MODIFICATION -----------------------------------------------------------------------------
        ----------------------------------------------------------------------------------------------------

        setWheelShapeSteeringCenter(self.wheel.node, self.wheelShape, steeringX, steeringY, steeringZ)

        local direction = self.torqueDirection
        setWheelShapeDirection(self.wheel.node, self.wheelShape, self.directionX, self.directionY, self.directionZ, self.axleX * direction, self.axleY * direction, self.axleZ * direction)
        setWheelShapeWidth(self.wheel.node, self.wheelShape, self.wheelShapeWidth, self.wheelShapeWidthOffset)

        setWheelShapeTerrainDisplacement(self.wheel.node, self.wheelShape, self.displacementAllowed and self.displacementScale or 0)

        self.isPositionDirty = false
    end
end
WheelPhysics.updateBase = Utils.overwrittenFunction(WheelPhysics.updateBase, WheelPhysics.mrUpdateBase)

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- 20250725 : wheelshape mass is not taken into for physics.
-- Example : tractor with frontloader and masses in the rear wheels are tipping the same as the version without masses in the wheels
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrGetTireLoad = function(self, superFunc)
    if self.wheelShapeCreated then
        --local gravity = 9.81

        local tireLoad = getWheelShapeContactForce(self.wheel.node, self.wheelShape)
        if tireLoad ~= nil then
    --         local nx, ny, nz = getWheelShapeContactNormal(self.wheel.node, self.wheelShape)
    --         local dx, dy, dz = localDirectionToWorld(self.wheel.node, self.directionX, self.directionY, self.directionZ)
    --         tireLoad = -tireLoad * MathUtil.dotProduct(dx, dy, dz, nx, ny, nz)

    --         return (tireLoad + math.max(ny * gravity, 0.0) * self.wheel:getMass()) / gravity
            return tireLoad/9.81
        end
    end

    return 0
end
WheelPhysics.getTireLoad = Utils.overwrittenFunction(WheelPhysics.getTireLoad, WheelPhysics.mrGetTireLoad)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- 20260623 - manage advanced spring
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrServerUpdate = function(self, superFunc, dt, currentUpdateIndex, groundWetness)
    superFunc(self, dt, currentUpdateIndex, groundWetness)
    if self.vehicle.isActive then
        if currentUpdateIndex == self.wheel.updateIndex and self.mrAdvancedSpringExpectedLoad>0 then
            WheelPhysics.mrUpdateWheelAdvancedSpring(self)
        end
    end
end
WheelPhysics.serverUpdate = Utils.overwrittenFunction(WheelPhysics.serverUpdate, WheelPhysics.mrServerUpdate)

WheelPhysics.mrUpdateWheelAdvancedSpring = function(self)
    if self.mrLastTireLoadS2>1.1*self.mrAdvancedSpringLastAvgLoad or self.mrLastTireLoadS2<0.9*self.mrAdvancedSpringLastAvgLoad then
        local factorSpring = math.pow(self.mrLastTireLoadS2/self.mrAdvancedSpringExpectedLoad, self.mrAdvancedSpringCurveFx)
        local factorDamper = math.sqrt(factorSpring)
        self:setSuspensionMultipliers(factorSpring, factorDamper)
        self.mrAdvancedSpringLastAvgLoad = self.mrLastTireLoadS2
    end
end