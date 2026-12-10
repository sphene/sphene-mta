-----------------------------------
-- * Locals (for perfomance)
-----------------------------------

local vehicles = {}
local vehicleColorData = {}
local vehicleModelToId = {}
local vehicleIdToType = {}
local vehicleIdToClass = {}
local vehicleIdToPalettes = {}

local vehicleClassToIds = {}

-----------------------------------
-- * Variables
-----------------------------------

VehicleElement = {
    elementTable = vehicles
}

VehicleElement.__index = VehicleElement

-----------------------------------
-- * Functions
-----------------------------------

function VehicleElement:create(model)
    local mt = setmetatable({}, VehicleElement)

    VehicleElement.parent.create(mt)

    mt.model = model
    mt.spawned = false
    mt.color = {0, 0, 0, 0, 0, 0}
    mt.damageProof = false
    mt.assignedPath = false
    mt.assignedPathSpeed = 1
    mt.colorChanged = false
    mt.helicopterRotorSpeed = 0
    mt.paintjob = -1

    mt.trailerOf = false
    mt.trailer = false

    mt.seats = {}
    mt.doorRatios = {
        0, 0, 0, 0
    }

    mt.scheduledAdjustment = false

    mt.engineState = false

    for i=0, 3 do
        mt.seats[i] = false
    end

    Logger.debug('VEHICLE', 'Creating vehicle with model {} and ID {}', model, mt.id)

    return mt
end

function VehicleElement:spawn(x, y, z, rotX, rotY, rotZ)
    Logger.debug('VEHICLE', 'Spawning vehicle with model {} and ID {} at {} {} {} with rotation {} {} {}',
        self.model, self.id, x or 0, y or 0, z or 0, rotX or 0, rotY or 0, rotZ or 0)

    self.element = createVehicle(self.model, x or 0, y or 0, z or 0, rotX or 0, rotY or 0, rotZ or 0)

    setVehicleDamageProof(self.element, false)

    setElementDimension(self.element, getElementData(getElementParent(localPlayer), 'dimension'))

    self:setPosition(x or 0, y or 0, z or 0)
    self:setRotation(rotX or 0, rotY or 0, rotZ or 0)
    self:setInterior(getCameraInterior())

    self:setVelocity(0, 0, 0)
    self:setAngularVelocity(0, 0, 0)

    ElementManager.addElementHandle(self.element, self)

    addEventHandler("onClientElementStreamIn", self.element, VehicleElement.onStreamIn, false)

    if not self.element then
        Logger.error('VEHICLE', 'Failed to create vehicle with model {} and ID {}', self.model, self.id)
        Script.panic('Failed to create vehicle element with model '..tostring(self.model)..' and ID '..tostring(self.id))
        return
    end

    self.spawned = true
end

function VehicleElement:destroy()
    self.destroyed = true

    Logger.debug('VEHICLE', 'Destroying vehicle with ID {}', self.id)

    if (self.trailerOf ~= false) then
        self:detachTrailer()
    end

    if (self.trailer ~= false) then
        self.trailer:detachTrailer()
    end

    for _, actor in pairs(self.seats) do
        if (actor ~= false) then
            actor:removeFromVehicle()
        end
    end

    VehicleElement.parent.destroy(self)
end

function VehicleElement:setMatrix(matrix)
    VehicleElement.parent.setMatrix(self, matrix)
    self.scheduledAdjustment = false
end

function VehicleElement:setPosition(x, y, z, noOffset)
    VehicleElement.parent.setPosition(self, x, y, z)
    self.scheduledAdjustment = false

    if not noOffset and not self.assignedPath then
        self:adjustPosition()
    end
end

