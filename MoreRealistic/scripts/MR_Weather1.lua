-- Realistic two-layer soil moisture model (surface dampness + deep subsoil memory)
-- Driven by rain, snowmelt, sun/clouds, temperature, and wind.
-- Server-authoritative with multiplayer sync, savegame persistence, and live HUD telemetry.
MRweather = {
    INTERVAL_MS = 2000,
    debugHud = false -- Toggle in console with: mrWeatherDebug
}

local function finite(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end
local function unit(v) return finite(v) and math.max(0, math.min(1, v)) or 0 end

local function state(w)
    if w.MRwetness == nil then
        w.MRwetness = {
            damp = 0.12,    -- surface topsoil moisture (0..1), floored by subsoil
            subsoil = 0.12, -- deep root/tire-lug zone moisture (0..0.18)
            minimum = 0.12, -- exposed alias of subsoil for telemetry/compatibility
            wetness = 0.12, -- final ground wetness (0..1)
            elapsed = 0,
            ready = false,
            wetRate = 0,
            dewRate = 0,
            dryRate = 0,
            netRate = 0,
            subRate = 0
        }
    end
    return w.MRwetness
end


-- Target equilibrium dew/dampness on calm, clear nights
function MRweather.nightDamp(t)
    if t >= 28 then return 0
    elseif t > 20 then return 0.08 - 0.01 * (t - 20)
    elseif t > 12 then return 0.16 - 0.01 * (t - 12)
    elseif t > 4  then return 0.22 - 0.0075 * (t - 4)
    elseif t > 0  then return 0.25 - 0.0075 * t
    end
    return 0.25
end

-- Safe getters for FS22 / FS25 Weather updaters
local function getWindSpeed(w)
    if w.windUpdater then
        if finite(w.windUpdater.currentVelocity) then
            return w.windUpdater.currentVelocity
        else
            return 0
        end
    end
    return 0
end

local function getCloudCoverage(w)
    local cu = w.cloudUpdater
    if cu then
        local cc = cu.currentClouds
        if type(cc) == "table" then
            local density = finite(cc.densityScale) and cc.densityScale or 0
            local cirrus  = finite(cc.cirrusCoverage) and cc.cirrusCoverage or 0
            return unit(density + 0.25 * cirrus)
        end
    end
    return 0
end


local function getSnowFallScale(w)
    if w.getSnowFallScale then return unit(w:getSnowFallScale()) end
    return finite(w.snowFallScale) and unit(w.snowFallScale) or 0
end

local function getHailFallScale(w)
    if w.getHailFallScale then return unit(w:getHailFallScale()) end
    return finite(w.hailFallScale) and unit(w.hailFallScale) or 0
end



local function getSnowHeight(w)
    if w.snowHeight then
        local h = w.snowHeight
        return finite(h) and math.max(0, h) or 0
    end
    return 0
end

function MRweather.telemetry(s)
    Weather.mrCurrentWetness = s.wetness
    Weather.mrCurrentWetnessMin = s.subsoil
    Weather.mrCurrentWetnessDamp = s.damp
end

function MRweather.refresh(w)
    if g_server == nil then return false end
    local s = state(w)
    s.subsoil = math.max(0, math.min(0.18, s.subsoil))
    s.damp = math.max(s.subsoil, unit(s.damp))
    s.minimum = s.subsoil
    s.wetness = s.damp
    s.ready = true
    MRweather.telemetry(s)
    return true
end

function MRweather.apply(w, wetness, minimum, damp)
    if not finite(wetness) or not finite(minimum) or not finite(damp)
        or wetness < 0 or wetness > 1
        or minimum < 0 or minimum > 0.18
        or damp < 0 or damp > 1 then
        return
    end
    local s = state(w)
    s.wetness, s.minimum, s.subsoil, s.damp = wetness, minimum, minimum, damp
    s.ready = true
    MRweather.telemetry(s)
end


----------------------------------------------------------------------------------------------------------
-- MRwetnessEvent ----------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------------
MRwetnessEvent = {}
local eventMt = Class(MRwetnessEvent, Event)
InitEventClass(MRwetnessEvent, "MRwetnessEvent")

function MRwetnessEvent.emptyNew() return Event.new(eventMt) end

function MRwetnessEvent.new(s)
    local e = MRwetnessEvent.emptyNew()
    e.wetness, e.minimum, e.damp = s.wetness, s.subsoil, s.damp
    return e
end

function MRwetnessEvent:writeStream(streamId, connection)
    streamWriteFloat32(streamId, self.wetness)
    streamWriteFloat32(streamId, self.minimum)
    streamWriteFloat32(streamId, self.damp)
end

function MRwetnessEvent:readStream(streamId, connection)
    self.wetness = streamReadFloat32(streamId)
    self.minimum = streamReadFloat32(streamId)
    self.damp = streamReadFloat32(streamId)
    self:run(connection)
end

function MRwetnessEvent:run(connection)
    if g_server ~= nil or not connection or not connection:getIsServer() then return end
    local w = g_currentMission.environment.weather
    if w then
        MRweather.apply(w, self.wetness, self.minimum, self.damp)
    else
        MRweather.pending = { self.wetness, self.minimum, self.damp }
    end
end

----------------------------------------------------------------------------------------------------------
-- Hooks & XML Save/Load ---------------------------------------------------------------------------------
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

Weather.getGroundWetness = Utils.overwrittenFunction(Weather.getGroundWetness, function(w, superFunc, ...)
    local s = state(w)
    if not s.ready and g_server ~= nil then MRweather.refresh(w) end
    if s.ready then return s.wetness end
    return superFunc(w, ...)
end)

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
    local sub = readFloat(handle, key .. "#MRsubsoil")
    local damp = readFloat(handle, key .. "#MRdampness")
    s.subsoil = finite(sub) and math.max(0, math.min(0.18, sub)) or 0.12
    s.damp = finite(damp) and math.max(s.subsoil, unit(damp)) or s.subsoil
    s.ready, s.elapsed = false, 0
end)

