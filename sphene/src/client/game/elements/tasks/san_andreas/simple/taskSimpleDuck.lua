-----------------------------------
-- * Variables
-----------------------------------

TaskSimpleDuck = {}
TaskSimpleDuck.__index = TaskSimpleDuck

-----------------------------------
-- * Functions
-----------------------------------

function TaskSimpleDuck:create(ped, timeInMs)
    local mt = setmetatable({}, TaskSimpleDuck)

    mt.parent.create(mt, ped)

    mt.timeInMs = timeInMs
    mt.endTime = 0

    return mt
end

function TaskSimpleDuck:process()
    if (not self:hasStarted()) then
        self.ped:setAnimation("ped", "duck_cower", self.timeInMs, false, true)
        self.endTime = getTickCount() + self.timeInMs

        self:setStarted()
    elseif (getTickCount() > self.endTime) then
        local _, anim = self.ped:getAnimation()

        if (anim == "duck_cower") then
            self.ped:setAnimation()
        end

        return true
    end

    return false
end

function TaskSimpleDuck:getDebugParameters()
    local ped = self:getPed()

    return {
        { 'Ped', tostring(ped:getId() or 'UNKNOWN') },
        { 'TotalTimeMs', tostring(self.timeInMs) },
        { 'EndTime', tostring(self.endTime) },
        { 'TimeLeft', tostring(math.max(0, self.endTime - getTickCount())) }
    }
end

function TaskSimpleDuck:getName()
    return "TASK_SIMPLE_DUCK"
end

Task.register(0x05C5, TaskSimpleDuck)

Core.mergeInto(TaskSimpleDuck, SimpleTask)