function VehicleElement:adjustPosition()
    -- The game puts trains on their track
    if getVehicleType(self.element) == 'Train' then
        return
    end

    local distanceCenter = getElementDistanceFromCentreOfMassToBaseOfModel(self.element)

    -- Schedule adjustment when it is streamed in, if not already
    if not self:isStreamedIn() or not distanceCenter or distanceCenter == 0 then
        self.scheduledAdjustment = true
        return
    end

    self.scheduledAdjustment = false

    local x, y, z = self:getPosition()

    enginePreloadWorldArea(x, y, z, 'collisions')

    if z <= World.SCRIPT_GROUND_Z_LIMIT then
        z = World.findGroundZForCoord(x, y)
    end

    -- TODO: Calculate the rotation on an inclined road similarly with front and back wheels.
    local matrix = self:getMatrix()
    matrix:setPosition(x, y, z + self:getHeightAboveRoad(distanceCenter))

    Logger.debug(string.upper(self:getType()), 'Putting element with model {} and ID {} down at {} {} {}', self:getModel(), self.id, x, y, z)

    -- Instead of setElementPosition, which delays vehicle placement for one frame,
    -- we use setElementMatrix, so vehicle is placed in the same frame.
    setElementMatrix(self.element, matrix)
    self:setVelocity(0, 0, 0)
    self:setAngularVelocity(0, 0, 0)
end

function VehicleElement:getHeightAboveRoad(distanceCenter)
    local vehicleType = getVehicleType(self.element)
    local handling = getVehicleHandling(self.element)

    if vehicleType == 'Boat' or vehicleType == 'Train' or not handling or handling.suspensionForceLevel <= 0 then
        return distanceCenter
    end

    local forceLevel = handling.suspensionForceLevel
    local suspensionTravel = handling.suspensionUpperLimit - handling.suspensionLowerLimit

    -- CMonsterTruck::SetupSuspensionLines (0x6C7FB0)
    if vehicleType == 'Monster Truck' then
        local _, _, wheelZ = getVehicleComponentPosition(self.element, 'wheel_lf_dummy', 'parent')
        local wheelRadius = getVehicleModelWheelSize(getElementModel(self.element), 'front_axle') * 0.5

        return (1 - 1 / (4 * forceLevel)) * suspensionTravel + wheelRadius
            - (wheelZ + handling.suspensionUpperLimit)
    end

    -- TODO: Trailers

    -- This formula is derived from CAutomobile::SetupSuspensionLines (0x6A65D0).
    -- Basically:
    --   (1) heightAboveRoad = (1 - 1 / (4 * forceLevel)) * (upper - lower) + wheelRadius - (wheelZ + upper)
    --   (2) distanceCenter = wheelRadius - wheelZ - lower
    -- Simplify (1) and insert (2), you'll come up with the following.
    return distanceCenter - suspensionTravel / (4 * forceLevel)
end

function VehicleElement:addComponent()

end

function VehicleElement:addUpgrade()

end

function VehicleElement:attachTrailer(attachToVehicle)
    if (self.trailerOf ~= false) then
        return false
    end

    Logger.debug('VEHICLE', 'Attaching trailer with ID {} to vehicle with ID {}', self.id, attachToVehicle.id)

    if (attachToVehicle.element and self.element) then
        attachTrailerToVehicle(attachToVehicle.element, self.element)
    end

    self.trailerOf = attachToVehicle
    attachToVehicle.trailer = self

    return true
end

function VehicleElement:detachTrailer()
    if (self.trailerOf == false) then
        return false
    end

    Logger.debug('VEHICLE', 'Detaching trailer with ID {} from vehicle with ID {}', self.id, self.trailerOf.id)

    if (self.trailerOf.element) then
        detachTrailerFromVehicle(self.element)
    end

    self.trailerOf.trailer = false
    self.trailerOf = false

    return true
end

function VehicleElement:blow(disableDamage)
    blowVehicle(self.element, not disableDamage)
end

function VehicleElement:setColor(r1, g1, b1, r2, g2, b2)
    Logger.debug('VEHICLE', 'Setting color of vehicle with ID {} to {} {} {} {} {} {}', self.id, r1, g1, b1, r2, g2, b2)

    self.colorChanged = true

    setVehicleColor(self.element, r1, g1, b1, r2, g2, b2)
