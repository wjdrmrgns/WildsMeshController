
local MOD_NAME = "Wilds Mesh Controller"
local MOD_VERSION = "0.4.0"

local is_initialized = false
local show_debug_info = true

local scan_results = {}
local mesh_objects = {}
local scan_status = "Not scanned"
local scan_count = 0
local component_count = 0
local candidate_count = 0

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
-- Component Scanner
-- ========================================

local function scan_components(game_object, object_name, depth)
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

            -- Only collect the actual render mesh component.
            if type_name == "via.render.Mesh" then
                table.insert(mesh_objects, {
                    object_name = object_name,
                    game_object = game_object,
                    mesh = component,
                    last_command = "None"
                })

                write_log(
                    "[MESH] Registered: "
                    .. object_name
                    .. " (via.render.Mesh)"
                )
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

local function scan_children(parent_transform, depth)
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

        scan_components(game_object, name, depth)

        scan_children(child, depth + 1)

        child = safe_call(child, "get_Next")
    end
end

-- ========================================
-- Mesh Visibility
-- ========================================

local function set_mesh_draw_state(mesh_entry, visible)
    if mesh_entry == nil or mesh_entry.game_object == nil then
        write_log("[MESH] Visibility command failed: invalid GameObject.")
        return
    end

    local command_name = visible and "Show" or "Hide"

    local success, error_message = pcall(function()
        mesh_entry.game_object:call("set_DrawSelf", visible)
    end)

    if success then
        mesh_entry.last_command = command_name
        write_log(
            "[MESH] "
            .. command_name
            .. " command invoked: "
            .. mesh_entry.object_name
            .. " / set_DrawSelf("
            .. tostring(visible)
            .. ")"
        )
    else
        mesh_entry.last_command = "Failed"
        write_log(
            "[MESH] "
            .. command_name
            .. " command failed: "
            .. mesh_entry.object_name
            .. " / "
            .. tostring(error_message)
        )
    end
end

-- ========================================
-- Player Scanner
-- ========================================

local function scan_player()
    scan_results = {}
    mesh_objects = {}
    scan_count = 0
    component_count = 0
    candidate_count = 0

    scan_status = "Scanning..."

    write_log("")
    write_log("================================")
    write_log("Component diagnostic scan started.")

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

        scan_children(player_transform, 1)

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
    write_log("Exact render meshes: " .. tostring(#mesh_objects))
    write_log("Component diagnostic scan finished.")
    write_log("================================")
end

-- ========================================
-- UI
-- ========================================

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

    imgui.separator()

    imgui.text("Mesh Explorer")
    imgui.text("Exact via.render.Mesh components: " .. tostring(#mesh_objects))

    if #mesh_objects == 0 then
        imgui.text("No meshes found. Scan the player first.")
    else
        local mesh_display_count = math.min(#mesh_objects, MAX_UI_RESULTS)

        for i = 1, mesh_display_count do
            local mesh_entry = mesh_objects[i]

            imgui.separator()
            imgui.text(
                tostring(i)
                .. ". "
                .. mesh_entry.object_name
            )

            if imgui.button("Hide##mesh_" .. tostring(i)) then
                set_mesh_draw_state(mesh_entry, false)
            end

            if imgui.button("Show##mesh_" .. tostring(i)) then
                set_mesh_draw_state(mesh_entry, true)
            end

            imgui.text("Last command: " .. mesh_entry.last_command)
        end

        if #mesh_objects > MAX_UI_RESULTS then
            imgui.text(
                "..."
                .. tostring(#mesh_objects - MAX_UI_RESULTS)
                .. " more meshes. Check the log."
            )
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
