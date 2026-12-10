-----------------------------------
-- * Locals
-----------------------------------

local screenWidth, _ = guiGetScreenSize()

local _nextOpcode = false
local _getTickCount = false
local _recording = false
local _threadRun = false

local ctrlHold = false
local threadsFile = false
local tickDifference = 0
local pauseTickStart = 0
local pauseData = {}
local frameCount = 1

local frames = {}
local elements = {}

local previewElements = {}

local cameraTarget = false

-----------------------------------
-- * Variables
-----------------------------------

Debug = {}
Debug.__index = Debug

Debug.paused = false
Debug.stepFrame = false
Debug.loaded = false
Debug.infoShowing = true

-----------------------------------
-- * Functions
-----------------------------------

function Debug.start()
    addEventHandler('onClientKey', root, Debug.onKey)

    _getTickCount = getTickCount
    getTickCount = Debug.getTickCount

    Debug.loaded = true

    Console.setup()
end

function Debug.scriptLoaded()
    if (_nextOpcode ~= false) then
        return
    end

    if (Script.nextOpcode) then
        _nextOpcode = Script.nextOpcode
        Script.nextOpcode = Debug.nextOpcode
    end

    if (Thread.run) then
        _threadRun = Thread.run
        Thread.run = Debug.onThreadRun
    end
end

function Debug.stop()
    removeEventHandler('onClientKey', root, Debug.onKey)

    Debug.stopRecord()

    getTickCount = _getTickCount

    if (_nextOpcode) then
        Script.nextOpcode = _nextOpcode
        _nextOpcode = false
    end

    if (_threadRun) then
        Thread.run = _threadRun
        _threadRun = false
    end

    Debug.loaded = false
end

function Debug.record()
    if (_recording) then
        return
    end

    _recording = true

    frames = {}
    frameCount = 1

    Debug.setupFrameData(frameCount)

    Overlay.triggerEvent('onDebugStatusUpdate', { recording = _recording })

    local dateTime = getRealTime()
    local filePath = string.format('%04d-%02d-%02d_%02d-%02d-%02d',
        dateTime.year + 1900,
        dateTime.month + 1,
        dateTime.monthday,
        dateTime.hour,
        dateTime.minute,
        dateTime.second
    )

    local realFilePath = filePath
    local index = 1

    while (fileExists(realFilePath..'.spt')) do
        index = index + 1
        realFilePath = filePath..'_'..index
    end

    threadsFile = fileCreate(realFilePath..'.spt')
end

function Debug.stopRecord()
    if (not _nextOpcode or not _recording) then
        return
    end

    Thread.newFrameCallback = false

    fileClose(threadsFile)

    _recording = false

    Overlay.triggerEvent('onDebugStatusUpdate', { recording = _recording })
    Debug.pause()
end

function Debug.onThreadRun()
    if not _threadRun or not Thread.threadTable then
        return
    end

    _threadRun()

    local frame = frames[frameCount]

    if not frame then
        return
    end

    for _, vehicle in pairs(VehicleElement:all()) do
        local model = vehicle:getModel()

        if model > -1 then
            frame.elements[vehicle.id] = {
                type = 'vehicle',
                model = model,
                position = { vehicle:getPosition() },
                rotation = { vehicle:getRotation() },
            }
        end
    end

    for _, actor in pairs(ActorElement:all()) do
        local model = actor:getModel()

        if type(model) == 'number' and model > -1 then
            frame.elements[actor.id] = {
                type = 'actor',
                model = model,
                position = { actor:getPosition() },
                rotation = { actor:getRotation() },
                animation = { actor:getAnimation() },
            }
        end
    end

    frameCount = frameCount + 1

    Debug.setupFrameData(frameCount)
end

function Debug.setupFrameData(frame)
    frames[frame] = {
        elements = {}
    }
end

function Debug.prettifyTable(tbl)
    if tbl.getId == nil or tbl.getType == nil then
        return tbl
    end

    return string.upper(tbl:getType())..":"..tbl:getId()
end