end

function VehicleElement:setDamageProof(damageProof)
    setVehicleDamageProof(self.element, damageProof)
end

function VehicleElement:setPaintjob(paintjob)
    setVehiclePaintjob(self.element, paintjob)
end

function VehicleElement:setEngineState(state)
    setVehicleEngineState(self.element, state)
end

function VehicleElement:assignPath(pathId)
    if (not Carrec.isAvailable(pathId)) then
        return false
    end

    Logger.debug('VEHICLE', 'Assigning path {} to vehicle with ID {}', pathId, self.id)

    self.assignedPath = {
        pathId,           -- [1] path ID
        1,                -- [2] current node
        0,                -- [3] accumulated scaled time
        getTickCount()    -- [4] last update tick
    }

    return true
end

function VehicleElement:setAssignedPathSpeed(speed)
    self.assignedPathSpeed = speed
end

function VehicleElement:releaseFromPath()
    self.assignedPath = false
end

function VehicleElement:assignActorToSeat(actor, seat)
    if (self.seats[seat] == false) then
        Logger.debug('VEHICLE', 'Assigning actor {} to seat {}', actor:getId(), seat)
        self.seats[seat] = actor
        return true
    end

    return false
end

function VehicleElement:removeActorFromSeat(actor)
    for i=0, 3 do
        if (self.seats[i] == actor) then
            Logger.debug('VEHICLE', 'Removing actor {} from seat {}', actor:getId(), i)
            self.seats[i] = false
            return true
        end
    end

    return false
end

function VehicleElement:setHelicopterRotorSpeed(speed)
    setHelicopterRotorSpeed(self.element, speed)
end

function VehicleElement:setDoorOpenRatio(door, ratio, time)
    setVehicleDoorOpenRatio(self.element, door, ratio, time)
end

function VehicleElement:setAirResistance(multiplier)
    setVehicleHandling(self.element, "dragCoeff", multiplier)
end

function VehicleElement:getColor()
    return unpack(self.color)
end

function VehicleElement:getDriver()
    if getVehicleOccupants(self.element)[0] == nil then
        return false
    end

    return ElementManager.getElementByHandle(getVehicleOccupants(self.element)[0]) or false
end

function VehicleElement:getOccupants()
    local occupants = getVehicleOccupants(self.element) or {}

    for i=0, 3 do
        if (occupants[i] == nil) then
            occupants[i] = false
        else
            occupants[i] = ElementManager.getElementByHandle(occupants[i]) or false
        end
    end

    return occupants
end

function VehicleElement:getOccupantInSeat(seat)
    local occupants = getVehicleOccupants(self.element) or {}

    if occupants[seat] == nil then
        return false
    end

    return ElementManager.getElementByHandle(occupants[seat]) or false
end

VehicleElement.getOccupant = VehicleElement.getOccupantInSeat

function VehicleElement:getPassengerCount()
    local counter = 0

    for seat, _ in pairs(self:getOccupants()) do
        if (seat ~= 0) then
            counter = counter + 1
        end
    end

    return counter
end

function VehicleElement:getMaxPassengers()
    return getVehicleMaxPassengers(self.model)
end

function VehicleElement:getFreePassengerSeat()
    for seat = 1, self:getMaxPassengers() or 0 do
        if not self:getOccupantInSeat(seat) then
            return seat
        end
    end

    return false
end

function VehicleElement:getHeliRotorSpeed()
    return getHelicopterRotorSpeed(self.element)
end

function VehicleElement:getDoorOpenRatio(door)
    return getVehicleDoorOpenRatio(self.element, door)
end

function VehicleElement:getPaintjob()
    return getVehiclePaintjob(self.element)
end

function VehicleElement:isDamageProof()
    return isVehicleDamageProof(self.element)
