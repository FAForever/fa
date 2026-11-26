--****************************************************************************
--**  File     :  /lua/sim/Entity.lua
--**  Summary  : The Entity lua module
--**
--**  Copyright © 2008 Gas Powered Games, Inc.  All rights reserved.
--****************************************************************************

-- From a performance perspective any changes to this file is strictly
-- forbidden - if you do intend to make changes please contact the
-- administrator of the repository to discuss your changes before assuming
-- that your changes will get merged in.

-- This file gets imported by UI mods sometimes, not sure why. But it prevents
-- us from scoping this as an upvalue
-- local _c_CreateEntity = _c_CreateEntity

--- TODO
---@alias EntitySpec table

---@class Entity : moho.entity_methods, InternalObject
Entity = Class(moho.entity_methods) {

    --- Called during class initialisation
    -- @param self The entity itself
    -- @param spec The specifications of the entity
    -- -  'spec.Owner' (an entity or a 0-based army index) or 'spec.Army' (1-based) only sets the army of the entity.
    --    Without either, it has no army
    ---@param self Entity
    ---@param spec EntitySpec
    __init = function(self, spec)
        _c_CreateEntity(self, spec)
    end,

    ---@param self Entity
    ---@param spec EntitySpec
    __post_init = function(self, spec)
        self:OnCreate(spec)
    end,

    -- kept for backwards compatibility with mods
    ---@param self Entity
    ---@param spec? EntitySpec
    OnCreate = function(self, spec) end,

    ---@param self Entity
    OnDestroy = function(self) end,
}