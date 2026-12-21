
-- Wilds Mesh Controller
-- Prototype 0.2.0

local MOD_NAME = "Wilds Mesh Controller"
local MOD_VERSION = "0.2.0"

local is_initialized = false
local show_debug_info = true

local scan_results = {}
local scan_status = "Not scanned"
local scan_count = 0

local MAX_SCAN_DEPTH = 32
local MAX_SCAN_OBJECTS = 500
local MAX_UI_RESULTS = 80

-- 안전한 메서드 호출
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

-- 오브젝트 타입 이름 가져오기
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

-- GameObject 이름 가져오기
local function get_object_name(transform)
    local game_object = safe_call(transform, "get_GameObject")

    if game_object == nil then
        return "[No GameObject]", nil
    end

    local name = safe_call(game_object, "get_Name")

    if name == nil then
        name = "[Unknown Name]"
    end

    return tostring(name), game_object
end

-- 자식 Transform 탐색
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

        local name, game_object = get_object_name(child)
        local type_name = get_type_name(child)

        local result = {
            name = name,
            type_name = type_name,
            depth = depth
        }

        table.insert(scan_results, result)

        -- 로그 출력
        log.info(
            string.rep("  ", depth)
            .. name
            .. " [" .. type_name .. "]"
        )

        -- 하위 오브젝트 탐색
        scan_children(child, depth + 1)

        -- 다음 형제 오브젝트
        child = safe_call(child, "get_Next")
    end
end

-- 플레이어 탐색
local function scan_player()
    scan_results = {}
    scan_count = 0
    scan_status = "Scanning..."

    log.info("================================")
    log.info(MOD_NAME .. ": Player scan started.")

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
            safe_call(player_manager, "getMasterPlayer")

        if master_player == nil then
            scan_status = "MasterPlayer not found"
            return
        end

        -- Player GameObject
        local player_object =
            safe_call(master_player, "get_Object")

        if player_object == nil then
            scan_status = "Player Object not found"
            return
        end

        -- Player Transform
        local player_transform =
            safe_call(player_object, "get_Transform")

        if player_transform == nil then
            scan_status = "Player Transform not found"
            return
        end

        scan_status = "Scanning hierarchy..."

        log.info("Player object found.")
        log.info("Player type: " .. get_type_name(master_player))
        log.info("Starting hierarchy scan.")

        scan_children(player_transform, 1)

        if scan_status == "Scanning hierarchy..." then
            scan_status = "Scan completed"
        end
    end)

    if not success then
        scan_status = "Error: " .. tostring(error_message)
        log.error(MOD_NAME .. ": " .. scan_status)
    end

    log.info(
        MOD_NAME
        .. ": Scan finished. Objects: "
        .. tostring(scan_count)
    )

    log.info("================================")
end

-- UI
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

    show_debug_info = imgui.checkbox(
        "Show debug information",
        show_debug_info
    )

    if show_debug_info then
        imgui.text("Prototype loaded successfully.")
        imgui.text("Player hierarchy scanner: Enabled")

        imgui.separator()
        imgui.text("Scan Results")

        local display_count = math.min(
            #scan_results,
            MAX_UI_RESULTS
        )

        for i = 1, display_count do
            local result = scan_results[i]

            local indent = string.rep("  ", result.depth)

            imgui.text(
                indent
                .. result.name
                .. " [" .. result.type_name .. "]"
            )
        end

        if #scan_results > MAX_UI_RESULTS then
            imgui.text(
                "..."
                .. tostring(#scan_results - MAX_UI_RESULTS)
                .. " more objects. Check the log."
            )
        end
    end

    imgui.tree_pop()
end

re.on_draw_ui(function()
    draw_ui()
end)

re.on_frame(function()
    if not is_initialized then
        log.info(MOD_NAME .. " loaded.")
        is_initialized = true
    end
end)