end

function VehicleElement:isBlown()
    return self.destroyed or isVehicleBlown(self.element) or self:getHealth() <= 0
end

function VehicleElement:isStopped()
    local velX, velY, velZ = self:getVelocity()

    if (velX == 0 and velY == 0 and velZ == 0) then
        return true
    end

    return false
end

function VehicleElement:inAir()
    if (isVehicleWheelOnGround(self.element, "front_left") or
        isVehicleWheelOnGround(self.element, "front_right") or
        isVehicleWheelOnGround(self.element, "rear_left") or
        isVehicleWheelOnGround(self.element, "rear_right")) then
        return false
    end

    return true
end

function VehicleElement:isFlipped()
    local rx, ry = self:getRotation()

    if (rx > 90 and rx < 270) or (ry > 90 and ry < 270) then
        return true
    end

    return false
end

function VehicleElement:areWheelsTouchingGround()
    if (isVehicleWheelOnGround(self.element, "front_left") and
        isVehicleWheelOnGround(self.element, "front_right") and
        isVehicleWheelOnGround(self.element, "rear_left") and
        isVehicleWheelOnGround(self.element, "rear_right")) then
        return true
    end

    return false
end

function VehicleElement:isSeatTaken(seat)
    return self.seats[seat] ~= false
end

function VehicleElement:isPerformingWheelie()
    if VehicleElement.getTypeFromModel(self:getModel()) == 'bike' then
        return isVehicleOnGround(self.element) and isVehicleWheelOnGround(self.element, "rear_left") and isVehicleWheelOnGround(self.element, "rear_right")
    end

    return false
end

function VehicleElement:isPerformingStoppie()
    if VehicleElement.getTypeFromModel(self:getModel()) == 'bike' then
        return isVehicleOnGround(self.element) and isVehicleWheelOnGround(self.element, "front_left") and isVehicleWheelOnGround(self.element, "front_right")
    end

    return false
end

function VehicleElement:getAssignedPath()
    if (self.assignedPath == false) then
        return false
    end

    return self.assignedPath[1]
end

function VehicleElement:getEngineState()
    return getVehicleEngineState(self.element)
end

function VehicleElement:hasSpawned()
    return self.spawned
end

