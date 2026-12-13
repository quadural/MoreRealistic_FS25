function Shovel:mrGetDischargeNodeEmptyFactor(superFunc, superFunc0, dischargeNode)
    local result = superFunc(self, superFunc0, dischargeNode)

    if self.getFillUnitFillLevelPercentage~=nil and dischargeNode.fillUnitIndex~=nil then
        result = result * (0.5 + 1.5*self:getFillUnitFillLevelPercentage(dischargeNode.fillUnitIndex))
    end
    return result
end
 Shovel.getDischargeNodeEmptyFactor = Utils.overwrittenFunction(Shovel.getDischargeNodeEmptyFactor, Shovel.mrGetDischargeNodeEmptyFactor)






function Shovel.mrGetShovelNodeIsActive(self, superFunc, shovelNode)
    local isActive = true

    if shovelNode.needsMovement then
        local x, y, z = getWorldTranslation(shovelNode.node)
        local _, _, dz = worldToLocal(shovelNode.node, shovelNode.lastPosition[1], shovelNode.lastPosition[2], shovelNode.lastPosition[3])

        -- g_physicsDt is in milliseconds; convert to seconds
        local dtSeconds = (g_physicsDt or 16.666) * 0.001
        -- -dz is positive when moving forward along local +Z; result is in m/s
        local forwardSpeed = -dz / math.max(dtSeconds, 0.0001)

        shovelNode.lastPosition[1] = x
        shovelNode.lastPosition[2] = y
        shovelNode.lastPosition[3] = z

        -- Active when moving forward faster than 0.1 m/s (~0.36 km/h)
        if forwardSpeed<0.1 then
            return false
        else
            isActive = true --useless, only for debug point
        end

    end

    if shovelNode.maxPickupAngle ~= nil then
        local _, dy, _ = localDirectionToWorld(shovelNode.node, 0, 0, 1)
        dy = math.min(1, math.max(-1, dy))
        local angle = math.acos(dy)
        if angle > shovelNode.maxPickupAngle then
            return false
        end
    end

    if shovelNode.needsAttacherVehicle then
        if self.getAttacherVehicle ~= nil and self:getAttacherVehicle() == nil then
            return false
        end
    end

    return isActive
end

-- Hook into the base-game Shovel specialization globally
Shovel.getShovelNodeIsActive = Utils.overwrittenFunction(Shovel.getShovelNodeIsActive, Shovel.mrGetShovelNodeIsActive)



