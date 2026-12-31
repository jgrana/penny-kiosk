local settings = require "settings"
local window = require "window"
settings.set_setting("webview.enable_write_console_messages_to_stdout", true)
window.add_signal("init", function(w) w.win.fullscreen = true end)