function VehicleElement:onPreFrame()
    VehicleElement.parent.onPreFrame(self)

    local assignedPath = self.assignedPath

    if (assignedPath ~= false) then
        local pathId = assignedPath[1]
        local carrecData = Carrec.get(pathId)

        if (carrecData ~= nil) then
            local currentNode = assignedPath[2]

            if (currentNode > #carrecData) then
                currentNode = #carrecData
            end

            -- Update accumulated scaled time based on actual frame delta and current speed
            local currentTick = getTickCount()
            local lastUpdateTick = assignedPath[4]
            local deltaTime = currentTick - lastUpdateTick
            local accumulatedScaledTime = assignedPath[3] + (deltaTime * self.assignedPathSpeed)

            assignedPath[3] = accumulatedScaledTime
            assignedPath[4] = currentTick

            for i=currentNode, #carrecData do
                local nodeData = carrecData[i]
                if nodeData.time > accumulatedScaledTime then
                    break
                end

                assignedPath[2] = i

                local velX, velY, velZ = nodeData.velX, nodeData.velY, nodeData.velZ
                local matrix = self:getMatrix()
                local right = Vector3(nodeData.rightX * 0.0078740157, nodeData.rightY * 0.0078740157,  nodeData.rightZ * 0.0078740157)
                local forward = Vector3(nodeData.topX * 0.0078740157, nodeData.topY * 0.0078740157, nodeData.topZ * 0.0078740157)
                local up = right:cross(forward)
                local gasPaddlePower = nodeData.gasPaddlePower
                local brakePaddlePower = nodeData.brakePaddlePower
                local steeringAngle = nodeData.steeringAngle
                local handbrakeUsed = nodeData.handbrakeUsed

                matrix:setPosition(nodeData.posX, nodeData.posY, nodeData.posZ)

                if (carrecData[i + 1] ~= nil) then
                    if (
                        nodeData.posX ~= carrecData[i + 1].posX or
                        nodeData.posY ~= carrecData[i + 1].posY or
                        nodeData.posZ ~= carrecData[i + 1].posZ
                    ) then
                        local progress = 1 / ((carrecData[i + 1].time - nodeData.time) / (accumulatedScaledTime - nodeData.time))

                        local nextRight = Vector3(carrecData[i + 1].rightX * 0.0078740157,
                            carrecData[i + 1].rightY * 0.0078740157,  carrecData[i + 1].rightZ * 0.0078740157)
                        local nextForward = Vector3(carrecData[i + 1].topX * 0.0078740157,
                            carrecData[i + 1].topY * 0.0078740157, carrecData[i + 1].topZ * 0.0078740157)
                        local nextUp = nextRight:cross(nextForward)

                        right = right + ((nextRight - right) * progress)
                        forward = forward + ((nextForward - forward) * progress)
                        up = up + ((nextUp - up) * progress)
                        gasPaddlePower = gasPaddlePower + ((carrecData[i + 1].gasPaddlePower - gasPaddlePower) * progress)
                        brakePaddlePower = brakePaddlePower + ((carrecData[i + 1].brakePaddlePower - brakePaddlePower) * progress)
                        steeringAngle = steeringAngle + ((carrecData[i + 1].steeringAngle - steeringAngle) * progress)

                        velX = velX + ((carrecData[i + 1].velX - velX) * progress)
                        velY = velY + ((carrecData[i + 1].velY - velY) * progress)
                        velZ = velZ + ((carrecData[i + 1].velZ - velZ) * progress)

                        matrix:setPosition(nodeData.posX + ((carrecData[i + 1].posX - nodeData.posX) * progress)
                        , nodeData.posY + ((carrecData[i + 1].posY - nodeData.posY) * progress)
                        , nodeData.posZ + ((carrecData[i + 1].posZ - nodeData.posZ) * progress))
                    end
                end

                local driver = self:getDriver()

                if (driver ~= false) then
                    driver:setAnalogControlState("accelerate", gasPaddlePower)
                    driver:setAnalogControlState("brake_reverse", brakePaddlePower)
                    driver:setAnalogControlState("vehicle_right", (1 / (45 / steeringAngle)))
                    driver:setControlState("handbrake", (handbrakeUsed == 1))
                end

                matrix:setRight(right)
                matrix:setUp(up)
                matrix:setForward(forward)

                self:setMatrix(matrix)
                self:setVelocity(velX, velY, velZ)
                -- SA zeroes the turn speed every frame
                self:setAngularVelocity(0, 0, 0)

                if (i == #carrecData) then
                    self:setCollisionsEnabled(true)
                    self:setVelocity(0, 0, 0)
                    self:setAngularVelocity(0, 0, 0)

                    self.assignedPath = false

                    driver = self:getDriver()

                    if (driver ~= false) then
                        driver:setAnalogControlState("accelerate", 0)
                        driver:setAnalogControlState("brake_reverse", 0)
                        driver:setAnalogControlState("vehicle_left", 0)
                        driver:setAnalogControlState("vehicle_right", 0)
                        driver:setControlState("handbrake", false)
                    end
                end
            end
        end

        if (self.trailerOf and self.trailerOf.element) then
            attachTrailerToVehicle(self.trailerOf.element, self.element)
        end
    end
end

function VehicleElement:getEntryPoint(entryPoint)
    local entryPoints = getVehicleEntryPoints(self)

    if not entryPoints then
        return false
    end

    return unpack(entryPoints[entryPoint + 1])
end

function VehicleElement:getVehicleType()
    return VehicleElement.getTypeFromModel(self:getModel())
end

function VehicleElement:getVehicleClass()
    return VehicleElement.getClassFromModel(self:getModel())
end

function VehicleElement:getDebugParameters()
    local vehicleName = getVehicleNameFromModel(self.model) or "Unknown"

    return {
        Color = tocolor(247, 92, 92, 255),
        Title = vehicleName.." ("..self:getType()..":"..self:getId()..")",
        { 'Position', string.format("x: %.2f, y: %.2f, z: %.2f", self:getPosition()) },
        { 'Rotation', string.format("rx: %.2f, ry: %.2f, rz: %.2f", self:getRotation()) },
    }
end

function VehicleElement:getType()
    return 'vehicle'
end

function VehicleElement.loadData(dataPath)
    if (dataPath:sub(-1) == '/') then
        dataPath = dataPath:sub(1, -2)
    end

    VehicleElement.loadIDEData(dataPath..'/data/vehicles.ide')
    VehicleElement.loadColorData(dataPath..'/data/carcols.dat')
end

function VehicleElement.loadColorData(path)
    local data = Loader.tryLoadCached(path)

    if (data == false) then
        if (File.exists(path)) then
            local colorFile = File.open(path, true)

            if (colorFile) then
                Logger.info('VEHICLE', 'Loading color data...')

                local buffer = ""
                local inColorSection = false
                local inCarSection = false
                local inComment = false

                while (not colorFile:isEOF()) do
                    local char = colorFile:read(1)

                    if (char == '\n') then
                        inComment = false
                        buffer = buffer:gsub(" *(.+) *", "%1")

                        if (buffer == "col") then
                            inColorSection = true
                        elseif (buffer == 'car') then
                            inCarSection = true
                        elseif (buffer == "end") then
                            if (inColorSection) then
                                inColorSection = false
                            elseif (inCarSection) then
                                inCarSection = false
                            end
                        elseif (inColorSection) then
                            local spl = split(buffer, ",")

                            if (#spl == 3) then
                                Logger.debug('VEHICLE', 'Color loaded: {}', buffer)

                                vehicleColorData[#vehicleColorData + 1] = {
                                    ["r"] = tonumber(spl[1]),
                                    ["g"] = tonumber(spl[2]),
                                    ["b"] = tonumber(spl[3])
                                }
                            end
                        elseif (inCarSection) then
                            local spl = split(buffer, ",")

                            if (#spl > 1) then
                                local model = spl[1]
                                local modelId = vehicleModelToId[model]

                                if (modelId) then
                                    local variants = {}

                                    for i=2, #spl, 2 do
                                        if (spl[i] and spl[i + 1]) then
                                            local primaryColor = tonumber(spl[i])
                                            local secondaryColor = tonumber(spl[i + 1])

                                            if (primaryColor and secondaryColor) then
                                                variants[#variants + 1] = {
                                                    ["primary"] = primaryColor,
                                                    ["secondary"] = secondaryColor
                                                }

                                                Logger.debug('VEHICLE', 'Color variant loaded: {} {} for model {}', primaryColor, secondaryColor, model)
                                            end
                                        end

                                        Loader.yieldIfRequired()
                                    end

                                    vehicleIdToPalettes[modelId] = variants

                                    Logger.debug('VEHICLE', 'Loaded {} color variant(s) for model {}', #variants, model)
                                end
                            end
                        end

                        buffer = ""
                    elseif (char ~= '\r') then
                        if (inComment == false) then
                            if (char == "#") then
                                inComment = true
                            else
                                buffer = buffer..char
                            end
                        end
                    end

                    Loader.yieldIfRequired()
                end

                colorFile:close()
            end
        end

        Loader.saveToCache(path, {
            colorData = vehicleColorData,
            idToPalettes = vehicleIdToPalettes
        })
    else
        vehicleColorData = {}
        vehicleIdToPalettes = {}

        for key, value in pairs(data.colorData) do
            vehicleColorData[tonumber(key)] = value
        end

        for key, value in pairs(data.idToPalettes) do
            vehicleIdToPalettes[tonumber(key)] = value
        end

        Logger.info('VEHICLE', 'Loaded color data from cache...')
    end
end

function VehicleElement.loadIDEData(path)
    local data = Loader.tryLoadCached(path)

    if (data == false) then
        if (File.exists(path)) then
            local vehiclesFile = File.open(path, true)

            if (vehiclesFile) then
                Logger.info('VEHICLE', 'Loading vehicles IDE data...')

                local buffer = ""
                local inCarsSection = false

                while (not vehiclesFile:isEOF()) do
                    local char = vehiclesFile:read(1)

                    if (char == '\n') then
                        inComment = false
                        buffer = buffer:gsub(" *(.+) *", "%1")

                        if (buffer == "cars") then
                            inCarsSection = true
                        elseif (buffer == "end") then
                            if (inCarsSection) then
                                inCarsSection = false
                            end
                        elseif (inCarsSection) then
                            local spl = split(buffer, ",")

                            if (#spl >= 8) then
                                local modelId = tonumber(spl[1])
                                local modelName = spl[2]:gsub('[ %\t]', '')
                                local vehicleType = spl[4]:gsub('[ %\t]', '')
                                local vehicleClass = spl[8]:gsub('[ %\t]', '')

                                if (modelId and modelName and vehicleType) then
                                    Logger.debug('VEHICLE', 'IDE Data loaded: ID: {}, Model: {}, Type: {}, Class: {}', modelId, modelName, vehicleType, vehicleClass)

                                    vehicleModelToId[modelName] = modelId
                                    vehicleIdToType[modelId] = vehicleType
                                    vehicleIdToClass[modelId] = vehicleClass

                                    if (vehicleClassToIds[vehicleClass] == nil) then
                                        vehicleClassToIds[vehicleClass] = {}
                                    end

                                    vehicleClassToIds[vehicleClass][#vehicleClassToIds[vehicleClass] + 1] = modelId
                                end
                            end
                        end

                        buffer = ""
                    elseif (char ~= '\r') then
                        if (inComment == false) then
                            if (char == "#") then
                                inComment = true
                            else
                                buffer = buffer..char
                            end
                        end
                    end

                    Loader.yieldIfRequired()
                end

                vehiclesFile:close()
            end
        end

        Loader.saveToCache(path, {
            modelToId = vehicleModelToId,
            idToType = vehicleIdToType,
            idToClass = vehicleIdToClass,
            classToIds = vehicleClassToIds
        })
    else
        vehicleModelToId = data.modelToId
        vehicleIdToType = {}
        vehicleIdToClass = {}
        vehicleClassToIds = data.classToIds

        for key, value in pairs(data.idToType) do
            vehicleIdToType[tonumber(key)] = value
        end

        for key, value in pairs(data.idToClass) do
            vehicleIdToClass[tonumber(key)] = value
        end

        Logger.info('VEHICLE', 'Loaded IDE data from cache...')
    end
end

function VehicleElement.getColorFromPalette(palette)
    return vehicleColorData[palette + 1] or false
end

function VehicleElement.getTypeFromModel(model)
    return vehicleIdToType[model] or 'car'
end

function VehicleElement.getClassFromModel(model)
    if (model == 596
        or model == 598
        or model == 599
        or model == 597
        or model == 490
        or model == 427
        or model == 528
        or model == 432) then
        return 'police_car'
    end

    return vehicleIdToClass[model] or 'car'
end

Core.mergeInto(VehicleElement, ElementWrapper)

-----------------------------------
-- * Events
-----------------------------------

function VehicleElement.onStreamIn()
    local vehicle = ElementManager.getElementByHandle(source)

    if not vehicle then
        return
    end

    if vehicle.scheduledAdjustment then
        vehicle:adjustPosition()
    end
end
