---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- return rolling resistance in KN
-- take into account wetness, tyre width/radius/current load, ground type and sub type
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
WheelPhysics.mrGetRollingResistance1 = function(self, wheelSpeed, tireLoad, rrCoeff)
    -- rolling resistance = coeff * normal force
    -- simplified model for rr

    local startFx = 1

    --take into account wheel "crushed" under load => more rr if the wheel is "deformed"
    --this is especially relevant on soft ground
    local rrFx = 1
    local pressurefx = 1
    if self.mrTotalWidth>0 then
        local groundWetness = g_currentMission.environment.weather:getGroundWetness()
        rrFx, pressurefx = WheelPhysics.mrGetRrFx(self.mrTotalWidth, self.radius*self.mrTrackFx, self.mrLastTireLoadS, self.mrLastGroundType, self.mrLastGroundSubType, groundWetness, self.vehicle.mrGetGeneralPressureForRrFx, self.mrIsDriven)
        rrFx = rrFx * self.mrScaleRR

        --20261117 - trailer wheels sinking at still on wet ground
        if not self.mrIsDriven and groundWetness>0 and math.abs(wheelSpeed)<1 then --1m/s = 3.6kph	
            local fx = 0
            if self.mrLastGroundType==WheelsUtil.GROUND_FIELD then
                fx = 0.2
            elseif self.mrLastGroundType==WheelsUtil.GROUND_SOFT_TERRAIN then
                fx = 0.1
            end
            if fx>0 then
                startFx = 1 + fx * (1-math.abs(wheelSpeed)) * groundWetness * (1 + 0.1*pressurefx)
            end
        end
    end
    rrFx = 0.9*self.mrLastRrFx + 0.1*rrFx --02/04/2026 smooth rrFx
    self.mrLastRrFx = rrFx
    self.mrLastPressureFx = pressurefx
    --depend on surface (soft and field)

    --20250514 - only 10% rr at still to avoid strange behavior when tractor is not heavy enough to pull a trailer on hilly road or muddy field => only for not driven wheels
    --full rr @1.782kph
    --at very low speed, we rely on high wheel damping to simulate rolling resistance

    if not self.mrIsDriven and startFx==1 then
        startFx = math.min(1, 0.1 + 1.8*math.abs(wheelSpeed))
    end

    return startFx * rrFx * tireLoad * rrCoeff
end



--width and radius in meters, load in KN
--return the ground pressure
-- 1 Kn/m2 = 1000 Pa
-- 1 Bar = 100000 Pa
-- => 1 bar = 100 Kn/m2
WheelPhysics.mrGetPressureFx = function(width, radius, load)
    if load>0 then
        local contactPatch = width*radius*0.53
        if contactPatch>0 then
            return 0.01 * load / contactPatch
        end
    end
    return 0
end


WheelPhysics.mrGetSoftTerrainDryFx = function(pressureFx, groundType, groundSubType, isDrivenWheel)
    local fx = 1
    if groundType==WheelsUtil.GROUND_FIELD then
        --loose field ground type
        if groundSubType==0 then
            if pressureFx<=0.6 then
                fx = 0.8
            elseif pressureFx<=1.6 then
                fx = 0.68+pressureFx*0.2 -- fx=1 @1.6 pressure
            else
                fx = 0.6+pressureFx*0.25 -- fx=1.85 @5 pressure
            end
            --20250819 - more rolling resistance on loose field
            fx = fx * 1.25
        else
            --firmer field ground type
            if pressureFx<=1 then
                fx = 0.8
            elseif pressureFx<=2.25 then
                fx = 0.64+pressureFx*0.16 -- fx=1 @2.25 pressure
            else
                fx = 0.55+pressureFx*0.2  -- fx=1.55 @5 pressure
            end
        end
    elseif groundType==WheelsUtil.GROUND_SOFT_TERRAIN then
        if pressureFx<=1.5 then
            fx = 0.8
        elseif pressureFx<=3.1 then
            fx = 0.6125+pressureFx*0.125 -- fx=1 @3.1 pressure
        else
            fx = 0.504+pressureFx*0.16   -- fx=1.304 @5 pressure
        end
    end

    if isDrivenWheel then
        return 0.9 * fx
    else
        return fx
    end
end

