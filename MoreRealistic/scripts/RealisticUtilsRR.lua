RealisticUtilsRR = {}

--SILT SOIL
RealisticUtilsRR.SOIL_CONE_INDEX_MIN = {1000,700,450} --saturated with water. Soft Terrain like grass / field / loose field => should be something like {200,180,150}, but in the game, the ground is never "saturated" like that (no typhoon or floods, only heavy rains for a few hours)
RealisticUtilsRR.SOIL_CONE_INDEX_MAX = {2600,2000,1100} --100% dry, no humidity. Soft Terrain like grass / field / loose field

-- Precomputed once at load time:
RealisticUtilsRR.SOIL_CONE_INDEX_K = {
    math.log(RealisticUtilsRR.SOIL_CONE_INDEX_MAX[1] / RealisticUtilsRR.SOIL_CONE_INDEX_MIN[1]),
    math.log(RealisticUtilsRR.SOIL_CONE_INDEX_MAX[2] / RealisticUtilsRR.SOIL_CONE_INDEX_MIN[2]),
    math.log(RealisticUtilsRR.SOIL_CONE_INDEX_MAX[3] / RealisticUtilsRR.SOIL_CONE_INDEX_MIN[3])
}

-- Suggested constant (in kPa): ~400-500 kPa gives realistic snow drag for an on/off snow state
RealisticUtilsRR.SNOW_CONE_INDEX = 450

-- Surface-level fallback ratios (matches XML <tyreType name="...">)
RealisticUtilsRR.TIRE_DEFLECTION_BY_NAME = {
    ["mud"]         = 0.20,
    ["offroad"]     = 0.15,
    ["street"]      = 0.10,
    ["crawler"]     = 0.03,
    ["chains"]      = 0.16,
    ["metalspikes"] = 0.02
}

-- Unified deflection ratio for all IF and VF low-pressure tires
RealisticUtilsRR.IF_VF_DEFLECTION_RATIO = 0.30

-- All known IF and VF tire model patterns (lowercase) matched against wheel.xmlFilename
RealisticUtilsRR.IF_VF_TIRE_MODELS = {
    "agrimaxvflecto",
    "agrimaxspargo",
    "agrimaxforce",
    "combinemastervf",
    "tractormastervf", -- Also matches tractormastervfhybrid
    "axiobib",         -- Matches both axiobib and axiobib2
    "cerexbib",        -- Matches both cerexbib and cerexbib2
    "yieldbib",
    "hc2000",
    "hc3000r",
    "hf1000",
    "tm1000",
    "tm1060",
    "tm3000",
    "flotationoptimall",
    "traxionoptimall"
}


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- return rolling resistance in KN
-- take into account wetness, tyre width/radius/current load, ground type and sub type
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
RealisticUtilsRR.mrGetRollingResistance = function(wheelPhysic, wheelSpeed, tireLoad, rrCoeff)
    -- rolling resistance = coeff * normal force
    -- simplified model for rr

    local startFx = 1
    local additionalRrCoeff = 0
    local pressurefx = 1
    if wheelPhysic.mrSpecialCoeff>0 then
        local groundWetness = Weather.mrGetGroundWetness(wheelPhysic.mrLastGroundType)
        local multiPassMultiplier = wheelPhysic.vehicle.mrSoilPassMultiplier
        if wheelPhysic.hasSnowContact then
            multiPassMultiplier = wheelPhysic.vehicle.mrSnowPassMultiplier
        end
        local slip = 0
        if wheelPhysic.mrIsDriven then
            slip = wheelPhysic.mrLastLongSlipS
        end

        local snowDepth = 0
        if  wheelPhysic.hasSnowContact then
            snowDepth = g_currentMission.environment.weather.snowHeight
        end

        additionalRrCoeff = RealisticUtilsRR.mrGetAdditionalCrr(wheelPhysic.mrSpecialCoeff, tireLoad, wheelPhysic.mrLastGroundType, wheelPhysic.mrLastGroundSubType, groundWetness, snowDepth, wheelPhysic.radius, slip, multiPassMultiplier)

        --20261117 - trailer wheels sinking at still on wet ground
        if not wheelPhysic.mrIsDriven and groundWetness>0 and math.abs(wheelSpeed)<1 then --1m/s = 3.6kph
            local fx = 0
            if wheelPhysic.mrLastGroundType==WheelsUtil.GROUND_FIELD then
                fx = 0.2
            elseif wheelPhysic.mrLastGroundType==WheelsUtil.GROUND_SOFT_TERRAIN then
                fx = 0.1
            end
            if fx>0 then
                startFx = 1 + fx * (1-math.abs(wheelSpeed)) * groundWetness * (1 + 0.1*pressurefx)
            end
        end
    end


    --20250514 - only 10% rr at still to avoid strange behavior when tractor is not heavy enough to pull a trailer on hilly road or muddy field => only for not driven wheels
    --full rr @1.782kph
    --at very low speed, we rely on high wheel damping to simulate rolling resistance

    if not wheelPhysic.mrIsDriven and startFx==1 then
        startFx = math.min(1, 0.1 + 1.8*math.abs(wheelSpeed))
    end

    local finalCrr = (rrCoeff + additionalRrCoeff) * startFx * wheelPhysic.mrScaleRR

    --20261219 - in field, when the wheel feature the "displacement", there is alreay additionnal "resistance" in the base game
    if wheelPhysic.displacementAllowed and wheelPhysic.mrLastGroundType==WheelsUtil.GROUND_FIELD and VehicleDebug.state~=VehicleDebug.DEBUG_TUNING then
        --limit our Crr to avoid "punishing" the player with higher rolling resistance than IRL when driving on fields
        if wheelPhysic.mrLastGroundSubType==0 then --loose field
            finalCrr = finalCrr / (1 + 0.2 * math.abs(wheelSpeed)) --trying to compensate base game "resistance"
        else
            --firm field
            finalCrr = finalCrr / (1 + 0.17 * math.abs(wheelSpeed)) --trying to compensate base game "resistance"
        end
    end

    wheelPhysic.mrLastCrr = 0.99 * wheelPhysic.mrLastCrr + 0.01 * finalCrr

    return  wheelPhysic.mrLastCrr * tireLoad
