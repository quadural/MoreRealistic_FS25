-- Two-layer soil moisture model (upperSoil + lowerSoil, 1:3 mass ratio)
-- Does NOT overwrite Giants' Weather.getGroundWetness: exposes MRweather.getConeIndexWetness(w) & Weather.mrGetGroundWetness(groundType)
MRweather = {
    INTERVAL_MS = 2000,
    debugHud = false -- Toggle in console with: mrWeatherDebug
}

local function finite(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end
local function unit(v) return finite(v) and math.max(0, math.min(1, v)) or 0 end

local function state(w)
    if w.MRwetness == nil then
        w.MRwetness = {
            upper = 0.10,       -- upper topsoil layer (0..1), mass = 1
            lower = 0.15,       -- deeper subsoil layer (0..1), mass = 3
            lowerMinCap = 0.10, -- dynamic floor based on daily minTemp
            lowerCap = 0.25,    -- dynamic cap based on daily minTemp/maxTemp
            wetness = 0.135,    -- resultant Cone Index wetness (30% upper + 70% lower)
            elapsed = 0,
            ready = false,
            -- Hourly rates in in-game time (/h) for HUD telemetry
            rainRate = 0,
            meltRate = 0,
            dewRate = 0,
            evapRate = 0,
            exchLowerRate = 0, -- positive = percolation to lower, negative = capillary rise to upper
            lowerDryRate = 0,
            upperNetRate = 0,
            lowerNetRate = 0
        }
    end
    return w.MRwetness
end

-- LowerSoil moisture cap based solely on daily minTemp and maxTemp
-- Works regardless of hemisphere/latitude (Europe, South America, Japan)
function MRweather.computeLowerCap(minTemp, maxTemp)
    local avgTemp = 0.5 * (minTemp + maxTemp)
    if avgTemp <= 2 then
        return 0.35
    elseif avgTemp >= 24 then
        return 0.0
    end
    return 0.35 * ((24 - avgTemp) / 22)
end

-- Minimum subsoil moisture floor based on daily minTemp
-- Prevents total subsoil desiccation outside peak summer heatwaves
function MRweather.computeLowerMinCap(minTemp)
    if minTemp <= 2 then
        return 0.20
    elseif minTemp >= 20 then
        return 0.0
    end
    return 0.20 * ((20 - minTemp) / 18)
end

-- Target night dew on upperSoil during a calm night
function MRweather.nightDewTarget(t)
    if t >= 26 then return 0
    elseif t > 18 then return 0.10 - 0.0125 * (t - 18)
    elseif t > 10 then return 0.20 - 0.0125 * (t - 10)
    elseif t > 2  then return 0.28 - 0.0100 * (t - 2)
    end
    return 0.30
end

-- Safe getters for FS25 / FS22 (declared BEFORE getCloudCoverage!)
local function getDailyMinMaxTargetTemp(w, fallbackTemp)
    local tu = w and w.temperatureUpdater
    if tu ~= nil then
        local tMin = tu.targetMin or tu.currentMin or fallbackTemp
        local tMax = tu.targetMax or tu.currentMax or fallbackTemp
        if tMin ~= nil and tMax ~= nil then
            return math.min(tMin, tMax), math.max(tMin, tMax)
        end
    end
    return fallbackTemp, fallbackTemp
end


local function getWindSpeed(w)
    local wu = w.windUpdater
    if wu then
        if finite(wu.currentVelocity) then
            return wu.currentVelocity
        elseif finite(wu.currentSpeed) then
            return wu.currentSpeed
        end
    end
    return 0
end

local function getSnowHeight(w)
    if w.getSnowHeight then
        local h = w:getSnowHeight()
        return finite(h) and math.max(0, h) or 0
    end
    return finite(w.snowHeight) and math.max(0, w.snowHeight) or 0
end

local function getSnowFallScale(w)
    if w.getSnowFallScale then return unit(w:getSnowFallScale()) end
    return finite(w.snowFallScale) and unit(w.snowFallScale) or 0
end

local function getHailFallScale(w)
    if w.getHailFallScale then return unit(w:getHailFallScale()) end
    return finite(w.hailFallScale) and unit(w.hailFallScale) or 0
end

-- Calibrated against all 13 FS25 environment.xml cloud presets
local function getCloudCoverage(w)
    local totalPrecip = unit(w:getRainFallScale()) + getSnowFallScale(w) + getHailFallScale(w)
    local precipCover = totalPrecip > 0 and math.min(0.95, 0.55 + 0.40 * totalPrecip) or 0

    local cu = w.cloudUpdater
    if cu then
        if finite(cu.currentCloudCoverage) then
            return unit(math.max(precipCover, cu.currentCloudCoverage))
        end

        local cc = cu.currentClouds
        if type(cc) == "table" then
            if finite(cc.coverage) then
                return unit(math.max(precipCover, cc.coverage))
            end

            local edge0 = finite(cc.combinedNoiseEdge0) and cc.combinedNoiseEdge0
                       or (finite(cc.coverageEdge0) and cc.coverageEdge0 or nil)
            local density = finite(cc.densityScale) and math.max(0, cc.densityScale) or 0
            local cirrus  = finite(cc.cirrusCoverage) and math.max(0, cc.cirrusCoverage) or 0

            local edgeCover = edge0 ~= nil and unit((0.90 - edge0) / 0.85) or 0
            local opacity = density > 0.01 and unit((density - 0.01) / 0.032) or 0
            local volumetricCover = edgeCover * opacity

            -- Ignore FS25's constant background cirrus haze (<= 0.16) so clear skies read 0%
            local activeCirrus = math.max(0, cirrus - 0.16) * 2.5
            local shaderCover = volumetricCover + activeCirrus * (1 - 0.5 * volumetricCover)
            return unit(math.max(precipCover, shaderCover))
        end
    end

    return unit(precipCover)
end

-- Public getter for MR Cone Index (does not touch Giants' getGroundWetness)
function MRweather.getConeIndexWetness(w)
    w = w or (g_currentMission and g_currentMission.environment and g_currentMission.environment.weather)
    if not w then return 0 end
    local s = state(w)
    if not s.ready and g_server ~= nil then
        MRweather.refresh(w)
    end
    return s.wetness
end

function MRweather.telemetry(s)
    Weather.mrCurrentWetness = s.wetness
    Weather.mrCurrentWetnessUpper = s.upper
    Weather.mrCurrentWetnessLower = s.lower
    Weather.mrCurrentWetnessLowerMinCap = s.lowerMinCap
    Weather.mrCurrentWetnessLowerCap = s.lowerCap
end

function MRweather.refresh(w)
    if g_server == nil then return false end
    local s = state(w)
    local temp = w:getCurrentTemperature()
    local tMin, tMax = getDailyMinMaxTargetTemp(w, temp)

    s.lowerCap = MRweather.computeLowerCap(tMin, tMax)
    s.lowerMinCap = math.min(s.lowerCap, MRweather.computeLowerMinCap(tMin))
    s.upper = unit(s.upper)
    s.lower = unit(s.lower)
    s.wetness = unit(0.30 * s.upper + 0.70 * s.lower)
    s.ready = true
    MRweather.telemetry(s)
    return true
end


function MRweather.apply(w, wetness, lower, upper, lowerCap, lowerMinCap)
    if not finite(wetness) or not finite(lower) or not finite(upper) then return end
    local s = state(w)
    s.wetness = unit(wetness)
    s.lower = unit(lower)
    s.upper = unit(upper)
    s.lowerCap = finite(lowerCap) and unit(lowerCap) or s.lowerCap
    s.lowerMinCap = finite(lowerMinCap) and unit(lowerMinCap) or s.lowerMinCap
    s.ready = true
    MRweather.telemetry(s)
end


----------------------------------------------------------------------------------------------------------
-- Multiplayer Synchronization (MRwetnessEvent) ----------------------------------------------------------
----------------------------------------------------------------------------------------------------------
MRwetnessEvent = {}
local eventMt = Class(MRwetnessEvent, Event)
InitEventClass(MRwetnessEvent, "MRwetnessEvent")

function MRwetnessEvent.emptyNew() return Event.new(eventMt) end

function MRwetnessEvent.new(s)
    local e = MRwetnessEvent.emptyNew()
    e.wetness, e.lower, e.upper, e.lowerCap, e.lowerMinCap = s.wetness, s.lower, s.upper, s.lowerCap, s.lowerMinCap
    return e
end

function MRwetnessEvent:writeStream(streamId, connection)
    streamWriteFloat32(streamId, self.wetness)
    streamWriteFloat32(streamId, self.lower)
    streamWriteFloat32(streamId, self.upper)
    streamWriteFloat32(streamId, self.lowerCap)
    streamWriteFloat32(streamId, self.lowerMinCap)
end

function MRwetnessEvent:readStream(streamId, connection)
    self.wetness = streamReadFloat32(streamId)
    self.lower = streamReadFloat32(streamId)
    self.upper = streamReadFloat32(streamId)
    self.lowerCap = streamReadFloat32(streamId)
    self.lowerMinCap = streamReadFloat32(streamId)
    self:run(connection)
end

function MRwetnessEvent:run(connection)
    if g_server ~= nil or not connection or not connection:getIsServer() then return end
    local w = g_currentMission.environment.weather
    if w then
        MRweather.apply(w, self.wetness, self.lower, self.upper, self.lowerCap, self.lowerMinCap)
    else
        MRweather.pending = { self.wetness, self.lower, self.upper, self.lowerCap, self.lowerMinCap }
    end
end

----------------------------------------------------------------------------------------------------------
-- Initialization & XML Save/Load ------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------
function MRweather.initialize(w)
    if not w then return end
    if g_server ~= nil then
        MRweather.refresh(w)
    elseif MRweather.pending then
        MRweather.apply(w, unpack(MRweather.pending))
        MRweather.pending = nil
    end
end

Weather.sendInitialState = Utils.appendedFunction(Weather.sendInitialState, function(w, connection)
    if g_server == nil or not connection then return end
    MRweather.initialize(w)
    local s = state(w)
    if s.ready then connection:sendEvent(MRwetnessEvent.new(s)) end
end)

local function readFloat(handle, key)
    if type(handle) == "table" and handle.getFloat then return handle:getFloat(key) end
    return getXMLFloat(handle, key)
end

local function writeFloat(handle, key, value)
    if type(handle) == "table" and handle.setFloat then handle:setFloat(key, value)
    else setXMLFloat(handle, key, value) end
end

Weather.loadFromXMLFile = Utils.appendedFunction(Weather.loadFromXMLFile, function(w, handle, key)
    local s = state(w)
    local up = readFloat(handle, key .. "#MRupperSoil")
    local lo = readFloat(handle, key .. "#MRlowerSoil")
    s.upper = finite(up) and unit(up) or 0.10
    s.lower = finite(lo) and unit(lo) or 0.15
    s.ready, s.elapsed = false, 0
end)

Weather.saveToXMLFile = Utils.appendedFunction(Weather.saveToXMLFile, function(w, handle, key)
    if g_server == nil then return end
    local s = state(w)
    writeFloat(handle, key .. "#MRupperSoil", unit(s.upper))
    writeFloat(handle, key .. "#MRlowerSoil", unit(s.lower))
end)

----------------------------------------------------------------------------------------------------------
-- Public Getter by Ground Type (does not modify Giants' Weather.getGroundWetness) ------------------------
----------------------------------------------------------------------------------------------------------
function Weather.mrGetGroundWetness(groundType)
    local w = g_currentMission and g_currentMission.environment and g_currentMission.environment.weather
    if not w then return 0 end
    local s = state(w)
    if not s.ready and g_server ~= nil then
        MRweather.refresh(w)
    end

    if WheelsUtil ~= nil then
        if groundType == WheelsUtil.GROUND_FIELD then
            return unit(0.30 * s.upper + 0.70 * s.lower)
        elseif groundType == WheelsUtil.GROUND_SOFT_TERRAIN then
            return unit(0.45 * s.upper + 0.55 * s.lower)
        elseif groundType == WheelsUtil.GROUND_HARD_TERRAIN then
            return unit(s.upper)
        elseif groundType == WheelsUtil.GROUND_ROAD then
            return unit(s.upper)
        end
    end

    return s.wetness
end

----------------------------------------------------------------------------------------------------------
-- override base game Weather.getGroundWetness)                                   ------------------------
----------------------------------------------------------------------------------------------------------
function Weather.mrGetGroundWetnessBaseGame(weather, superFunc)
    --base game call the getGroundWetness function for wheels terrain displacement
    return Weather.mrGetGroundWetness(WheelsUtil.GROUND_FIELD)
end
Weather.getGroundWetness = Utils.overwrittenFunction(Weather.getGroundWetness, Weather.mrGetGroundWetnessBaseGame)

----------------------------------------------------------------------------------------------------------
-- Continuous Two-Layer Water Balance (1:3 mass ratio) ---------------------------------------------------
----------------------------------------------------------------------------------------------------------
Weather.update = Utils.appendedFunction(Weather.update, function(w, dt)
    if g_server == nil then return end
    local m = g_currentMission
    if not m or not m.environment then return end

    local s = state(w)
    local scale = m:getEffectiveTimeScale()

    if scale > 0 then
        local dtHours = (scale * dt) / 3600000
        local temp = w:getCurrentTemperature()
        local rainScale = unit(w:getRainFallScale())
        local snowScale = getSnowFallScale(w)
        local hailScale = getHailFallScale(w)
        local snowHeight = getSnowHeight(w)
        local windSpeed = getWindSpeed(w)
        local cloudCover = getCloudCoverage(w)
        local isSunOn = m.environment.isSunOn

        -- 1. UPPERSOIL INPUTS (Thermal-like mixing: very fast when dry, slower near 1.0)
        local dryGap = math.max(0.40, 1 - s.upper) -- Raised to 0.40 so saturation completes briskly
        local rainRate = 0
        local meltRate = 0

        if rainScale > 0 then
            if temp > 0.5 then
                rainRate = rainRate + 4.00 * (rainScale ^ 0.9) * dryGap -- ~30 min from 0% to 100% at rainScale = 1.0
            else
                rainRate = rainRate + 1.30 * (rainScale ^ 0.9) * dryGap -- Scaled proportionally for cold rain
            end
        end


        if snowScale > 0 then
            if temp > 1.0 then
                local warmFactor = math.min(1, (temp - 1.0) / 5.0)
                rainRate = rainRate + (0.45 + 1.10 * warmFactor) * (snowScale ^ 0.9) * dryGap
            elseif temp >= -1.0 then
                rainRate = rainRate + 0.30 * snowScale * dryGap
            end
        end

        if hailScale > 0 then
            local hailMelt = temp > 0.5 and math.min(1, temp / 8.0) or 0.15
            rainRate = rainRate + (0.50 + 1.00 * hailMelt) * (hailScale ^ 0.9) * dryGap
        end

        if snowHeight > 0.005 then
            local meltEnergy = math.max(0, temp - 0.2) + (isSunOn and (1 - 0.5 * cloudCover) * 1.5 or 0)
            if meltEnergy > 0 then
                local snowFactor = math.min(1, snowHeight / 0.15)
                meltRate = math.min(0.45, 0.08 * meltEnergy * snowFactor) * dryGap
            end
        end

        -- 2. EVAPORATION / VENTILATION ON UPPERSOIL (Radiative + Aerodynamic terms)
        local totalPrecip = math.min(1, rainScale + snowScale + hailScale)
        local clampedWind = math.min(20, math.max(0, windSpeed))

        -- Temperature scaling: warm air holds exponentially more moisture (vapor pressure deficit)
        local tempFactor = math.max(0.08, (temp + 5) / 25) ^ 1.3
        local sunFactor = isSunOn and (0.40 + 1.00 * (1 - 0.65 * cloudCover)) or 0.18

        -- Radiative drying (driven by sunlight + warmth, lightly assisted by airflow)
        local radiativeTerm = 0.075 * tempFactor * sunFactor * (1 + 0.06 * clampedWind)

        -- Aerodynamic drying (driven directly by wind stripping the boundary layer, active day & night)
        -- Scaled by warm air's drying capacity ((temp + 5) / 25) so freezing winds don't over-dry
        local aeroTempScale = math.max(0.15, (temp + 5) / 25)
        local aerodynamicTerm = 0.011 * (clampedWind ^ 1.15) * aeroTempScale

        local precipSuppress = 1 - 0.88 * totalPrecip
        local snowInsulate = math.max(0.15, 1 - math.min(0.85, snowHeight * 4))
        local releaseCurve = 0.35 + 0.85 * (s.upper ^ 0.65)

        local evapRate = (radiativeTerm + aerodynamicTerm) * precipSuppress * snowInsulate * releaseCurve


        -- 3. NIGHT DEW ON UPPERSOIL
        local dewRate = 0
        if not isSunOn and totalPrecip == 0 and snowHeight <= 0.005 and temp < 22 then
            local targetDew = MRweather.nightDewTarget(temp)
            if s.upper < targetDew then
                local calmFactor = math.max(0, 1 - (windSpeed / 5))
                local dewGap = math.min(1, (targetDew - s.upper) / 0.10)
                dewRate = 0.06 * calmFactor * (1 - 0.5 * cloudCover) * (0.3 + 0.7 * dewGap)
            end
        end

        if not s.ready then
            MRweather.refresh(w)
        end

        -- 4. CONSERVATIVE 3:1 EXCHANGE BETWEEN UPPERSOIL (mass 1) AND LOWERSOIL (mass 3)
        local diff = s.upper - s.lower
        local exchLowerRate = 0
        if diff > 0 then
            exchLowerRate = 0.095 * (diff ^ 1.15)
        elseif diff < 0 then
            -- Never draw moisture out of lowerSoil if it is at or below lowerMinCap
            if s.lower > s.lowerMinCap then
                local aboveFloorScale = math.min(1, (s.lower - s.lowerMinCap) / 0.04)
                exchLowerRate = 0.015 * diff * aboveFloorScale
            else
                exchLowerRate = 0
            end
        end


        -- 5. BASE LOWERSOIL DRYING + THERMAL CAP & FLOOR
        local cap = s.lowerCap
        local minCap = s.lowerMinCap

        local baseLowerDry = 0.008 * math.max(0.25, (temp + 5) / 25)
        local floorFactor = (s.lower > minCap)
            and math.min(1, (s.lower - minCap) / 0.04)
            or 0

        local excessDrain = (s.lower > cap) and ((0.04 + 0.002*math.max(0, temp)) * (s.lower - cap)) or 0
        local floorRecharge = (s.lower < minCap)
            and (0.004 + 0.08 * (minCap - s.lower))
            or 0

        local lowerDryRate = (baseLowerDry * floorFactor) + excessDrain - floorRecharge



        -- 6. NET BALANCE AND INTEGRATION
        local upperDrain = (exchLowerRate > 0)
            and (3.0 * exchLowerRate * (1 - 0.85 * totalPrecip))
            or (3.0 * exchLowerRate)

        local upperNet = rainRate + meltRate + dewRate - evapRate - upperDrain
        local lowerNet = exchLowerRate - lowerDryRate

        s.rainRate = rainRate
        s.meltRate = meltRate
        s.dewRate = dewRate
        s.evapRate = evapRate
        s.exchLowerRate = exchLowerRate
        s.lowerDryRate = lowerDryRate
        s.upperNetRate = upperNet
        s.lowerNetRate = lowerNet

        s.upper = unit(s.upper + upperNet * dtHours)
        s.lower = unit(s.lower + lowerNet * dtHours)
    else
        s.rainRate, s.meltRate, s.dewRate, s.evapRate, s.exchLowerRate, s.lowerDryRate, s.upperNetRate, s.lowerNetRate = 0, 0, 0, 0, 0, 0, 0, 0
    end

    s.elapsed = s.elapsed + dt
    if not s.ready or s.elapsed >= MRweather.INTERVAL_MS then
        if MRweather.refresh(w) then
            s.elapsed = 0
            if s.sentWetness ~= s.wetness or s.sentLower ~= s.lower or s.sentUpper ~= s.upper or s.sentCap ~= s.lowerCap or s.sentMinCap ~= s.lowerMinCap then
                g_server:broadcastEvent(MRwetnessEvent.new(s), false)
                s.sentWetness, s.sentLower, s.sentUpper, s.sentCap, s.sentMinCap = s.wetness, s.lower, s.upper, s.lowerCap, s.lowerMinCap
            end
        end
    end
end)

----------------------------------------------------------------------------------------------------------
-- HUD Telemetry & Console Command -----------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------
function MRweather.toggleDebugHud()
    MRweather.debugHud = not MRweather.debugHud
    return "MRweather debug HUD: " .. tostring(MRweather.debugHud)
end
addConsoleCommand("mrWeatherDebug", "Toggle MR Weather wetness HUD telemetry", "toggleDebugHud", MRweather)

if BaseMission ~= nil and BaseMission.draw ~= nil then
    BaseMission.draw = Utils.appendedFunction(BaseMission.draw, function(mission)
        if not MRweather.debugHud then return end
        if not mission or not mission.environment or not mission.environment.weather then return end

        local w = mission.environment.weather
        local s = state(w)
        local temp = w:getCurrentTemperature()
        local rain = unit(w:getRainFallScale())
        local snowFall = getSnowFallScale(w)
        local hail = getHailFallScale(w)
        local wind = getWindSpeed(w)
        local cloud = getCloudCoverage(w)
        local sun = mission.environment.isSunOn and "ON" or "OFF"
        local scale = mission:getEffectiveTimeScale() or 0
        local snowHeight = getSnowHeight(w)

        local x, y = 0.015, 0.72
        local size = 0.013
        local lineH = 0.018

        setTextAlignment(RenderText.ALIGN_LEFT)
        setTextBold(true)
        setTextColor(0.4, 0.9, 1.0, 1.0)
        renderText(x, y, size, string.format(
            "[MR Weather] Field: %.3f | Soft: %.3f | Hard/Road: %.3f (Up: %.3f | Low: %.3f [Min: %.3f / Drain Cap: %.3f])",
            Weather.mrGetGroundWetness(WheelsUtil.GROUND_FIELD),
            Weather.mrGetGroundWetness(WheelsUtil.GROUND_SOFT_TERRAIN),
            Weather.mrGetGroundWetness(WheelsUtil.GROUND_ROAD),
            s.upper, s.lower, s.lowerMinCap, s.lowerCap
        ))

        setTextBold(false)
        if g_server ~= nil then
            setTextColor(0.95, 0.85, 0.55, 1.0)
            renderText(x, y - lineH, size, string.format(
                "Up/h: %+.3f (+Rain: %.3f +Melt: %.3f +Dew: %.3f -Evap: %.3f -Drain: %+.3f) | Low/h: %+.4f (Exch: %+.4f -Dry: %.4f)",
                s.upperNetRate, s.rainRate, s.meltRate, s.dewRate, s.evapRate,
                -((s.exchLowerRate > 0) and (3.0 * s.exchLowerRate * (1 - 0.85 * math.min(1, rain + snowFall + hail))) or (3.0 * s.exchLowerRate)),
                s.lowerNetRate, s.exchLowerRate, s.lowerDryRate
            ))
        else
            setTextColor(0.8, 0.8, 0.8, 1.0)
            renderText(x, y - lineH, size, "Client mode (synced from server)")
        end
        setTextColor(0.9, 0.9, 0.9, 1.0)
        renderText(x, y - lineH * 2, size, string.format(
            "Temp: %.1fC | Rain: %.2f | SnowF: %.2f | SnowH: %.2fm | Wind: %.1fm/s | Cloud: %.0f%% | Sun: %s | Scale: %.0fx",
            temp, rain, snowFall, snowHeight, wind, cloud * 100, sun, scale
        ))
        setTextColor(1, 1, 1, 1)
    end)
end
