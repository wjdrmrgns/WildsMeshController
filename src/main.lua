
-- Wilds Mesh Controller
-- Prototype 0.2.1

local MOD_NAME = "Wilds Mesh Controller"
local MOD_VERSION = "0.2.1"

local is_initialized = false
local show_debug_info = true

local scan_results = {}
local scan_status = "Not scanned"
local scan_count = 0

local MAX_SCAN_DEPTH = 32
local MAX_SCAN_OBJECTS = 500
local MAX_UI_RESULTS = 80

-- ========================================
-- Debug Log System
-- ========================================

local LOG_FILE = "WildsMeshController_debug.log"
local log_buffer = ""
local log_ready = false

local function write_log(message)
    message = tostring(message)

    log.info("[WMC] " .. message)

    log_buffer = log_buffer .. message .. "\n"

    local success, error_message = pcall(function()
        fs.write(LOG_FILE, log_buffer)
    end)

    if not success then
        log.error(
            "[WMC] Failed to write log: "
            .. tostring(error_message)
        )
    else
        log_ready = true
    end
end

-- 새 실행 시 로그 초기화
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
        log.error(
            "[WMC] Log initialization failed: "
            .. tostring(error_message)
        )
    end
end

initialize_log()

-- ========================================
-- Safe Method Call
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

-- ========================================
-- Object Information
-- ========================================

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

local function get_object_name(transform)
    local game_object = safe_call(
        transform,
        "get_GameObject"
    )

    if game_object == nil then
        return "[No GameObject]"
    end

    local name = safe_call(
        game_object,
        "get_Name"
    )

    if name == nil then
        name = "[Unknown Name]"
    end

    return tostring(name)
end

-- ========================================
-- GameObject Hierarchy Scan
-- ========================================

local function scan_children(parent_transform, depth)
    if parent_transform == nil then
        return
    end

    if depth > MAX_SCAN_DEPTH then
        return
    end

    local child = safe_call(
        parent_transform,
        "get_Child"
    )

    while child ~= nil do
        if scan_count >= MAX_SCAN_OBJECTS then
            scan_status = "Scan limit reached"
            return
        end

        scan_count = scan_count + 1

        local name = get_object_name(child)
        local type_name = get_type_name(child)

        local result = {
            name = name,
            type_name = type_name,
            depth = depth
        }

        table.insert(scan_results, result)

        write_log(
            string.rep("  ", depth)
            .. name
            .. " ["
            .. type_name
            .. "]"
        )

        -- 하위 오브젝트 탐색
        scan_children(child, depth + 1)

        -- 다음 형제 오브젝트
        child = safe_call(
            child,
            "get_Next"
        )
    end
end

-- ========================================
-- Player Scan
-- ========================================

local function scan_player()
    scan_results = {}
    scan_count = 0
    scan_status = "Scanning..."

    write_log("")
    write_log("================================")
    write_log("Player scan started.")

    local success, error_message = pcall(function()

        -- PlayerManager
        local player_manager =
            sdk.get_managed_singleton("app.PlayerManager")

        if player_manager == nil then
            scan_status = "PlayerManager not found"
            return
        end

        -- Master Player
        local master_player =
            safe_call(
                player_manager,
                "getMasterPlayer"
            )

        if master_player == nil then
            scan_status = "MasterPlayer not found"
            return
        end

        -- Player GameObject
        local player_object =
            safe_call(
                master_player,
                "get_Object"
            )

        if player_object == nil then
            scan_status = "Player Object not found"
            return
        end

        -- Player Transform
        local player_transform =
            safe_call(
                player_object,
                "get_Transform"
            )

        if player_transform == nil then
            scan_status = "Player Transform not found"
            return
        end

        scan_status = "Scanning hierarchy..."

        write_log(
            "Player type: "
            .. get_type_name(master_player)
        )

        write_log("Player object found.")
        write_log("Starting hierarchy scan.")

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

    write_log(
        "Objects found: "
        .. tostring(scan_count)
    )

    write_log("Player scan finished.")
    write_log("================================")
end

-- ========================================
-- User Interface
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

    if imgui.button("Scan Player Objects") then
        scan_player()
    end

    imgui.text("Scan status: " .. scan_status)
    imgui.text("Objects found: " .. tostring(scan_count))

    imgui.separator()

    -- Checkbox
    local changed, new_value = imgui.checkbox(
        "Show debug information",
        show_debug_info
    )

    if changed then
        show_debug_info = new_value
    end

    if show_debug_info then
        imgui.separator()

        imgui.text("Debug information")
        imgui.text("Log file: " .. LOG_FILE)

        if log_ready then
            imgui.text("Log status: Active")
        else
            imgui.text("Log status: Failed")
        end

        imgui.separator()
        imgui.text("Scan Results")

        local display_count = math.min(
            #scan_results,
            MAX_UI_RESULTS
        )

        for i = 1, display_count do
            local result = scan_results[i]

            local indent = string.rep(
                "  ",
                result.depth
            )

            imgui.text(
                indent
                .. result.name
                .. " ["
                .. result.type_name
                .. "]"
            )
        end

        if #scan_results > MAX_UI_RESULTS then
            imgui.text(
                "..."
                .. tostring(
                    #scan_results - MAX_UI_RESULTS
                )
                .. " more objects. Check the log."
            )
        end
    end

    imgui.tree_pop()
end

-- ========================================
-- REFramework Callbacks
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
