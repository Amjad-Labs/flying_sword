local S = minetest.get_translator("flying_sword")

local SPEED = tonumber(minetest.settings:get("flying_sword_speed")) or 10.0
local MAX_ALTITUDE = tonumber(minetest.settings:get("flying_sword_max_altitude")) or 25
local MAX_DISTANCE = tonumber(minetest.settings:get("flying_sword_max_distance")) or 500
local ENABLE_CRAFT = minetest.settings:get_bool("flying_sword_enable_craft", true)

local modpath = minetest.get_modpath("flying_sword")
local nofly = dofile(modpath .. "/nofly.lua")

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

local function dismount_player(self, player)
    if player and player:is_player() then
        player:set_detach()
        player:set_eye_offset({x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0})
        local stack = ItemStack("flying_sword:sword")
        stack:set_wear(math.min(65534, math.floor(self.wear or 0)))
        local inv = player:get_inventory()
        if inv:room_for_item("main", stack) then
            inv:add_item("main", stack)
        else
            minetest.add_item(player:get_pos(), stack)
        end
    end
    self.object:remove()
end

minetest.register_entity("flying_sword:entity", {
    initial_properties = {
        physical = true,
        collide_with_objects = false,
        collisionbox = {-0.4, -0.1, -0.4, 0.4, 0.3, 0.4},
        visual = "wielditem",
        visual_size = {x = 0.8, y = 0.8},
        textures = {"flying_sword:sword"},
        automatic_rotate = 0,
    },

    driver = nil,
    wear = 0,
    warned_low = false,
    last_pos = nil,
    last_safe_pos = nil,
    warn_cooldown = 0,

    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        local pos = self.object:get_pos()
        if pos then
            self.last_pos = vector.copy(pos)
            self.last_safe_pos = vector.copy(pos)
        end
    end,

    on_step = function(self, dtime)
        local player = self.driver and minetest.get_player_by_name(self.driver)
        if not player then
            self.object:remove()
            return
        end

        local ctrl = player:get_player_control()
        local pos = self.object:get_pos()

        if self.warn_cooldown > 0 then
            self.warn_cooldown = self.warn_cooldown - dtime
        end

        local blocked, area_name = nofly.is_restricted(pos)
        if blocked then
            if self.last_safe_pos then
                self.object:set_pos(self.last_safe_pos)
                self.object:set_velocity({x = 0, y = 0, z = 0})
            else
                dismount_player(self, player)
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

        if ctrl.sneak then
            dismount_player(self, player)
            return
        end

        if self.last_pos then
            local dist = vector.distance(pos, self.last_pos)
            if dist > 0.05 then
                self.wear = self.wear + (dist / MAX_DISTANCE) * 65535
                self.last_pos = vector.copy(pos)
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
                dismount_player(self, player)
            else
                self.object:set_velocity({x = 0, y = -3.0, z = 0})
            end
            return
        end

        local yaw = player:get_look_horizontal()
        self.object:set_yaw(yaw)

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
        end

        local height = get_height_above_ground(pos, MAX_ALTITUDE)
        if height >= MAX_ALTITUDE and vel.y > 0 then
            vel.y = 0
        elseif height > MAX_ALTITUDE + 2 then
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
        if user:get_attach() then return itemstack end

        if itemstack:get_wear() >= 65534 then
            minetest.chat_send_player(user:get_player_name(), S("This flying sword needs repair!"))
            return itemstack
        end

        local pos = user:get_pos()
        if nofly.is_restricted(pos) then
            minetest.chat_send_player(user:get_player_name(), S("You cannot summon a flying sword in a no-fly zone."))
            return itemstack
        end

        pos.y = pos.y + 0.5
        local obj = minetest.add_entity(pos, "flying_sword:entity")
        if obj then
            local ent = obj:get_luaentity()
            ent.driver = user:get_player_name()
            ent.wear = itemstack:get_wear()
            user:set_attach(obj, "", {x = 0, y = 5, z = 0}, {x = 0, y = 0, z = 0})
            user:set_eye_offset({x = 0, y = 4, z = 0}, {x = 0, y = 4, z = 0})
            itemstack:take_item(1)
        end
        return itemstack
    end,
})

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

local function safe_dismount(player)
    local parent = player:get_attach()
    if not parent then return end

    local ent = parent:get_luaentity()
    if ent and ent.name == "flying_sword:entity" then
        dismount_player(ent, player)
    end
end

minetest.register_on_leaveplayer(function(player)
    safe_dismount(player)
end)

minetest.register_on_dieplayer(function(player)
    safe_dismount(player)
end)