Weather.saveToXMLFile = Utils.appendedFunction(Weather.saveToXMLFile, function(w, handle, key)
    if g_server == nil then return end
    local s = state(w)
    writeFloat(handle, key .. "#MRsubsoil", math.max(0, math.min(0.18, s.subsoil)))
    writeFloat(handle, key .. "#MRdampness", unit(s.damp))
end)


----------------------------------------------------------------------------------------------------------
-- Continuous Two-Layer Water Balance Update -------------------------------------------------------------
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

        -- 1. PRECIPITATION & SNOWMELT (Fast initial surface wetting, slows near saturation)
        local wettingRate = 0
        local dryCapacity = math.max(0.08, (1 - s.damp) ^ 2.2)

        -- A) Rain
        if rainScale > 0 then
            if temp > 0.5 then
                wettingRate = wettingRate + 1.10 * (rainScale ^ 0.9) * dryCapacity
            elseif temp > -1.5 then
                wettingRate = wettingRate + 0.12 * rainScale * dryCapacity
            end
        end

        -- B) Falling Snow (melts on contact if ground/air is above freezing!)
        if snowScale > 0 then
            if temp > 1.0 then
                -- Warm-air snowfall melts immediately into water (e.g. at 10°C)
                local warmFactor = math.min(1, (temp - 1.0) / 5.0)
                wettingRate = wettingRate + (0.25 + 0.60 * warmFactor) * (snowScale ^ 0.9) * dryCapacity
            elseif temp >= -1.0 then
                -- Wet sleet / slush near 0°C
                wettingRate = wettingRate + 0.18 * snowScale * dryCapacity
            end
        end

        -- C) Hail (partial instant wetting + rapid melt in warm air)
        if hailScale > 0 then
            local hailMelt = temp > 0.5 and math.min(1, temp / 8.0) or 0.15
            wettingRate = wettingRate + (0.30 + 0.55 * hailMelt) * (hailScale ^ 0.9) * dryCapacity
        end

        -- D) Existing Snowpack Melting on Ground
        if snowHeight > 0.005 then
            local meltEnergy = math.max(0, temp - 0.2) + (isSunOn and (1 - 0.5 * cloudCover) * 1.5 or 0)
            if meltEnergy > 0 then
                local snowFactor = math.min(1, snowHeight / 0.15)
                wettingRate = wettingRate + math.min(0.25, 0.045 * meltEnergy * snowFactor) * dryCapacity
            end
        end

        -- 2. SURFACE EVAPORATION (Fast when soaked, slows down as surface crust dries)
        local totalPrecip = math.min(1, rainScale + snowScale + hailScale)
        local tempFactor = math.max(0.05, (temp + 5) / 25) ^ 1.35
        local sunFactor = isSunOn and (0.35 + 0.95 * (1 - 0.65 * cloudCover)) or 0.15
        local windFactor = 1 + 0.08 * math.min(20, windSpeed)
        local precipSuppress = 1 - 0.85 * totalPrecip
        local snowInsulate = math.max(0.15, 1 - math.min(0.85, snowHeight * 4))
        local releaseEase = 0.45 + 0.85 * (s.damp ^ 0.7)

        local dryingRate = 0.045 * tempFactor * sunFactor * windFactor * precipSuppress * snowInsulate * releaseEase

        -- 3. NIGHT DEW CONDENSATION (Gradual rise on calm, cool nights)
        local dewRate = 0
        if not isSunOn and totalPrecip == 0 and snowHeight <= 0.005 and temp < 22 then
            local targetDew = MRweather.nightDamp(temp)
            if s.damp < targetDew then
                local calmFactor = math.max(0, 1 - (windSpeed / 5))
                local dewGap = math.min(1, (targetDew - s.damp) / 0.10)
                dewRate = 0.05 * calmFactor * (1 - 0.5 * cloudCover) * (0.3 + 0.7 * dewGap)
            end
        end

        -- 4. SUBSOIL / ROOT-ZONE MOISTURE (Slow deep soil memory, capped at 0.18)
        local percolation = (s.damp > s.subsoil) and (0.015 * (s.damp - s.subsoil)) or 0
        local deepRecharge = wettingRate * 0.12 + percolation
        local deepDry = 0.014 * math.max(0.08, (temp + 2) / 22) ^ 1.4 * (isSunOn and 1.3 or 0.7) * (1 + 0.04 * math.min(20, windSpeed))
        s.subRate = deepRecharge - deepDry
        s.subsoil = math.max(0, math.min(0.18, s.subsoil + s.subRate * dtHours))


        -- Store surface rates for HUD telemetry
        s.wetRate = wettingRate
        s.dewRate = dewRate
        s.dryRate = dryingRate
        s.netRate = wettingRate + dewRate - dryingRate

        -- Integrate surface moisture, floored by subsoil
        s.damp = math.max(s.subsoil, unit(s.damp + s.netRate * dtHours))
    else
        s.wetRate, s.dewRate, s.dryRate, s.netRate, s.subRate = 0, 0, 0, 0, 0
    end

    s.elapsed = s.elapsed + dt
    if not s.ready or s.elapsed >= MRweather.INTERVAL_MS then
        if MRweather.refresh(w) then
            s.elapsed = 0
            if s.sentWetness ~= s.wetness or s.sentMinimum ~= s.minimum or s.sentDamp ~= s.damp then
                g_server:broadcastEvent(MRwetnessEvent.new(s), false)
                s.sentWetness, s.sentMinimum, s.sentDamp = s.wetness, s.minimum, s.damp
            end
        end
    end
