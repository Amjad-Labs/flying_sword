local S = minetest.get_translator("flying_sword")
local storage = minetest.get_mod_storage()
local has_areas = minetest.get_modpath("areas") and rawget(_G, "areas") ~= nil

local nofly = {}

-- Load saved no-fly area IDs from mod storage
local function get_saved_ids()
    local raw = storage:get_string("nofly_ids")
    return (raw ~= "" and minetest.deserialize(raw)) or {}
end

local function save_ids(ids)
    storage:set_string("nofly_ids", minetest.serialize(ids))
end

-- Returns true if pos is inside any no-fly area
function nofly.is_restricted(pos)
    if not has_areas then
        return false
    end

    local area_list = areas:getAreasAtPos(pos)
    if not area_list then
        return false
    end

    local saved_ids = get_saved_ids()
    for id, area in pairs(area_list) do
        if saved_ids[id] then
            return true, area.name
        end
        if area.name and area.name:lower():find("%[nofly%]") then
            return true, area.name
        end
    end

    return false
end

-- Admin command to manage no-fly areas by ID
if has_areas then
    minetest.register_chatcommand("sword_nofly", {
        params = "<add|remove|list> [area_id]",
        description = S("Manage Flying Sword no-fly zones using Areas IDs"),
        privs = {areas = true},
        func = function(name, param)
            local args = param:split(" ")
            local action = args[1]
            local id = tonumber(args[2])
            local saved_ids = get_saved_ids()

            if action == "list" then
                local list = {}
                for area_id in pairs(saved_ids) do
                    local area = areas.areas[area_id]
                    local label = area and area.name or "missing/deleted"
                    table.insert(list, "#" .. area_id .. " (" .. label .. ")")
                end
                if #list == 0 then
                    return true, S("No area IDs are currently set as no-fly zones.")
                end
                return true, S("No-fly areas: ") .. table.concat(list, ", ")

            elseif action == "add" and id then
                if not areas.areas[id] then
                    return false, S("Area #@1 does not exist.", id)
                end
                saved_ids[id] = true
                save_ids(saved_ids)
                return true, S("Area #@1 (@2) is now a no-fly zone.", id, areas.areas[id].name)

            elseif action == "remove" and id then
                saved_ids[id] = nil
                save_ids(saved_ids)
                return true, S("Removed area #@1 from no-fly zones.", id)
            end

            return false, S("Usage: /sword_nofly <add|remove|list> [area_id]")
        end,
    })
end

return nofly
