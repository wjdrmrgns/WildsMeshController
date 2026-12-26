
local MOD_NAME = "Wilds Mesh Controller"
local MOD_VERSION = "0.6.0"

local is_initialized = false
local show_debug_info = true

local scan_results = {}
local mesh_objects = {}
local hierarchy_roots = {}
local hierarchy_node_count = 0
local scan_status = "Not scanned"
local scan_count = 0
local component_count = 0
local candidate_count = 0
local mesh_count = 0
local mesh_search_text = ""

local MAX_SCAN_DEPTH = 32
local MAX_SCAN_OBJECTS = 500
local MAX_UI_RESULTS = 80
local MAX_DIAGNOSTIC_OBJECTS = 5

local LOG_FILE = "WildsMeshController_debug.log"
local log_buffer = ""
local log_ready = false

-- ========================================
-- Logging
-- ========================================

local function write_log(message)
    message = tostring(message)

    log.info("[WMC] " .. message)

    log_buffer = log_buffer .. message .. "\n"

    local success, error_message = pcall(function()
        fs.write(LOG_FILE, log_buffer)
    end)

    if not success then
        log_ready = false
        log.error("[WMC] Log write failed: " .. tostring(error_message))
    else
        log_ready = true
    end
end

local function initialize_log()
    log_buffer = ""

    local success, error_message = pcall(function()
        fs.write(LOG_FILE, "")
    end)

    if success then
        log_ready = true
        write_log("========== New Session ==========")
        write_log(MOD_NAME .. " v" .. MOD_VERSION)
        write_log("Log initialized.")
    else
        log_ready = false
        log.error("[WMC] Log initialization failed: " .. tostring(error_message))
    end
end

initialize_log()

-- ========================================
-- Safe Calls
-- ========================================

local function safe_call(object, method, ...)
    if object == nil then
        return nil
    end

    local success, result = pcall(function(...)
        return object:call(method, ...)
    end, ...)

    if success then
        return result
    end

    return nil
end

local function get_type_name(object)
    if object == nil then
        return "nil"
    end

    local success, result = pcall(function()
        local type_def = object:get_type_definition()

        if type_def then
            return type_def:get_full_name()
        end

        return "Unknown"
    end)

    if success then
        return tostring(result)
    end

    return "Unknown"
end

local function describe_value(value)
    if value == nil then
        return "nil"
    end

    return "Lua type: " .. type(value)
        .. " / RE type: " .. get_type_name(value)
end

-- ========================================
-- GameObject
-- ========================================

local function get_game_object(transform)
    return safe_call(transform, "get_GameObject")
end

local function get_object_name(game_object)
    if game_object == nil then
        return "[No GameObject]"
    end

    local name = safe_call(game_object, "get_Name")

    if name == nil then
        name = "[Unknown Name]"
    end

    return tostring(name)
end

-- ========================================
-- Component Detection
-- ========================================

local function is_mesh_candidate(type_name)
    local lower_name = string.lower(type_name)

    local keywords = {
        "mesh",
        "render",
        "model",
        "skinned",
        "material",
        "skin"
    }

    for _, keyword in ipairs(keywords) do
        if string.find(lower_name, keyword, 1, true) then
            return true
        end
    end

    return false
end

-- ========================================
-- Component Diagnostics
-- ========================================