end)


----------------------------------------------------------------------------------------------------------
-- HUD Telemetry Overlay & Console Toggle ----------------------------------------------------------------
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
        local snow = getSnowHeight(w)
        local wind = getWindSpeed(w)
        local cloud = getCloudCoverage(w)
        local sun = mission.environment.isSunOn and "ON" or "OFF"

        -- Position: Top-left below standard info / speedometer area
        local x, y = 0.015, 0.72
        local size = 0.013
        local lineH = 0.018

        setTextAlignment(RenderText.ALIGN_LEFT)
        setTextBold(true)
        setTextColor(0.4, 0.9, 1.0, 1.0)
        renderText(x, y, size, string.format(
            "[MR Weather] Wetness: %.3f (Surface: %.3f | Subsoil: %.3f)",
            s.wetness, s.damp, s.subsoil
        ))

        setTextBold(false)
        if g_server ~= nil then
            if s.netRate > 0.0005 then
                setTextColor(0.45, 0.85, 1.0, 1.0)
            elseif s.netRate < -0.0005 then
                setTextColor(1.0, 0.78, 0.4, 1.0)
            else
                setTextColor(0.85, 0.85, 0.85, 1.0)
            end
            renderText(x, y - lineH, size, string.format(
                "Surf/h: %+.4f (+Wet: %.4f | +Dew: %.4f | -Dry: %.4f) | Sub/h: %+.5f",
                s.netRate, s.wetRate, s.dewRate, s.dryRate, s.subRate
            ))
        else
            setTextColor(0.8, 0.8, 0.8, 1.0)
            renderText(x, y - lineH, size, "Client mode (synced from server)")
        end

        local snowFall = getSnowFallScale(w)
        local hail = getHailFallScale(w)
        setTextColor(0.9, 0.9, 0.9, 1.0)
        renderText(x, y - lineH * 2, size, string.format(
            "Temp: %.1fC | Rain: %.2f | SnowF: %.2f | Hail: %.2f | SnowH: %.2fm | Wind: %.1fm/s | Cloud: %.0f%% | Sun: %s",
            temp, rain, snowFall, hail, snow, wind, cloud * 100, sun
        ))

        setTextColor(1, 1, 1, 1)
    end)
end