end


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- simplified Brixius model (with wheel-radius-scaled snowDepth & multi-pass inline axle support)
--
-- tireSpecialCoeff : Brixius mobility coefficient
-- tireLoad : vertical load in kN
-- groundType : WheelsUtil.GROUND_*
-- groundSubType : sub-type index
-- wetness : 0.0 to 1.0
-- snowDepth : snow depth in meters (0.0 if none; also accepts legacy boolean true -> fullSnowDepth)
-- wheelRadius : tire outer radius in meters (optional; defaults to ~0.83m -> 0.25m fullSnowDepth)
-- wheelSlip : only for driven wheels (0.0 to 1.0)
-- multiPassMultiplier : precomputed per vehicle via mrGetMultiPassMultipliers (1.0 for single axle)
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
RealisticUtilsRR.mrGetAdditionalCrr = function(tireSpecialCoeff, tireLoad, groundType, groundSubType, wetness, snowDepth, wheelRadius, wheelSlip, multiPassMultiplier)

    if tireLoad <= 0 then
        return 0
    end

    local depth = (type(snowDepth) == "number") and math.max(0, snowDepth) or (snowDepth and 0.15 or 0)
    local hasSnow = depth > 0
    local effectiveWetness = wetness or 0
    local radius = (type(wheelRadius) == "number" and wheelRadius > 0) and wheelRadius or 0.75
    local passMult = (multiPassMultiplier ~= nil and multiPassMultiplier > 1) and multiPassMultiplier or 1

    local ci = 3000
    local snowCrr = 0

    if hasSnow then
        -- 1. Frozen ground supports the load without deep soil failure
        ci = 3000

        -- 2. Direct snow compaction resistance scaled by snow depth relative to tire radius
        local depthRatio = math.min(1.5, depth / radius)
        local wetSnowFactor = 1 + (0.4 * effectiveWetness)
        local singleAxleSnowCrr = 0.28 * (depthRatio ^ 1.15) * wetSnowFactor

        -- 3. Divide directly by snowMultiplier (1.0 for 1 axle, 1.15 for 2, 1.33 for 3, 1.55 for 4)
        -- since multiPassMultiplier already represents the average resistance reduction across inline axles
        snowCrr = singleAxleSnowCrr / passMult
    else
        -- No snow: standard unfrozen terrain calculation
        local soilIndex = nil

        if groundType == WheelsUtil.GROUND_FIELD then
            soilIndex = (groundSubType == 0) and 3 or 2
        elseif groundType == WheelsUtil.GROUND_SOFT_TERRAIN then
            soilIndex = 1
        else
            return 0
        end

        local ciMax = RealisticUtilsRR.SOIL_CONE_INDEX_MAX[soilIndex]
        local k = RealisticUtilsRR.SOIL_CONE_INDEX_K[soilIndex]
        ci = (ciMax * math.exp(-k * effectiveWetness)) * passMult
    end

    local BN = math.max(tireSpecialCoeff * ci / tireLoad, 2.5)
    local additionalCrr = (1 / BN) + snowCrr

    if wheelSlip ~= nil and wheelSlip > 0 then
        local slip = math.min(math.abs(wheelSlip), 1)
        additionalCrr = additionalCrr + (0.5 * slip) / math.sqrt(BN)
    end

    return additionalCrr