function Shovel:onUpdateTick(dt, isActiveForInput, isActiveForInputIgnoreSelection, isSelected)
    local spec = self.spec_shovel

    if self.isServer then
        local validPickupFillType = FillType.UNKNOWN
        for _, shovelNode in pairs(spec.shovelNodes) do
            if self:getShovelNodeIsActive(shovelNode) then
                local fillLevel = self:getFillUnitFillLevel(shovelNode.fillUnitIndex)
                local capacity = self:getFillUnitCapacity(shovelNode.fillUnitIndex)

                local freeCapacity = math.huge
                if not shovelNode.ignoreFillLevel then
                    -- use the getFillUnitFreeCapacity if it's lower as the default free capacity
                    -- this can be the case if the weight limit stops the shovel from getting full
                    freeCapacity = math.min(capacity - fillLevel, self:getFillUnitFreeCapacity(shovelNode.fillUnitIndex))
                end
                freeCapacity = math.min(freeCapacity, shovelNode.fillLitersPerSecond * dt)
                if freeCapacity > 0 then
                    local pickupFillType = self:getFillUnitFillType(shovelNode.fillUnitIndex)
                    if fillLevel / capacity < self:getFillTypeChangeThreshold() then
                        pickupFillType = FillType.UNKNOWN
                    end
                    local minValidLiter = g_densityMapHeightManager:getMinValidLiterValue(pickupFillType) or 0
                    local sx,sy,sz = localToWorld(shovelNode.node, -shovelNode.width * 0.5, shovelNode.yOffset, shovelNode.zOffset)
                    local ex,ey,ez = localToWorld(shovelNode.node, shovelNode.width * 0.5, shovelNode.yOffset, shovelNode.zOffset)
                    local innerRadius = shovelNode.length
                    local radius = nil

                    if self:getCanShovelAtPosition(shovelNode) then
                        if pickupFillType == FillType.UNKNOWN or spec.ignoreFillUnitFillType then
                            pickupFillType = DensityMapHeightUtil.getFillTypeAtLine(sx,sy,sz, ex,ey,ez, innerRadius)
                        end

                        if pickupFillType ~= FillType.UNKNOWN and self:getFillUnitSupportsFillType(shovelNode.fillUnitIndex, pickupFillType) and self:getFillUnitAllowsFillType(shovelNode.fillUnitIndex, pickupFillType) then
                            local fillDelta, lineOffset = DensityMapHeightUtil.tipToGroundAroundLine(self, -freeCapacity - minValidLiter, pickupFillType, sx,sy,sz, ex,ey,ez, innerRadius, radius, shovelNode.lineOffset, true, nil)
                            shovelNode.lineOffset = lineOffset






                            if fillDelta == 0 then
                                local backDepth = 0.20
                                -- Check available liters across the maximum 4th-step footprint (80% width, -0.20m to +0.60m)
                                local maxHalfW = shovelNode.width * 0.40 -- 80% total width
                                local maxFwdDepth = 0.80 - backDepth     -- +0.60m forward (0.80m total length)
                                local checkSx, _, checkSz = localToWorld(shovelNode.node, -maxHalfW, shovelNode.yOffset, shovelNode.zOffset - backDepth)
                                local checkEx, _, checkEz = localToWorld(shovelNode.node,  maxHalfW, shovelNode.yOffset, shovelNode.zOffset - backDepth)
                                local checkHx, _, checkHz = localToWorld(shovelNode.node, -maxHalfW, shovelNode.yOffset, shovelNode.zOffset + maxFwdDepth)

                                local availableLiters = DensityMapHeightUtil.getFillLevelAtArea(pickupFillType, checkSx, checkSz, checkEx, checkEz, checkHx, checkHz)

                                if availableLiters > 0 then
                                    -- Check actual top Y surface of the heap 10cm in front of the fork edge (left, middle, right)
                                    local fwdSx, fwdSy, fwdSz = localToWorld(shovelNode.node, -shovelNode.width * 0.5, shovelNode.yOffset, shovelNode.zOffset + 0.10)
                                    local fwdMx, fwdMy, fwdMz = localToWorld(shovelNode.node, 0,                      shovelNode.yOffset, shovelNode.zOffset + 0.10)
                                    local fwdEx, fwdEy, fwdEz = localToWorld(shovelNode.node,  shovelNode.width * 0.5, shovelNode.yOffset, shovelNode.zOffset + 0.10)

                                    local topYStart = DensityMapHeightUtil.getHeightAtWorldPos(fwdSx, fwdSy, fwdSz)
                                    local topYMid   = DensityMapHeightUtil.getHeightAtWorldPos(fwdMx, fwdMy, fwdMz)
                                    local topYEnd   = DensityMapHeightUtil.getHeightAtWorldPos(fwdEx, fwdEy, fwdEz)
                                    local heapTopY  = math.max(topYStart, topYMid, topYEnd)

                                    local shovelEdgeY = math.min(sy, ey)
                                    local verticalGap = shovelEdgeY - heapTopY

                                    -- Only trigger when the forks are physically touching or submerged inside the pile
                                    if verticalGap <= 0 then
                                        -- Wider measurement box (+1.5m margin) so zero snapped edge liters are ever lost
                                        local margin = 1.5
                                        local mSx, _, mSz = localToWorld(shovelNode.node, -shovelNode.width * 0.5 - margin, shovelNode.yOffset, shovelNode.zOffset - margin)
                                        local mEx, _, mEz = localToWorld(shovelNode.node,  shovelNode.width * 0.5 + margin, shovelNode.yOffset, shovelNode.zOffset - margin)
                                        local mHx, _, mHz = localToWorld(shovelNode.node, -shovelNode.width * 0.5 - margin, shovelNode.yOffset, shovelNode.zOffset + margin)

                                        local beforeLiters = DensityMapHeightUtil.getFillLevelAtArea(pickupFillType, mSx, mSz, mEx, mEz, mHx, mHz)
                                        local afterLiters = beforeLiters

                                        -- 4-step expansion: (50%, 0.5m) -> (60%, 0.6m) -> (70%, 0.7m) -> (80%, 0.8m)
                                        for step = 0, 3 do
                                            local widthRatio  = 0.50 + (step * 0.10)
                                            local totalLength = 0.50 + (step * 0.10)
                                            local halfW       = shovelNode.width * (widthRatio * 0.5)
                                            local fwdDepth    = totalLength - backDepth

                                            local stepSx, _, stepSz = localToWorld(shovelNode.node, -halfW, shovelNode.yOffset, shovelNode.zOffset - backDepth)
                                            local stepEx, _, stepEz = localToWorld(shovelNode.node,  halfW, shovelNode.yOffset, shovelNode.zOffset - backDepth)
                                            local stepHx, _, stepHz = localToWorld(shovelNode.node, -halfW, shovelNode.yOffset, shovelNode.zOffset + fwdDepth)

                                            DensityMapHeightUtil.removeFromGroundByArea(stepSx, stepSz, stepEx, stepEz, stepHx, stepHz, pickupFillType)
                                            afterLiters = DensityMapHeightUtil.getFillLevelAtArea(pickupFillType, mSx, mSz, mEx, mEz, mHx, mHz)

                                            if afterLiters < beforeLiters then
                                                break
                                            end
                                        end

                                        local removedLiters = math.max(0, beforeLiters - afterLiters)
                                        if removedLiters > 0 then
                                            fillDelta = -removedLiters
                                        end
                                    end
                                end
                            end




                            if not shovelNode.ignoreFillLevel and -fillDelta > freeCapacity then
                                self:setFillUnitCapacity(shovelNode.fillUnitIndex, fillLevel - fillDelta)
                                shovelNode.capacityChanged = true
                            end

                            if fillDelta < 0 then
                                local loadInfo = self:getFillVolumeLoadInfo(shovelNode.loadInfoIndex)
                                self:addFillUnitFillLevel(self:getOwnerFarmId(), shovelNode.fillUnitIndex, -fillDelta, pickupFillType, ToolType.UNDEFINED, loadInfo)
                                validPickupFillType = pickupFillType

                                -- call fill level changed callack to inform bunker silo about change
                                self:notifiyBunkerSilo(fillDelta, pickupFillType, (sx+ex) * 0.5, (sy+ey) * 0.5, (sz+ez) * 0.5)
                            end
                        end
                    end
                end
            elseif shovelNode.resetFillLevel then
                local fillLevel = self:getFillUnitFillLevel(shovelNode.fillUnitIndex)
                if fillLevel > 0 then
                    self:addFillUnitFillLevel(self:getOwnerFarmId(), shovelNode.fillUnitIndex, -fillLevel, self:getFillUnitFillType(shovelNode.fillUnitIndex), ToolType.UNDEFINED)
                end
            end

            if shovelNode.allowsSmoothing then
                local _,dy,_ = localDirectionToWorld(shovelNode.node, 0, 0, 1)
                local angle = math.acos(dy)
                if angle > shovelNode.maxPickupAngle then
                    local smoothAmount = 0
                    if self.lastSpeedReal > 0.0002 then -- start smoothing if driving faster than 0.7km/h
                        smoothAmount = spec.smoothAccumulation + math.max(self.lastMovedDistance * 0.5, 0.0003*dt) -- smooth 1.2m per meter driving or at least 0.3m/s
                        local rounded = DensityMapHeightUtil.getRoundedHeightValue(smoothAmount)
                        spec.smoothAccumulation = smoothAmount - rounded
                    else
                        spec.smoothAccumulation = 0
                    end

                    if smoothAmount > 0 then
                        DensityMapHeightUtil.smoothAroundLine(shovelNode.node, shovelNode.width, shovelNode.smoothGroundRadius, shovelNode.smoothOverlap, smoothAmount, true)
                    end
                end
            end
        end

        if validPickupFillType == FillType.UNKNOWN then
            spec.fillEffectTime = spec.fillEffectTime - dt
            if spec.fillEffectTime > 0 then
                validPickupFillType = spec.loadingFillType
            end
        else
            spec.fillEffectTime = 500
        end

        if spec.loadingFillType ~= validPickupFillType then
            spec.loadingFillType = validPickupFillType
            self:raiseDirtyFlags(spec.effectDirtyFlag)
        end
    end

    if self.isClient then
        if spec.loadingFillType ~= FillType.UNKNOWN then
            g_effectManager:setEffectTypeInfo(spec.fillEffects, spec.loadingFillType)
            g_effectManager:startEffects(spec.fillEffects)
        else
            g_effectManager:stopEffects(spec.fillEffects)
        end
    end
end