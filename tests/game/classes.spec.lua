-- lua/system/class.lua and lua/system/trashbag.lua: every unit, weapon, and control is made of these

local luft = require "./tests/packages/luft"
StartEngine("sim")

luft.describe("Classes", function()
    luft.test("Fields come from the class, then from its bases", function()
        local Base = ClassSimple { a = "base", b = "base" }
        local Derived = ClassSimple(Base) { b = "derived", c = "derived" }
        local object = Derived()
        luft.expect(object.a).to.equal("base")
        luft.expect(object.b).to.equal("derived")
        luft.expect(object.c).to.equal("derived")
        object.a = "object"
        luft.expect(object.a).to.equal("object")
        luft.expect(Derived().a).to.equal("base")
    end)

    luft.test("A field that two bases define differently has to be defined", function()
        local Left = ClassUnit() { x = "left", y = "left" }
        local Right = ClassUnit() { x = "right" }
        luft.expect((pcall(function() return ClassUnit(Left, Right) {} end))).to.equal(false)
        local Both = ClassUnit(Left, Right) { x = "both" }
        luft.expect(Both.x).to.equal("both")
        luft.expect(Both.y).to.equal("left")
    end)

    luft.test("Constructors get the arguments", function()
        local Point = ClassSimple {
            __init = function(self, x, y)
                self.x, self.y = x, y
            end,
        }
        local point = Point(3, 4)
        luft.expect(point.x).to.equal(3)
        luft.expect(point.y).to.equal(4)
    end)

    luft.test("States override the class while they are active", function()
        local log = {}
        local Machine = ClassUnit() {
            GetName = function(self) return "none" end,
            Open = State {
                OnEnterState = function(self) table.insert(log, "enter open") end,
                OnExitState = function(self) table.insert(log, "exit open") end,
                GetName = function(self) return "open" end,
            },
            Closed = State {
                GetName = function(self) return "closed" end,
            },
        }
        local machine = Machine()
        luft.expect(machine:GetName()).to.equal("none")
        ChangeState(machine, machine.Open)
        luft.expect(machine:GetName()).to.equal("open")
        ChangeState(machine, machine.Closed)
        luft.expect(machine:GetName()).to.equal("closed")
        luft.expect(table.concat(log, ", ")).to.equal("enter open, exit open")
    end)
end)

luft.describe("Trash bags", function()
    luft.test("Destroy everything once", function()
        local destroyed = {}
        local bag = TrashBag()
        for _, name in { "a", "b", "c" } do
            local name = name
            bag:Add({ Destroy = function() table.insert(destroyed, name) end })
        end
        bag:Destroy()
        bag:Destroy()
        table.sort(destroyed)
        luft.expect(table.concat(destroyed)).to.equal("abc")
        luft.expect(bag:Empty()).to.equal(true)
    end)

    luft.test("Give back what is added", function()
        local entity = { Destroy = function() end }
        luft.expect(TrashBag():Add(entity) == entity).to.equal(true)
    end)
end)