WheelPhysics.mrGetSoftTerrainWetFx = function(pressureFx, groundType, groundSubType, isDrivenWheel)
    local fx = 1
    if groundType==WheelsUtil.GROUND_FIELD then
    --loose field ground type
        if groundSubType==0 then
            fx = 0.8+pressureFx*0.25 -- fx=1 @0.8 pressure
            --20250819 - more rolling resistance on loose field
            fx = fx * 1.25
        else
            --firmer field ground type
            fx = 0.8+pressureFx*0.2 -- fx=1 @1 pressure
        end
    elseif groundType==WheelsUtil.GROUND_SOFT_TERRAIN then
        fx = 0.8+pressureFx*0.13   -- fx=1 @1.54 pressure
    end
    if isDrivenWheel then
        return 0.75 * fx
    else
        return fx
    end
end


WheelPhysics.mrGetRrFx = function(width, radius, tireLoad, groundType, groundSubType, wetness, inlineAxleFx, isDrivenWheel)
    local rrFx = 1
    local pressureFx = 1
    if groundType==WheelsUtil.GROUND_FIELD or groundType==WheelsUtil.GROUND_SOFT_TERRAIN then
        pressureFx = WheelPhysics.mrGetPressureFx(width, radius, tireLoad)
        --limit max pressure (IRL, there would be no difference between 7bars or 20bars in bad conditions)
        pressureFx = math.min(pressureFx, 7) * inlineAxleFx
        if wetness==0 then
            rrFx = WheelPhysics.mrGetSoftTerrainDryFx(pressureFx, groundType, groundSubType, isDrivenWheel)
        elseif wetness==1 then
            rrFx = WheelPhysics.mrGetSoftTerrainWetFx(pressureFx, groundType, groundSubType, isDrivenWheel)
        else --in between wetness
            wetness = wetness^0.5
            rrFx = (1-wetness) * WheelPhysics.mrGetSoftTerrainDryFx(pressureFx, groundType, groundSubType, isDrivenWheel) + wetness * WheelPhysics.mrGetSoftTerrainWetFx(pressureFx, groundType, groundSubType, isDrivenWheel)
        end
    end
    return rrFx, pressureFx
end


-- Temperature/sun model, with server-owned persistent dampness.
-- No forecast, rainfall, time scale or cloud settings are changed here.
MRweather = {INTERVAL_MS=2000} --update interval

local function finite(v) return type(v)=="number" and v==v and math.abs(v)<math.huge end
local function unit(v) return finite(v) and math.max(0,math.min(1,v)) or 0 end


local function state(w)
    if w.MRwetness==nil then
        w.MRwetness={damp=0,minimum=0,wetness=0,elapsed=0,drying=0,ready=false}
    end
    return w.MRwetness
end

function MRweather.nightDamp(t)
    if t>=30 then return 0
    elseif t>25 then return 0.06-0.012*(t-25)
    elseif t>20 then return 0.115-0.011*(t-20)
    elseif t>15 then return 0.165-0.01*(t-15)
    elseif t>10 then return 0.205-0.008*(t-10)
    elseif t>5 then return 0.235-0.006*(t-5)
    elseif t>0 then return 0.25-0.003*t
    end
    return 0.25
end

function MRweather.telemetry(s)
    Weather.mrCurrentWetness=s.wetness
    Weather.mrCurrentWetnessMin=s.minimum
    Weather.mrCurrentWetnessDamp=s.damp
end

local nativeGroundWetness=Weather.getGroundWetness

function MRweather.refresh(w)
    if g_server==nil then return false end
    local s=state(w)
    local maxTemp=w.temperatureUpdater.currentMax
    local temperature=w:getCurrentTemperature()

    local minimum=math.max(0,math.min(0.25,(30-maxTemp)/80))
    if g_currentMission.environment.isSunOn then
        s.damp=math.max(0,s.damp-s.drying)
    else
        s.damp=MRweather.nightDamp(temperature)
    end
    s.drying=0
    s.minimum=minimum
    s.wetness=math.max(minimum,s.damp,nativeGroundWetness(w))
    s.ready=true
    MRweather.telemetry(s)
    return true
end

function MRweather.apply(w,wetness,minimum,damp)
    if not finite(wetness) or not finite(minimum) or not finite(damp)
        or wetness<0 or wetness>1 or minimum<0 or minimum>0.25
        or damp<0 or damp>0.25 then return end
    local s=state(w)
    s.wetness,s.minimum,s.damp=wetness,minimum,damp
    s.ready=true
    MRweather.telemetry(s)
end


----------------------------------------------------------------------------------------------------------
-- MRwetnessEvent ----------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------
MRwetnessEvent={}
local eventMt=Class(MRwetnessEvent,Event)

InitEventClass(MRwetnessEvent,"MRwetnessEvent")

