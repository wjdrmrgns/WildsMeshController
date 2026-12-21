
-- Wilds Mesh Controller
-- Prototype 0.1.0

local MOD_NAME = "Wilds Mesh Controller"
local MOD_VERSION = "0.1.0"

local is_initialized = false
local show_debug_info = true

local function draw_ui()
    if not imgui.tree_node(MOD_NAME) then
        return
    end

    imgui.text("Version: " .. MOD_VERSION)
    imgui.separator()

    imgui.text("REFramework connection: Active")
    imgui.text("Mesh Controller: Development")

    imgui.separator()

    show_debug_info = imgui.checkbox(
        "Show debug information",
        show_debug_info
    )

    if show_debug_info then
        imgui.text("Prototype loaded successfully.")
        imgui.text("Mesh scanning: Not implemented")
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