function Debug.nextOpcode()
    if not _nextOpcode then
        return
    end

    if (not _recording) then
        return _nextOpcode()
    end

    if (not _nextOpcode) then
        return
    end

    local currentThread = Thread.currentThread
    local position = currentThread.position

    if (position == nil or Script.getMainOffset() == nil) then
        _nextOpcode()

        return true
    end

    local opcode = Script.getOptimizedScript()[(position - Script.getMainOffset()) + 1]

    --[[if (opcode and opcode.debug.paramString) then
        local parameters = {}

        for i, param in ipairs(opcode.debug.paramString()) do
            local opcodeParam = opcode.debug.paramsData[i]

            if (type(opcodeParam.value) == 'string') then
                parameters[i] = {
                    type = 'string',
                    value = opcodeParam.value,
                }
            else
                parameters[i] = {
                    type = 'number',
                    value = param,
                }
            end
        end

        local opcodeData = {
            thread = currentThread.name,
            frame = frameCount,
            opcode = opcode.opcode,
            example = opcode.debug.example,
            parameters = parameters,
        }

        if (threadsFile) then
            fileWrite(threadsFile, toJSON(opcodeData, false, 'spaces').."\n")
        end
    end]]

    if (opcode and opcode.debug.paramString) then
        local opcodeString = opcode.debug.example

        if opcode.opcode == 0x00D6 then
            local ifParamCount = opcode.debug.paramsData[1] or {
                value = 0,
            }

            ifParamCount = ifParamCount.value or 0

            if ifParamCount == 0 then
                opcodeString = 'if'
            elseif ifParamCount < 8 then
                opcodeString = 'if and'
            else
                opcodeString = 'if or'
            end
        else
            for i, param in ipairs(opcode.debug.paramString()) do
                local opcodeParam = opcode.debug.paramsData[i]

                if type(param) == 'table' then
                    param = Debug.prettifyTable(param)
                end

                if (type(opcodeParam.value) == "table" and opcodeParam.value.pointer ~= nil) then
                    if ((opcodeParam.value.type or -1) == 0) then
                        if (opcodeParam.value.pointer < 0) then
                            param = '$'..(-opcodeParam.value.pointer)..'('..tostring(param)..')'
                        else
                            param = '$'..opcodeParam.value.pointer..'('..tostring(param)..')'
                        end
                    else
                        param = opcodeParam.value.pointer..'@('..tostring(param)..')'
                    end
                elseif (type(opcodeParam.value) == "table" and opcodeParam.value.index ~= nil) then
                    local indexParam

                    if (opcodeParam.value.flags >= 0 and opcodeParam.value.flags <= 0x3) then
                        indexParam = opcodeParam.value.index.."@"
                    elseif (opcodeParam.value.flags >= 0x80 and opcodeParam.value.flags <= 0x83) then
                        if (opcodeParam.value.index < 0) then
                            indexParam = "$"..(-opcodeParam.value.index)
                        else
                            indexParam = "$"..opcodeParam.value.index
                        end
                    else
                        indexParam = opcodeParam.value.index
                    end

                    if ((opcodeParam.value.type or -1) == 0) then
                        if (opcodeParam.value.offset < 0) then
                            param = '$'..(-opcodeParam.value.offset)..'['..indexParam..']('..tostring(param)..')'
                        else
                            param = '$'..opcodeParam.value.offset..'['..indexParam..']('..tostring(param)..')'
                        end
                    else
                        param = opcodeParam.value.offset..'@['..indexParam..']('..tostring(param)..')'
                    end
                elseif (type(opcodeParam.value) == 'string') then
                    param = '\''..opcodeParam.value..'\''
                elseif (type(opcodeParam.value) == 'number') then
                    if (currentThread:isMissionThread() or currentThread:isExternalScript()) then
                        opcodeString = opcodeString:gsub('${pointer.'..i..'}', '@'..currentThread.name..'_'..(-param))
                    else
                        opcodeString = opcodeString:gsub('${pointer.'..i..'}', '@'..currentThread.name..'_'..(param - currentThread.startPosition))
                    end

                    opcodeString = opcodeString:gsub('${object.'..i..'}', '#'..(Script.objectsById[math.abs(opcodeParam.value - 1)] or 'UNKNOWN'))
                end

                opcodeString = opcodeString:gsub('${'..i..'}', param)
            end
        end

        local _partiallyImplemented = Script.setOpcodePartiallyImplemented
        local _unimplemented = Script.setOpcodeUnimplemented

        local implementationStatus = 0

        Script.setOpcodePartiallyImplemented = function()
            implementationStatus = 1
            return _partiallyImplemented()
        end

        Script.setOpcodeUnimplemented = function()
            implementationStatus = 2
            return _unimplemented()
        end

        local status, err = pcall(_nextOpcode)
        local offset = position - Script.getMainOffset()

        if currentThread:isMissionThread() or currentThread:isExternalScript() then
            offset = position - currentThread.startPosition
        elseif currentThread.startPosition > Script.getMainOffset() then
            offset = position - currentThread.startPosition
        end

        local resultLine = "["..(currentThread.name or 'UNKNOWN').."_"..offset.."]: "

        if (#Thread.currentThread.ifData["paramData"] > 0) then
            local result = Thread.currentThread.ifData["paramData"][#Thread.currentThread.ifData["paramData"]]
            resultLine = "  "..resultLine

            if result ~= nil then
                resultLine = resultLine.."(return: "..tostring(result)..") "
            end

            if opcode.negated then
                opcodeString = "NOT "..opcodeString
            end
        end

        Script.setOpcodePartiallyImplemented = _partiallyImplemented
        Script.setOpcodeUnimplemented = _unimplemented

        if (implementationStatus == 1) then
            resultLine = resultLine.."(PARTIALLY IMPLEMENTED) "
        elseif (implementationStatus == 2) then
            resultLine = resultLine.."(UNIMPLEMENTED) "
        end

        if not status then
            resultLine = "(ERROR) "..resultLine
        end

        --if Thread.currentThread:getName() == 'DESERT9' then
            fileWrite(threadsFile, resultLine..string.format("%.4X", opcode.opcode)..": "..opcodeString.."\n")
        --end

        if not status then
            Logger.error('DEBUG', 'Error occurred while executing opcode: '..tostring(err))
            Script.panic(err)

            return false
        end

        return true
    end

    return _nextOpcode()
end

function Debug.pause()
    if (Debug.paused) then
        return
    end

    Logger.info('DEBUG', 'Pausing')

    pauseTickStart = _getTickCount()

    pauseData.functions = {
        Game = {
            render = Game.render,
            preRender = Game.preRender,
            hudRender = Game.hudRender,
        },
        Script = {
            nextOpcode = Script.nextOpcode,
        },
    }

    Game.removeEvents()

    for className, functions in pairs(pauseData.functions) do
        for name, func in pairs(functions) do
            _G[className][name] = function() end
        end
    end

    elements = {}

    for _, element in ipairs(getElementsByType('vehicle')) do
        elements[#elements + 1] = {
            element = element,
            frozen = isElementFrozen(element),
            collisionsEnabled = getElementCollisionsEnabled(element),
            velocity = { getElementVelocity(element) },
            turnVelocity = { getElementAngularVelocity(element) },
            position = { getElementPosition(element) },
            rotation = { getElementRotation(element) },
        }

        setElementFrozen(element, true)
    end

    for _, element in ipairs(getElementsByType('actor')) do
        elements[#elements + 1] = {
            element = element,
            frozen = isElementFrozen(element),
            collisionsEnabled = getElementCollisionsEnabled(element),
            velocity = { getElementVelocity(element) },
            turnVelocity = { getElementAngularVelocity(element) },
            position = { getElementPosition(element) },
            rotation = { getElementRotation(element) },
        }

        setElementFrozen(element, true)
    end

    Debug.paused = true

    addEventHandler("onClientPreRender", getRootElement(resourceRoot), Debug.preRender)
    addEventHandler("onClientHUDRender", getRootElement(resourceRoot), Debug.hudRender)
    addEventHandler("onClientRender", getRootElement(resourceRoot), Debug.render)

    cameraTarget = getCameraTarget()

    Freecam.enable()

    Logger.debug('DEBUG', 'Pausing')

    Overlay.triggerEvent('onDebugStatusUpdate', { paused = Debug.paused })
end

function Debug.resume()
    if (not Debug.paused) then
        return
    end

    Logger.info('DEBUG', 'Resuming')

    Freecam.disable()

    removeEventHandler("onClientPreRender", getRootElement(resourceRoot), Debug.preRender)
    removeEventHandler("onClientHUDRender", getRootElement(resourceRoot), Debug.hudRender)
    removeEventHandler("onClientRender", getRootElement(resourceRoot), Debug.render)

    Logger.debug('DEBUG', 'Resuming')
    tickDifference = tickDifference + (_getTickCount() - pauseTickStart)

    for className, functions in pairs(pauseData.functions) do
        for name, func in pairs(functions) do
            _G[className][name] = func
        end
    end

    Game.createEvents()

    for _, element in ipairs(elements) do
        setElementFrozen(element.element, element.frozen)
        setElementCollisionsEnabled(element.element, element.collisionsEnabled)
        setElementVelocity(element.element, unpack(element.velocity))
        setElementAngularVelocity(element.element, unpack(element.turnVelocity))
        setElementPosition(element.element, unpack(element.position))
        setElementRotation(element.element, unpack(element.rotation))
    end

    elements = {}

    setCameraTarget(cameraTarget)

    Debug.paused = false

    Overlay.triggerEvent('onDebugStatusUpdate', { paused = Debug.paused })
end

function Debug.render()
    if (Debug.infoShowing and not _recording) then
        if (TrafficArea) then
            --TrafficArea.debugRenderVehiclePaths()
            --TrafficArea.debugRenderPedPaths()
            --TrafficArea.debugRenderNaviNodes()
        end

        local cameraX, cameraY, cameraZ = getCameraMatrix()
        local player = PlayerElement.getLocalPlayer()

        if player then
            Debug.debugElementRender(player)
        end

        for _, vehicle in pairs(VehicleElement:all()) do
            if (getDistanceBetweenPoints3D(cameraX, cameraY, cameraZ, vehicle:getPosition()) or 999999) < 80 then
                Debug.debugElementRender(vehicle)
            end
        end

        for _, actor in pairs(ActorElement:all()) do
            if (getDistanceBetweenPoints3D(cameraX, cameraY, cameraZ, actor:getPosition()) or 999999) < 80 then
                Debug.debugElementRender(actor)
            end
        end

        for _, object in pairs(ObjectElement:all()) do
            if (getDistanceBetweenPoints3D(cameraX, cameraY, cameraZ, object:getPosition()) or 999999) < 80 then
                Debug.debugElementRender(object)
            end
        end

        for _, pickup in pairs(PickupElement:all()) do
            if (getDistanceBetweenPoints3D(cameraX, cameraY, cameraZ, pickup:getPosition()) or 999999) < 80 then
                Debug.debugElementRender(pickup)
            end
        end

        for _, marker in pairs(MarkerElement:all()) do
            if (getDistanceBetweenPoints3D(cameraX, cameraY, cameraZ, marker:getPosition()) or 999999) < 160 then
                Debug.debugElementRender(marker)
            end
        end

        if (Debug.paused and Debug.stepFrame) then
            Logger.debug('DEBUG', 'Stepping frame')
            Debug.loaded = false
            Game.onRender()
            Debug.loaded = true
            Debug.stepFrame = false
        end
    end
end

function Debug.preRender()
    if (Debug.paused and Debug.stepFrame) then
        Game.onPreRender()
    end
end

function Debug.hudRender()
    if (Debug.paused and Debug.stepFrame) then
        Game.onHudRender()
    end
end

function Debug.debugElementRender(element)
    local debugParams = element:getDebugParameters()
    local x, y, z = element:getPosition()

    local maxZ = 0

    if element.element then
        _, _, _, _, _, maxZ = getElementBoundingBox(element.element)
    end

    z = z + (maxZ or 0) + 0.2

    local sx, sy = getScreenFromWorldPosition(x, y, z, 152)

    if not sx or not sy then
        return
    end

    local debugColor = debugParams.Color or tocolor(255, 255, 255, 255)

    dxDrawLine(sx, sy, sx + 150 * (1920 / screenWidth), sy, debugColor, 2 * (1920 / screenWidth), false)
    dxDrawLine(sx, sy, sx - 20 * (1920 / screenWidth), sy + 40 * (1920 / screenWidth), debugColor, 2 * (1920 / screenWidth), false)

    dxDrawText(debugParams.Title, sx, sy - 28 * (1920 / screenWidth), sx + 152 * (1920 / screenWidth), sy - 28 * (1920 / screenWidth),
        tocolor(0, 0, 0, 255), 1.6 * (1920 / screenWidth), "default-bold", "left", "top", false, false, false, true)

    dxDrawText(debugParams.Title, sx, sy - 30 * (1920 / screenWidth), sx + 150 * (1920 / screenWidth), sy - 30 * (1920 / screenWidth),
        debugColor, 1.6 * (1920 / screenWidth), "default-bold", "left", "top", false, false, false, true)

    debugParams.Color = nil
    debugParams.Title = nil

    local infoYPosition = sy + 10 * (1920 / screenWidth)

    for _, entry in ipairs(debugParams) do
        local property, value = entry[1], entry[2]

        if value ~= nil then
            property = string.gsub(property, "_", " ")

            local line = tostring(property)..": "..tostring(value)
            local _, newLineCount = string.gsub(line, "\n", "\n")

            dxDrawText(line, sx + 10 * (1920 / screenWidth), infoYPosition + 2 * (1920 / screenWidth), screenWidth,
                infoYPosition + 2 * (1920 / screenWidth),
                tocolor(0, 0, 0, 255), 1.6 * (1920 / screenWidth), "default", "left", "top", false, false, false, true)

            dxDrawText(line, sx + 10 * (1920 / screenWidth), infoYPosition, screenWidth, infoYPosition,
                tocolor(255, 255, 255, 255), 1.6 * (1920 / screenWidth), "default", "left", "top", false, false, false, true)

            infoYPosition = infoYPosition + (newLineCount + 1) * 28 * (1920 / screenWidth)
        end
    end
end

function Debug.getTickCount()
    if (Debug.paused) then
        if (Debug.newFrame) then
            pauseTickStart = pauseTickStart + 16
        end

        return pauseTickStart
    end

    return _getTickCount() - tickDifference
end

function Debug.onKey(button, press)
    if (button == 'lctrl') then
        ctrlHold = press
    end

    if (button == 'mouse2' and ctrlHold and press) then
        if (not isCursorShowing()) then
            Overlay.showCursor()
        else
            Overlay.hideCursor()
        end
    end

    if (button == 'p' and ctrlHold and press) then
        if (Debug.paused) then
            Debug.resume()
        else
            Debug.pause()
        end
    end

    if (button == 'F3' and press and Debug.paused) then
        Debug.stepFrame = true
    end

    if (button == 'r' and ctrlHold and press) then
        if (_recording) then
            Debug.stopRecord()
        else
            Debug.record()
        end
    end

    if (button == 'i' and ctrlHold and press) then
        Debug.infoShowing = not Debug.infoShowing
    end
end

function Debug.isLoaded()
    return Debug.loaded
end

addCommandHandler('savestate', function(_, slot)
    SaveState.save(slot)
end)

addCommandHandler('debugframe', function(_, frame)
    frame = tonumber(frame)

    for _, element in pairs(previewElements) do
        if isElement(element) then
            destroyElement(element)
        end
    end

    previewElements = {}

    local playerDimension = getElementDimension(localPlayer)

    if frames[frame] then
        for _, element in pairs(frames[frame].elements) do
            if element.type == 'vehicle' then
                local vehicle = createVehicle(element.model, element.position[1], element.position[2], element.position[3], element.rotation[1], element.rotation[2], element.rotation[3])

                if vehicle then
                    setElementFrozen(vehicle, true)
                    setElementCollisionsEnabled(vehicle, false)
                    setElementAlpha(vehicle, 150)
                    setElementDimension(vehicle, playerDimension)

                    previewElements[#previewElements + 1] = vehicle
                end
            elseif element.type == 'actor' then
                local actor = createPed(element.model, element.position[1], element.position[2], element.position[3], element.rotation[3])

                if actor then
                    setElementFrozen(actor, true)
                    setElementCollisionsEnabled(actor, false)
                    setElementAlpha(actor, 150)
                    setElementDimension(actor, playerDimension)
                    setPedAnimation(actor, unpack(element.animation))

                    previewElements[#previewElements + 1] = actor
                end
            end
        end

        Logger.info('DEBUG', 'Loaded frame '..frame)
    end
end)

-----------------------------------
-- * Events
-----------------------------------