function MRwetnessEvent.emptyNew() return Event.new(eventMt) end

function MRwetnessEvent.new(s)
    local e=MRwetnessEvent.emptyNew()
    e.wetness,e.minimum,e.damp=s.wetness,s.minimum,s.damp
    return e
end

function MRwetnessEvent:writeStream(streamId,connection)
    streamWriteFloat32(streamId,self.wetness)
    streamWriteFloat32(streamId,self.minimum)
    streamWriteFloat32(streamId,self.damp)
end

function MRwetnessEvent:readStream(streamId,connection)
    self.wetness=streamReadFloat32(streamId)
    self.minimum=streamReadFloat32(streamId)
    self.damp=streamReadFloat32(streamId)
    self:run(connection)
end

function MRwetnessEvent:run(connection)
    -- Clients cannot alter the server's moisture state.
    if g_server~=nil or not connection or not connection:getIsServer() then return end
    local w=g_currentMission.environment.weather
    if w then MRweather.apply(w,self.wetness,self.minimum,self.damp)
    else MRweather.pending={self.wetness,self.minimum,self.damp} end
end

----------------------------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------

function MRweather.initialize(w)
    if not w then return end
    if g_server~=nil then MRweather.refresh(w)
    elseif MRweather.pending then
        MRweather.apply(w,unpack(MRweather.pending))
        MRweather.pending=nil
    end
end

Weather.getGroundWetness=Utils.overwrittenFunction(Weather.getGroundWetness,function(w,superFunc,...)
    local s=state(w)
    if not s.ready and g_server~=nil then MRweather.refresh(w) end
    -- Until the initial server snapshot arrives, retain native wetness.
    if s.ready then return s.wetness end
    return superFunc(w,...)
end)

Weather.update=Utils.appendedFunction(Weather.update,function(w,dt)
    if g_server==nil then return end
    local m=g_currentMission
    if not m or not m.environment then return end
    local s=state(w)
    local temperature=w:getCurrentTemperature()
    local scale=m:getEffectiveTimeScale()
    if scale>=0 then
        if m.environment.isSunOn then
            -- Integrate each frame: speed changes and pauses do not retroactively
            -- apply the latest time scale to the entire two-second interval.
            local fx=math.max(0.1,temperature/25)^0.7
            s.drying=s.drying+0.1*fx*scale*dt/3600000
        else
            -- Keep the authoritative night state current through sunrise.
            s.damp=MRweather.nightDamp(temperature)
            s.drying=0
        end
    end
    s.elapsed=s.elapsed+dt
    if not s.ready or s.elapsed>=MRweather.INTERVAL_MS then
        if MRweather.refresh(w) then
            s.elapsed=0
            if s.sentWetness~=s.wetness or s.sentMinimum~=s.minimum or s.sentDamp~=s.damp then
                g_server:broadcastEvent(MRwetnessEvent.new(s),false)
                s.sentWetness,s.sentMinimum,s.sentDamp=s.wetness,s.minimum,s.damp
            end
        end
    end
end)

Weather.sendInitialState=Utils.appendedFunction(Weather.sendInitialState,function(w,connection)
    if g_server==nil or not connection then return end
    MRweather.initialize(w)
    local s=state(w)
    if s.ready then connection:sendEvent(MRwetnessEvent.new(s)) end
end)

-- Use the existing weather XML handle; never create/save/delete the game file.
-- Support native handles and XMLFile objects without owning their lifecycle.
local function readFloat(handle,key)
    if type(handle)=="table" and handle.getFloat then return handle:getFloat(key) end
    return getXMLFloat(handle,key)
end

local function writeFloat(handle,key,value)
    if type(handle)=="table" and handle.setFloat then handle:setFloat(key,value)
    else setXMLFloat(handle,key,value) end
end

Weather.loadFromXMLFile=Utils.appendedFunction(Weather.loadFromXMLFile,function(w,handle,key)
    local s=state(w)
    local damp=readFloat(handle,key.."#MRdampness")
    s.damp=math.min(0.25,unit(damp))
    s.ready,s.elapsed,s.drying=false,0,0
end)