end






---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- Computes average multi-pass Cone Index multipliers once per vehicle (no loop needed)
-- Uses geometric series sum: (passFactor^N - 1) / (N * (passFactor - 1))
--
-- inlineAxleNumber : total number of inline axles on the vehicle (1 = single, 2 = tandem, 3 = tridem, etc.)
-- wetness : 0.0 to 1.0
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
RealisticUtilsRR.mrGetMultiPassMultipliers = function(inlineAxleNumber, wetness)

    if inlineAxleNumber == nil or inlineAxleNumber <= 1 then
        return 1, 1 -- soilMultiplier, snowMultiplier
    end

    local numAxles = math.min(inlineAxleNumber, 4)
    local effectiveWetness = wetness or 0

    -- 1. Soil multi-pass multiplier (+20% CI per pass when dry, neutral 1.0 when wet)
    local soilPassFactor = math.max(1, 1.20 - (0.20 * effectiveWetness))
    local soilMultiplier = 1
    if soilPassFactor > 1 then
        soilMultiplier = ((soilPassFactor ^ numAxles) - 1) / (numAxles * (soilPassFactor - 1))
    end

    -- 2. Snow multi-pass multiplier (+30% CI per pass as leading axle packs/clears snow)
    local snowPassFactor = 1.30
    local snowMultiplier = ((snowPassFactor ^ numAxles) - 1) / (numAxles * (snowPassFactor - 1))

    return soilMultiplier, snowMultiplier

end


---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
-- Precomputes the geometric Brixius tire constant at vehicle load time
--
-- width : effective wheel assembly width in meters (totalWidth or width)
-- radius : unloaded outer tire radius in meters (wheel.physics.radius)
-- wheel : Giants Wheel object (contains wheel.physics and wheel.visualWheels)
-- trackFx : crawler equivalent diameter multiplier (e.g., self.mrTrackFx: 1 or nil for wheels, ~3 for crawlers)
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
RealisticUtilsRR.mrGetTireSpecialCoeff = function(width, radius, wheel, trackFx)

    if width == nil or radius == nil or width <= 0 or radius <= 0 then
        return 1
    end

    local b = width
    local d = radius * 2 * (trackFx or 1)
    local deflRatio = RealisticUtilsRR.getTireDeflectionRatio(wheel)

    return (b * d) * (1 + 5 * deflRatio) / (1 + 3 * (b / d))

end




---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
--
--- Gets the tire deflection ratio from a Wheel instance
-- @param wheel table The Giants Wheel instance
--
---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
function RealisticUtilsRR.getTireDeflectionRatio(wheel)
    -- 1. Build index-to-ratio lookup table lazily once WheelsUtil has registered all tire types
    if RealisticUtilsRR.TIRE_DEFLECTION_RATIOS == nil then
        RealisticUtilsRR.TIRE_DEFLECTION_RATIOS = {}
        for name, ratio in pairs(RealisticUtilsRR.TIRE_DEFLECTION_BY_NAME) do
            local idx = WheelsUtil.getTireType(name)
            if idx ~= nil then
                RealisticUtilsRR.TIRE_DEFLECTION_RATIOS[idx] = ratio
            end
        end
    end

    if wheel == nil or wheel.physics == nil then
        return 0.18
    end

    local tireTypeIndex = wheel.physics.tireType
    local baseRatio = RealisticUtilsRR.TIRE_DEFLECTION_RATIOS[tireTypeIndex] or 0.18

    -- 2. Do not apply IF/VF flex to tracks, metal spikes, or stiff street tires
    local tireTypeName = WheelsUtil.getTireTypeName(tireTypeIndex)
    if tireTypeName == "crawler" or tireTypeName == "metalspikes" or tireTypeName == "street" then
        return baseRatio
    end

    -- 3. Check visualWheels[*].externalXMLFilename for IF/VF tire models
    if RealisticUtilsRR.hasIfVfTire(wheel) then
        return RealisticUtilsRR.IF_VF_DEFLECTION_RATIO
    end

    -- 4. Default to standard surface-based deflection
    return baseRatio
end



--- Helper to check if any visualWheel on a wheel uses an IF/VF tire XML
function RealisticUtilsRR.hasIfVfTire(wheel)
    if wheel == nil or wheel.visualWheels == nil then
        return false
    end

    for _, visualWheel in ipairs(wheel.visualWheels) do
        local xmlPath = visualWheel.externalXMLFilename
        if xmlPath ~= nil then
            local lowerPath = string.lower(xmlPath)
            for _, modelKey in ipairs(RealisticUtilsRR.IF_VF_TIRE_MODELS) do
                if string.find(lowerPath, modelKey, 1, true) then
                    return true
                end
            end
        end
    end

    return false
end





