local function get_components(game_object, object_name, diagnostic)
    if game_object == nil then
        return {}
    end

    if diagnostic then
        write_log("--------------------------------")
        write_log("Component scan: " .. object_name)
        write_log("GameObject: " .. describe_value(game_object))
    end

    -- Get SystemArray
    local call_success, component_array = pcall(function()
        return game_object:call("get_Components")
    end)

    if diagnostic then
        write_log("get_Components success: " .. tostring(call_success))

        if call_success then
            write_log("Array type: " .. describe_value(component_array))
        else
            write_log("Array error: " .. tostring(component_array))
        end
    end

    if not call_success or component_array == nil then
        return {}
    end

    -- Get array size
    local size_success, array_size = pcall(function()
        return component_array:get_size()
    end)

    if not size_success or array_size == nil then
        if diagnostic then
            write_log("get_size failed: " .. tostring(array_size))
        end
        return {}
    end

    if diagnostic then
        write_log("Array size: " .. tostring(array_size))
    end

    -- Extract elements using zero-based indexing
    local components = {}

    for index = 0, array_size - 1 do
        local element_success, component = pcall(function()
            return component_array:get_element(index)
        end)

        if element_success and component ~= nil then
            table.insert(components, component)

            if diagnostic then
                write_log(
                    "Element ["
                    .. tostring(index)
                    .. "]: "
                    .. get_type_name(component)
                )
            end
        elseif diagnostic then
            write_log(
                "Element ["
                .. tostring(index)
                .. "] failed: "
                .. tostring(component)
            )
        end
    end

    if diagnostic then
        write_log("Extracted components: " .. tostring(#components))
    end

    return components
end

-- ========================================
-- Mesh Visibility State
-- ========================================

local function read_mesh_visibility(entry, diagnostic)
    if entry == nil then
        return nil
    end

    local targets = {
        { name = "GameObject", object = entry.game_object },
        { name = "Mesh", object = entry.mesh }
    }

    for _, target in ipairs(targets) do
        if target.object ~= nil then
            local success, result = pcall(function()
                return target.object:call("get_DrawSelf")
            end)

            if diagnostic then
                write_log(
                    "get_DrawSelf on "
                    .. target.name
                    .. " for "
                    .. entry.object_name
                    .. ": success="
                    .. tostring(success)
                    .. ", lua_type="
                    .. type(result)
                    .. ", value="
                    .. tostring(result)
                )
            end

            if success and type(result) == "boolean" then
                entry.visible = result
                entry.visibility_source = target.name
                return result
            end
        elseif diagnostic then
            write_log(
                "get_DrawSelf skipped for "
                .. target.name
                .. " on "
                .. entry.object_name
                .. " (nil object)"
            )
        end
    end

    entry.visible = nil
    entry.visibility_source = nil
    return nil
end

-- ========================================
-- Component Scanner
-- ========================================

local function scan_components(game_object, object_name, depth, parent_name, hierarchy_path, hierarchy_node)
    local diagnostic = scan_count <= MAX_DIAGNOSTIC_OBJECTS

    local components = get_components(
        game_object,
        object_name,
        diagnostic
    )

    local object_component_count = 0

    for index, component in ipairs(components) do
        if component ~= nil then
            local type_name = get_type_name(component)

            object_component_count = object_component_count + 1
            component_count = component_count + 1

            local candidate = is_mesh_candidate(type_name)

            if candidate then
                candidate_count = candidate_count + 1
            end

            -- Only exact via.render.Mesh components enter the Mesh Explorer.
            if type_name == "via.render.Mesh" then
                mesh_count = mesh_count + 1

                local mesh_entry = {
                    object_name = object_name,
                    game_object = game_object,
                    mesh = component,
                    depth = depth,
                    parent_name = parent_name or "[Player Root]",
                    hierarchy_path = hierarchy_path or object_name,
                    component_index = index,
                    last_action = "Not changed",
                    visible = nil,
                    visibility_source = nil,
                    last_command = nil
                }
                table.insert(mesh_objects, mesh_entry)
                if hierarchy_node ~= nil then
                    table.insert(hierarchy_node.meshes, mesh_entry)
                end
                read_mesh_visibility(mesh_entry, true)
            end

            local result = {
                object_name = object_name,
                type_name = type_name,
                depth = depth,
                index = index,
                candidate = candidate
            }

            table.insert(scan_results, result)

            local prefix = string.rep("  ", depth + 1)
            local marker = candidate and " [MESH CANDIDATE]" or ""

            write_log(
                prefix
                .. "Component "
                .. tostring(index)
                .. ": "
                .. type_name
                .. marker
            )
        end
    end

    write_log(
        string.rep("  ", depth + 1)
        .. "Component count: "
        .. tostring(object_component_count)
    )

    return object_component_count
end

-- ========================================
-- Hierarchy Scanner
-- ========================================

local function scan_children(parent_transform, depth, parent_name, parent_path, parent_node)
    if parent_transform == nil then
        return
    end

    if depth > MAX_SCAN_DEPTH then
        return
    end

    local child = safe_call(parent_transform, "get_Child")

    while child ~= nil do
        if scan_count >= MAX_SCAN_OBJECTS then
            scan_status = "Scan limit reached"
            return
        end

        scan_count = scan_count + 1

        local game_object = get_game_object(child)
        local name = get_object_name(game_object)
        local type_name = get_type_name(child)

        write_log(
            string.rep("  ", depth)
            .. name
            .. " ["
            .. type_name
            .. "]"
        )

        local hierarchy_path
        if parent_path == nil or parent_path == "" then
            hierarchy_path = name
        else
            hierarchy_path = parent_path .. " / " .. name
        end

        hierarchy_node_count = hierarchy_node_count + 1
        local hierarchy_node = {
            id = hierarchy_node_count,
            name = name,
            path = hierarchy_path,
            children = {},
            meshes = {}
        }

        if parent_node ~= nil then
            table.insert(parent_node.children, hierarchy_node)
        else
            table.insert(hierarchy_roots, hierarchy_node)
        end

        scan_components(
            game_object,
            name,
            depth,
            parent_name,
            hierarchy_path,
            hierarchy_node
        )

        scan_children(child, depth + 1, name, hierarchy_path, hierarchy_node)

        child = safe_call(child, "get_Next")
    end
end

-- ========================================
-- Player Scanner
-- ========================================

local function scan_player()
    scan_results = {}
    mesh_objects = {}
    hierarchy_roots = {}
    hierarchy_node_count = 0
    scan_count = 0
    component_count = 0
    candidate_count = 0
    mesh_count = 0

    scan_status = "Scanning..."

    write_log("")
    write_log("================================")
    write_log("Component diagnostic scan started.")
    write_log("Visibility getter diagnostic: GameObject and Mesh component.")

    local success, error_message = pcall(function()
        local player_manager = sdk.get_managed_singleton("app.PlayerManager")

        if player_manager == nil then
            scan_status = "PlayerManager not found"
            return
        end

        local master_player = safe_call(player_manager, "getMasterPlayer")

        if master_player == nil then
            scan_status = "MasterPlayer not found"
            return
        end

        local player_object = safe_call(master_player, "get_Object")

        if player_object == nil then
            scan_status = "Player Object not found"
            return
        end

        local player_transform = safe_call(player_object, "get_Transform")

        if player_transform == nil then
            scan_status = "Player Transform not found"
            return
        end

        scan_status = "Scanning hierarchy..."

        write_log("Player type: " .. get_type_name(master_player))
        write_log("Player object found.")
        write_log("Starting component diagnostic scan.")

        local player_root = {
            id = 0,
            name = "Player",
            path = "Player",
            children = {},
            meshes = {}
        }
        table.insert(hierarchy_roots, player_root)
        scan_children(player_transform, 1, "Player", "Player", player_root)

        if scan_status == "Scanning hierarchy..." then
            scan_status = "Scan completed"
        end
    end)

    if not success then
        scan_status = "Error: " .. tostring(error_message)
        write_log("ERROR: " .. scan_status)
    end

    write_log("Scan status: " .. scan_status)
    write_log("GameObjects found: " .. tostring(scan_count))
    write_log("Components found: " .. tostring(component_count))
    write_log("Mesh candidates: " .. tostring(candidate_count))
    write_log("Exact via.render.Mesh objects: " .. tostring(mesh_count))
    write_log("Component diagnostic scan finished.")
    write_log("================================")
end

-- ========================================
-- Mesh Visibility
-- ========================================

local function set_mesh_visibility(entry, visible)
    if entry == nil or entry.game_object == nil then
        write_log("Mesh visibility failed: GameObject is nil.")
        return
    end

    local success, error_message = pcall(function()
        entry.game_object:call("set_DrawSelf", visible)
    end)

    if success then
        if entry.visibility_source ~= nil then
            entry.visible = visible
        else
            -- Do not present the last command as a verified current state.
            entry.visible = nil
        end
        entry.last_command = visible
        entry.last_action = visible and "Show command sent" or "Hide command sent"

        write_log(
            "set_DrawSelf("
            .. tostring(visible)
            .. ") called for "
            .. entry.object_name
            .. " / component "
            .. tostring(entry.component_index)
            .. "."
        )
    else
        entry.last_action = "Call failed: " .. tostring(error_message)

        write_log(
            "set_DrawSelf failed for "
            .. entry.object_name
            .. ": "
            .. tostring(error_message)
        )
    end
end

-- ========================================
-- UI
-- ========================================

local function node_self_matches_search(node, normalized_search)
    if normalized_search == "" then
        return true
    end

    return string.find(string.lower(node.name), normalized_search, 1, true) ~= nil
        or string.find(string.lower(node.path), normalized_search, 1, true) ~= nil
end

local function node_matches_search(node, normalized_search)
    if node_self_matches_search(node, normalized_search) then
        return true
    end

    for _, child_node in ipairs(node.children) do
        if node_matches_search(child_node, normalized_search) then
            return true
        end
    end

    return false
end

local function count_matching_meshes(node, normalized_search)
    local count = 0
    if node_self_matches_search(node, normalized_search) then
        count = #node.meshes
    end

    for _, child_node in ipairs(node.children) do
        count = count + count_matching_meshes(child_node, normalized_search)
    end
    return count
end

local function draw_mesh_entry(entry, index)
    imgui.text("Mesh: " .. entry.object_name .. " / component " .. tostring(entry.component_index))

    if entry.visible == nil then
        imgui.text("Visibility: Unknown")

        if imgui.button("Hide##mesh_hide_" .. tostring(index)) then
            set_mesh_visibility(entry, false)
        end

        if imgui.button("Show##mesh_show_" .. tostring(index)) then
            set_mesh_visibility(entry, true)
        end
    else
        local visibility_changed, new_visibility = imgui.checkbox(
            "Visible##mesh_visibility_" .. tostring(index),
            entry.visible
        )

        if visibility_changed then
            set_mesh_visibility(entry, new_visibility)
        end
    end

    if imgui.button("Refresh state##mesh_refresh_" .. tostring(index)) then
        local current_visibility = read_mesh_visibility(entry, true)
        if current_visibility == nil then
            entry.last_action = "Getter unavailable / non-boolean"
            write_log(
                "Visibility refresh failed for "
                .. entry.object_name
                .. ". No boolean getter result."
            )
        else
            entry.last_action = current_visibility and "Visible" or "Hidden"
            write_log(
                "Visibility refreshed for "
                .. entry.object_name
                .. ": "
                .. tostring(current_visibility)
                .. " via "
                .. tostring(entry.visibility_source)
            )
        end
    end

    if entry.visible == nil then
        imgui.text("Verified state: Unknown")
        if entry.last_command ~= nil then
            imgui.text("Last command: " .. (entry.last_command and "Show" or "Hide"))
        end
    else
        imgui.text("Verified state: " .. (entry.visible and "Visible" or "Hidden"))
        imgui.text("Read from: " .. tostring(entry.visibility_source))
    end
    imgui.text("Last action: " .. entry.last_action)
end

local function draw_hierarchy_node(node, normalized_search, displayed_count, matched_count)
    if not node_matches_search(node, normalized_search) then
        return displayed_count, matched_count
    end

    local has_meshes = #node.meshes > 0
    local has_children = #node.children > 0
    local opened = imgui.tree_node(
        node.name .. "##hierarchy_node_" .. tostring(node.id)
    )

    if opened then
        imgui.text("Path: " .. node.path)

        if has_meshes and node_self_matches_search(node, normalized_search) then
            for _, entry in ipairs(node.meshes) do
                if displayed_count < MAX_UI_RESULTS then
                    displayed_count = displayed_count + 1
                    draw_mesh_entry(entry, displayed_count)
                end
            end
        end

        if has_children then
            for _, child_node in ipairs(node.children) do
                displayed_count, matched_count = draw_hierarchy_node(
                    child_node,
                    normalized_search,
                    displayed_count,
                    matched_count
                )
            end
        end

        imgui.tree_pop()
    end

    return displayed_count, matched_count
end

local function draw_ui()
    if not imgui.tree_node(MOD_NAME) then
        return
    end

    imgui.text("Version: " .. MOD_VERSION)
    imgui.separator()

    imgui.text("REFramework connection: Active")
    imgui.text("Mesh Controller: Development")

    imgui.separator()

    if imgui.button("Scan Player Components") then
        scan_player()
    end

    imgui.text("Scan status: " .. scan_status)
    imgui.text("GameObjects: " .. tostring(scan_count))
    imgui.text("Components: " .. tostring(component_count))
    imgui.text("Mesh candidates: " .. tostring(candidate_count))
    imgui.text("Exact via.render.Mesh objects: " .. tostring(mesh_count))
    imgui.text("Hierarchy nodes: " .. tostring(hierarchy_node_count))

    imgui.separator()

    imgui.text("Mesh Explorer - Hierarchy")
    imgui.text("Exact via.render.Mesh objects: " .. tostring(#mesh_objects))
    imgui.text("Search by object name or hierarchy path:")

    local search_changed, search_value = imgui.input_text(
        "##mesh_search",
        mesh_search_text
    )

    if search_changed then
        mesh_search_text = search_value
    end

    if #mesh_objects == 0 then
        imgui.text("No meshes found. Run Scan Player Components.")
    else
        local normalized_search = string.lower(mesh_search_text)
        local displayed_count = 0
        local matched_count = 0
        for _, root_node in ipairs(hierarchy_roots) do
            matched_count = matched_count + count_matching_meshes(root_node, normalized_search)
        end

        for _, root_node in ipairs(hierarchy_roots) do
            displayed_count, matched_count = draw_hierarchy_node(
                root_node,
                normalized_search,
                displayed_count,
                matched_count
            )
        end

        if matched_count == 0 then
            imgui.text("No meshes match the search.")
        elseif matched_count > MAX_UI_RESULTS then
            imgui.text(
                "Found "
                .. tostring(matched_count)
                .. " matching meshes. UI limit: "
                .. tostring(MAX_UI_RESULTS)
                .. ". Expand hierarchy nodes to inspect them."
            )
        else
            imgui.text("Matching meshes: " .. tostring(matched_count))
        end
    end

    imgui.separator()

    local changed, new_value = imgui.checkbox(
        "Show debug information",
        show_debug_info
    )

    if changed then
        show_debug_info = new_value
    end

    if show_debug_info then
        imgui.separator()

        imgui.text("Log file: " .. LOG_FILE)
        imgui.text("Log status: " .. (log_ready and "Active" or "Failed"))

        imgui.separator()
        imgui.text("Component Results")

        local display_count = math.min(
            #scan_results,
            MAX_UI_RESULTS
        )

        for i = 1, display_count do
            local result = scan_results[i]

            local marker = result.candidate and " [CANDIDATE]" or ""

            imgui.text(
                result.object_name
                .. " / "
                .. result.type_name
                .. marker
            )
        end

        if #scan_results > MAX_UI_RESULTS then
            imgui.text(
                "..."
                .. tostring(#scan_results - MAX_UI_RESULTS)
                .. " more components. Check the log."
            )
        end
    end

    imgui.tree_pop()
end

-- ========================================
-- REFramework Hooks
-- ========================================

re.on_draw_ui(function()
    draw_ui()
end)

re.on_frame(function()
    if not is_initialized then
        write_log("Mod loaded successfully.")
        is_initialized = true
    end
end)