Weather.saveToXMLFile=Utils.appendedFunction(Weather.saveToXMLFile,function(w,handle,key)
    if g_server==nil then return end
    local s=state(w)
    -- Include drying accumulated since the last published snapshot.
    writeFloat(handle,key.."#MRdampness",math.max(0,s.damp-s.drying))
end)


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- MR = if getUseAutomaticGroupShifting is false, we check what is the best gear nevertheless
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetBestStartGear = function(self, gears)
    local directionMultiplier = self.directionChangeUseGroup and 1 or self.currentDirection

    local minFactor = math.huge
    local minFactorGear, minFactorGroup = 1, 1

    local maxFactor = 0
    local maxFactorGear, maxFactorGroup = 1, 1 -- use min gear in min group as default return value

    --20260919 - this function can be called while the tractor is already moving (changing direction at high speed for example)
    local minRatioWanted = self.mrClutchingMaxRot / math.max(4.444, math.abs(self.differentialRotSpeed)) --16kph = 4.444m/s => we want to limit the ratio at about 16kph @max engine rpm
    local maxRatioWanted = self.mrMaxRot / math.max(0.5, math.abs(self.differentialRotSpeed)) --we don't want to "block" the wheels/transmission

    if self.gearGroups ~= nil and self:getUseAutomaticGroupShifting() then
        --checking group and gear

        --check if 1 group = right direction, otherwise, find the first one matching the current direction
        if self.directionChangeUseGroup and math.sign(self.gearGroups[1].ratio * directionMultiplier)~=self.currentDirection then
            for j=2, #self.gearGroups do
                local groupRatio = self.gearGroups[j].ratio * directionMultiplier
                if math.sign(groupRatio) == self.currentDirection then
                    minFactorGroup = j
                    maxFactorGroup = j
                    break --break for
                end
            end
        end

        for j=1, #self.gearGroups do
            local groupRatio = self.gearGroups[j].ratio * directionMultiplier

            --get the index of the first group in the right direction

            if not self.directionChangeUseGroup or math.sign(groupRatio) == self.currentDirection then
                for i=1, #gears do
                    local factor = VehicleMotor.mrGetStartGearFactor(self, gears[i].ratio * groupRatio, minRatioWanted, maxRatioWanted)
                    if factor < self.startGearThreshold then
                        if factor > maxFactor then
                            maxFactor = factor
                            maxFactorGear = i
                            maxFactorGroup = j
                        end
                    end

                    if factor < minFactor then
                        minFactor = factor
                        minFactorGear = i
                        minFactorGroup = j
                    end
                end
            end
        end
    else
        --checking gears only, according to the current group
        local gearRatioMultiplier = self:getGearRatioMultiplier()
        for i=1, #gears do
            local factor = VehicleMotor.mrGetStartGearFactor(self, gears[i].ratio * gearRatioMultiplier, minRatioWanted, maxRatioWanted)
            if factor < self.startGearThreshold then
                if factor > maxFactor then
                    maxFactor = factor
                    maxFactorGear = i
                end
            end

            if factor < minFactor then
                minFactor = factor
                minFactorGear = i
            end
        end
    end

    -- return the gear with the lowest factor if we don't find any gear below self.startGearThreshold
    if maxFactor == 0 then
        return minFactorGear, minFactorGroup
    end

    return maxFactorGear, maxFactorGroup
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- VehicleMotor:getStartInGearFactor => can be called a lot of time = it needs to be very "fast" computing wise
--we don't take into account the slope factor or pull factor or implement draftforce
--we only care about available power and mass on driven wheels
--for starting gear, we want the "smaller" (highest gear) allowing the tractor to slip without moving
--once moving, the "updateGear" function will take care of finding the best gear for the job
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
VehicleMotor.mrGetStartGearFactor = function(self, ratio, minRatioWanted, maxRatioWanted)

    --no need to compute anything if driven wheels are not touching the ground
    if self.vehicle.spec_wheels.mrTotalWeightOnDrivenWheels<0.1 then
        return math.huge
    end

    local absRatio = math.abs(ratio)

    if absRatio<minRatioWanted or absRatio>maxRatioWanted then
        return 1000+absRatio
    end

    -- if we cannot run the gear with at least 25% rpm with the current speed limit we skip it
    if self:getRequiredRpmAtSpeedLimit(ratio) < (self.minRpm + (self.maxRpm - self.minRpm) * 0.25) then
        return math.huge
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
    if slipFx<(0.87-0.015*lastSpd) then --10kph = 0.72 // 20kph = 0.57
        return self.startGearThreshold+1/absRatio --we return a value greater than self.startGearThreshold and the larger the ratio, the smaller the value so that, if no correct gear ratio is found for starting, we would take the gear with the highest ratio possible (usually, the first gear)
    end

    --the higher the gear (small ratio), the higher factor we return (but we want to be enough small to be under startGearThreshold)
    return 1/absRatio

end