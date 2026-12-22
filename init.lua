local S = minetest.get_translator("flying_sword")

local SPEED = tonumber(minetest.settings:get("flying_sword_speed")) or 10.0
local MAX_ALTITUDE = tonumber(minetest.settings:get("flying_sword_max_altitude")) or 25
local MAX_DISTANCE = math.max(1, tonumber(minetest.settings:get("flying_sword_max_distance")) or 500)
local ENABLE_CRAFT = minetest.settings:get_bool("flying_sword_enable_craft", true)

local modpath = minetest.get_modpath("flying_sword")
local nofly = dofile(modpath .. "/nofly.lua")

-- Tracks active platform entities by player name: active_platforms[name] = ObjectRef
local active_platforms = {}

local function get_height_above_ground(pos, max_check)
    local p = vector.round(pos)
    for dy = 1, max_check + 3 do
        local node = minetest.get_node_or_nil({x = p.x, y = p.y - dy, z = p.z})
        if node and node.name ~= "air" and node.name ~= "ignore" then
            local def = minetest.registered_nodes[node.name]
            if def and (def.walkable or def.liquidtype ~= "none") then
                return dy - 1
            end
        end
    end
    return max_check + 5
end

local function is_player_on_platform(player, plat_pos)
    if not player then return false end
    local p = player:get_pos()
    local dx = math.abs(p.x - plat_pos.x)
    local dz = math.abs(p.z - plat_pos.z)
    local dy = p.y - plat_pos.y
    -- Player stands slightly above platform center within the 1.8 x 1.8 box
    return dx <= 1.2 and dz <= 1.2 and dy >= -0.5 and dy <= 2.2
end

local function return_wear_to_player(player, wear)
    if not player or not player:is_player() then return end
    local inv = player:get_inventory()
    local list = inv:get_list("main")
    if not list then return end
    for i, stack in ipairs(list) do
        if stack:get_name() == "flying_sword:sword" then
            stack:set_wear(math.min(65534, math.floor(wear or 0)))
            inv:set_stack("main", i, stack)
            return
        end
    end
end

local function remove_platform(self, player)
    if player then
        return_wear_to_player(player, self.wear)
    end
    if self.driver and active_platforms[self.driver] == self.object then
        active_platforms[self.driver] = nil
    end
    self.object:remove()
end

minetest.register_entity("flying_sword:platform", {
    initial_properties = {
        visual = "cube",
        visual_size = {x = 0.45, y = 0.08, z = 1.8},
        collisionbox = {-0.9, -0.1, -0.9, 0.9, 0.1, 0.9},
        textures = {
            "flying_sword_platform.png",
            "flying_sword_platform.png",
            "flying_sword_platform.png",
            "flying_sword_platform.png",
            "flying_sword_platform.png",
            "flying_sword_platform.png",
        },
        physical = true,
        collide_with_objects = true,
        pointable = true,
        static_save = false,
    },

    driver = nil,
    wear = 0,
    warned_low = false,
    last_pos = nil,
    last_safe_pos = nil,
    last_checked_pos = nil,
    cached_height = 0,
    warn_cooldown = 0,
    idle_timer = 0,

    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        local pos = self.object:get_pos()
        if pos then
            self.last_pos = vector.copy(pos)
            self.last_safe_pos = vector.copy(pos)
            self.last_checked_pos = vector.round(pos)
            self.cached_height = get_height_above_ground(pos, MAX_ALTITUDE)
        end
    end,

    on_step = function(self, dtime)
        local player = self.driver and minetest.get_player_by_name(self.driver)
        if not player then
            remove_platform(self, nil)
            return
        end

        local pos = self.object:get_pos()
        if self.warn_cooldown > 0 then
            self.warn_cooldown = self.warn_cooldown - dtime
        end

        -- Remove platform if player steps/jumps off for more than 1.5 seconds
        if not is_player_on_platform(player, pos) then
            self.object:set_velocity({x = 0, y = 0, z = 0})
            self.idle_timer = self.idle_timer + dtime
            if self.idle_timer > 1.5 then
                remove_platform(self, player)
            end
            return
        end
        self.idle_timer = 0

        local ctrl = player:get_player_control()

        -- Sneak dismisses the platform immediately
        if ctrl.sneak then
            remove_platform(self, player)
            return
        end

        -- Throttled node-based checks for no-fly zone and altitude
        local rpos = vector.round(pos)
        local moved_node = not self.last_checked_pos or not vector.equals(rpos, self.last_checked_pos)
        if moved_node then
            self.last_checked_pos = rpos
            local blocked, area_name = nofly.is_restricted(pos)
            if blocked then
                if self.last_safe_pos then
                    self.object:set_pos(self.last_safe_pos)
                    self.object:set_velocity({x = 0, y = 0, z = 0})
                else
                    remove_platform(self, player)
                    return
                end
                if self.warn_cooldown <= 0 then
                    minetest.chat_send_player(
                        self.driver,
                        S("No-fly zone (@1)! Flying swords are disabled here.", area_name or "Protected")
                    )
                    self.warn_cooldown = 2.0
                end
                return
            else
                self.last_safe_pos = vector.copy(pos)
            end
            self.cached_height = get_height_above_ground(pos, MAX_ALTITUDE)
        end

        -- Track distance & wear
        if self.last_pos then
            local dist = vector.distance(pos, self.last_pos)
            if dist > 0.05 then
                self.wear = self.wear + (dist / MAX_DISTANCE) * 65535
                self.last_pos = vector.copy(pos)
                return_wear_to_player(player, self.wear)
            end
        end

        local remaining_dist = ((65534 - self.wear) / 65535) * MAX_DISTANCE
        if not self.warned_low and self.wear < 65534 and remaining_dist <= 50 then
            minetest.chat_send_player(
                self.driver,
                S("Warning: Only @1 nodes of flight left! Land soon.", math.max(0, math.floor(remaining_dist)))
            )
            self.warned_low = true
        end

        -- Glide down safely if durability hits 0 mid-air
        if self.wear >= 65534 then
            if get_height_above_ground(pos, 2) <= 1 then
                minetest.chat_send_player(self.driver, S("Your flying sword is depleted! Repair it to fly again."))
                remove_platform(self, player)
            else
                self.object:set_velocity({x = 0, y = -3.0, z = 0})
            end
            return
        end

        -- Rotate platform to face player's look direction
        local yaw = player:get_look_horizontal()
        self.object:set_yaw(yaw)

        -- Drive the platform using player controls
        local vel = {x = 0, y = 0, z = 0}
        if ctrl.up then
            local dir = player:get_look_dir()
            vel = vector.multiply(dir, SPEED)
        elseif ctrl.down then
            local dir = player:get_look_dir()
            vel = vector.multiply(dir, -SPEED * 0.5)
        end

        if ctrl.jump then
            vel.y = SPEED * 0.6
        elseif ctrl.aux1 then
            vel.y = -SPEED * 0.5
        end

        if self.cached_height >= MAX_ALTITUDE and vel.y > 0 then
            vel.y = 0
        elseif self.cached_height > MAX_ALTITUDE + 2 then
            vel.y = -4.0
        end

        self.object:set_velocity(vel)
    end,
})

minetest.register_tool("flying_sword:sword", {
    description = S("Flying Sword"),
    inventory_image = "flying_sword.png",
    on_use = function(itemstack, user, pointed_thing)
        if not user or not user:is_player() then return itemstack end

        local name = user:get_player_name()

        if itemstack:get_wear() >= 65534 then
            minetest.chat_send_player(name, S("This flying sword needs repair!"))
            return itemstack
        end

        local pos = user:get_pos()
        if nofly.is_restricted(pos) then
            minetest.chat_send_player(name, S("You cannot summon a flying sword in a no-fly zone."))
            return itemstack
        end

        -- Remove any existing platform for this player before spawning a new one
        local existing = active_platforms[name]
        if existing then
            local old_ent = existing:get_luaentity()
            if old_ent then
                remove_platform(old_ent, user)
            else
                existing:remove()
                active_platforms[name] = nil
            end
        end

        -- Spawn the platform right underneath the player's feet
        local spawn_pos = {x = pos.x, y = pos.y - 0.15, z = pos.z}
        local obj = minetest.add_entity(spawn_pos, "flying_sword:platform")
        if obj then
            local ent = obj:get_luaentity()
            ent.driver = name
            ent.wear = itemstack:get_wear()
            active_platforms[name] = obj
        end
        return itemstack
    end,
})

minetest.register_on_leaveplayer(function(player)
    local name = player:get_player_name()
    local obj = active_platforms[name]
    if obj then
        local ent = obj:get_luaentity()
        if ent then
            remove_platform(ent, player)
        else
            obj:remove()
            active_platforms[name] = nil
        end
    end
end)

if ENABLE_CRAFT and minetest.get_modpath("default") then
    minetest.register_craft({
        output = "flying_sword:sword",
        recipe = {
            {"", "default:diamond", ""},
            {"default:mese_crystal", "default:sword_diamond", "default:mese_crystal"},
            {"", "default:mese_crystal", ""},
        },
    })
end
