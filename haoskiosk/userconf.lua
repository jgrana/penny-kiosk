--[=[
Add-on: HAOS Kiosk Display (haoskiosk)
File: userconf.lua for HA minimal browser run on server
Version: 1.3.2
Copyright Jeff Kosowsky
Date: April 2026

Code does the following:
    - Sets browser window to fullscreen
    - Sets zooms level to value of $ZOOM_LEVEL (default 100%)
    - Sets new tab and window default to blank page (about:blank)
    - Loads every URL in 'passthrough' mode so that you can type text as needed without triggering browser commands
    - Auto login to Home Assistant using $HA_USERNAME and $HA_PASSWORD
    - Redefines key to return to normal mode (used for commands) from 'passthrough' mode to: 'Ctl+Alt+Esc'
      (rather than just 'Esc') to prevent unintended  returns to normal mode and activation of unwanted commands
    - Adds <Ctrl-r> binding to reload browser screen (all modes)
    - Adds <Ctrl-Left> and <Ctrl-Right> bindings, to move backwards and forwards respectively in the browser history
    - Adds <Ctrl-Alt-Left> and <Ctrl-Alt-Right> bindings to move to previous and next tabs respectively
    - Note <Ctrl-Alt-Shift-Left> and <Ctrl-Alt-Shift-Right> bindings move to previous and next windows (but defined in Openbox window manager bindings, not here
    - Adds <Ctrl-Alt-t> and <Ctrl-Alt-Shift-t> for new and close tab respectively
    - Adds <Ctrl-Alt-w> for new and close window
    - Prevent printing of '--PASS THROUGH--' status line when in 'passthrough' mode
    - Set up periodic browser refresh every $BROWSWER_REFRESH seconds (disabled if 0)
      NOTE: Original method injected JS to refresh page, now using native luakit view:reload command for more robustness
            Also, every HARD_RELOAD_FREQ refreshes, we also fully refresh the cash
      NOTE: this is important since console messages overwrite dashboards
    - Kill current luakit and restart if any page fails to reload MAX_LOAD_FAILURES in a row
    - Allows for configurable browser $ZOOM_LEVEL
    - Set theme based on $HA_THEME.
      If no theme is set (or if set to '{}' or 'Home Assistant') then the default theme is used with light or dark depending on the value of $DARK_MODE
      Similarly, if the theme has both light and dark modes, then the value of $DARK_MODE determines the underlying mode.
      If theme is set to '{"dark":true} or {"dark":false} then the default theme is dark or light respectively, regardless of the value of $DARK_MODE
    - Set Home Assistant sidebar visibility using $HA_SIDEBAR environment variables
    - Set 'browser_mod-browser-id' to fixed value 'haos_kiosk'
    - Penny: set 'view_assist_browser_id' to fixed value 'va-haos_kiosk'
    - If using onscreen keyboard, hide keyboard after page (re)load
    - Prevent session restore by overloading 'session.restore
]=]

-- -----------------------------------------------------------------------
-- Load required Luakit modules
local window = require "window"
local webview = require "webview"
local settings = require "settings"
local modes = package.loaded["modes"]

-- -----------------------------------------------------------------------
-- Configurable variables
local new_escape_key = "<Control-Mod1-Escape>" -- Ctl+Alt+Esc
local HARD_RELOAD_FREQ = 10  -- Frequency of fully reloading cache when refreshing page
local MAX_LOAD_FAILURES = 5  -- Maximum number of consecutive page (re)load failures per view before restarting luakit


-- Load in environment variables to configure options
local defaults = {
    HA_USERNAME = "",
    HA_PASSWORD = "",
    HA_URL = "http://localhost:8123",
    DARK_MODE = true,
    HA_SIDEBAR = "",
    HA_THEME = "",

    LOGIN_DELAY = 1,
    ZOOM_LEVEL = 100,
    BROWSER_REFRESH = 600,
                        }
local username = os.getenv("HA_USERNAME") or defaults.HA_USERNAME
local password = os.getenv("HA_PASSWORD") or defaults.HA_PASSWORD

local ha_url = os.getenv("HA_URL") or defaults.HA_URL  -- Starting URL
if not ha_url:match("^https?://[%w%.%-%%:]+[/%?%#]?[/%w%.%-%?%#%=%%]*$") then
    msg.warn("Invalid HA_URL value: '%s'; defaulting to %s", os.getenv("HA_URL") or "", defaults.HA_URL)
    ha_url = defaults.HA_URL
end
ha_url = string.gsub(ha_url, "/+$", "") -- Strip trailing '/'
local ha_url_base = ha_url:match("^(https?://[%w%.%-%%:]+)") or ha_url
ha_url_base = string.gsub(ha_url_base, "/+$", "") -- Strip trailing '/'

local raw_dark_mode = os.getenv("DARK_MODE")
if raw_dark_mode == nil then
    dark_mode = defaults.DARK_MODE
else
    dark_mode = raw_dark_mode:lower()
    if dark_mode == "true" then
        dark_mode = true
    elseif dark_mode == "false" then
        dark_mode = false
    else
       dark_mode = defaults.DARK_MODE
    end
end

local raw_sidebar = os.getenv("HA_SIDEBAR") or defaults.HA_SIDEBAR -- Valid entries: full (or ""), narrow, none,
local valid_sidebars = {
    full = '',
    none = '"always_hidden"',
    narrow = '"auto"',
    [""] = ''
}
local sidebar = valid_sidebars[(raw_sidebar or ""):lower()] or ''
if sidebar == '' and raw_sidebar ~= "" and raw_sidebar ~= defaults.HA_SIDEBAR then
    msg.warn("Invalid HA_SIDEBAR value: '%s'; defaulting to unset", raw_sidebar)
    sidebar = ''
end

local theme = os.getenv("HA_THEME") or "" -- Any installed theme name (e.g., "midnight", "google", "minimal"), or empty to not override
if theme ~= "" then
   local firstchar = theme:sub(1,1)
   if firstchar ~= '"' and firstchar ~= "'" and firstchar ~= '{' then
       theme = '"' .. theme .. '"' -- Wrap in quotes
   end
    msg.info("Forcing HA_THEME to: %s", theme)
end

local login_delay = tonumber(os.getenv("LOGIN_DELAY")) or defaults.LOGIN_DELAY -- Delay in seconds before auto-login
if login_delay <= 0 then
    msg.warn("Invalid LOGIN_DELAY value: '%s'; defaulting to %d", os.getenv("LOGIN_DELAY") or "", defaults.LOGIN_DELAY)
    login_delay = defaults.LOGIN_DELAY
end

local zoom_level = tonumber(os.getenv("ZOOM_LEVEL")) or defaults.ZOOM_LEVEL
if zoom_level <= 0 then
    msg.warn("Invalid ZOOM_LEVEL value: '%s'; defaulting to %d", os.getenv("ZOOM_LEVEL") or "", defaults.ZOOM_LEVEL)
    zoom_level = defaults.ZOOM_LEVEL
end

local browser_refresh = tonumber(os.getenv("BROWSER_REFRESH")) or defaults.BROWSER_REFRESH  -- Refresh interval in seconds
if browser_refresh < 0 then
    msg.warn("Invalid BROWSER_REFRESH value: '%s'; defaulting to %d", os.getenv("BROWSER_REFRESH") or "", defaults.BROWSER_REFRESH)
    browser_refresh = defaults.BROWSER_REFRESH
end

local onscreen_keyboard = os.getenv("ONSCREEN_KEYBOARD") == "true"
local wayland = (os.getenv("WAYLAND_DISPLAY") or "") ~= ""  -- Penny: see wayland.sh

msg.info("USERNAME=%s; URL=%s; DARK_MODE=%s; SIDEBAR=%s; THEME=%s; LOGIN_DELAY=%.1f, ZOOM_LEVEL=%d, BROWSER_REFRESH=%d,  ONSCREEN_KEYBOARD=%s",
    username, ha_url, tostring(dark_mode), sidebar, theme, login_delay, zoom_level, browser_refresh, tostring(onscreen_keyboard))

-- -----------------------------------------------------------------------
-- Forward console messages to stdout
settings.set_setting("webview.enable_write_console_messages_to_stdout", true)

-- Prefer Dark mode if set to true
settings.application.prefer_dark_mode = dark_mode

if wayland then window.methods.update_sbar_visibility = function(w) w.bar_layout.visible = false end end  -- Penny

-- Set window to fullscreen
window.add_signal("init", function(w)
    if wayland then  -- Penny: the only window there. Not "fullscreen", or it would cover the keyboard; so the browser's own bars go by hand
        w.bar_layout.visible = false
        w.tablist.visible = false
    else
        w.win.fullscreen = true
    end
end)

-- Set zoom level for windows (default 100%)
settings.webview.zoom_level = zoom_level

-- Set default new tab and window to blank page, rather than commercial luakit page
settings.window.home_page    = "about:blank"
settings.window.new_tab_page = "about:blank"

-- Prevent session restore by overloading 'session.restore'
local session = require "session"
session.restore = function()
    return nil
end

-- Force new URLs from new 'luakit' instances to launch in current/last active tab of first window
-- Note requires patch to /usr/share/luakit/lib/unique_instance.lua
local unique_instance = require "unique_instance"
unique_instance.open_link_in_current_tab  = true

-- -----------------------------------------------------------------------
-- Helper functions
local function single_quote_escape(str) -- Single quote strings before injection into JS
    if not str or str == "" then return str end
    str = str:gsub("\\", "\\\\")
    str = str:gsub("'", "\\'")
    str = str:gsub("\n", "\\n")
    str = str:gsub("\r", "\\r")
    return str
end

-- -----------------------------------------------------------------------
-- Per-view weak table to track last URL for refresh debugging/reset detection
local consecutive_load_failures = setmetatable({}, { __mode = "k" })  -- Weak keys per view to count consecutive reload failures

-- -----------------------------------------------------------------------
-- Penny: pages from the web
-- A link that opens a new window (a source in Penny's research) opens as a second tab over Home Assistant, which stays loaded
-- and listening in the first one. The page gets a bar with a way back. It closes when nobody touches it, or when Home Assistant's
-- page goes to "penny-home:" (the doorbell, a timer that is done).
local WEB_IDLE = 180   -- Seconds without a touch before Penny comes back
local WEB_ZOOM = 1.25  -- Pages are read standing up

local function is_web(view)  -- Anything but the first tab
    local w = webview.window(view)
    return w ~= nil and w.tabs:indexof(view) ~= nil and w.tabs:indexof(view) > 1
end

local function keyboard(show)  -- Wayland's keyboard listens to signals
    if onscreen_keyboard then luakit.spawn("pkill -" .. (show and "USR2" or "USR1") .. " wvkbd-mobintl") end
end

local function hide_keyboard()
    if wayland then
        keyboard(false)
    elseif onscreen_keyboard then
        luakit.spawn("dbus-send --type=method_call --dest=org.onboard.Onboard /org/onboard/Onboard/Keyboard org.onboard.Onboard.Keyboard.Hide")
    end
end

local function penny_home(w)
    if not w or w.tabs:count() < 2 then return end
    luakit.idle_add(function()  -- Never close a page from inside its own signal
        for i = w.tabs:count(), 2, -1 do w:close_tab(w.tabs[i], false) end
        w.tabs:switch(1)
        w:set_mode("passthrough")
        hide_keyboard()
        msg.info("Penny: back home")
        return false
    end)
end

-- A page from the web has no business with this house: not this device, not the home network, no special schemes.
local function web_may_open(uri)
    if uri:match("^about:") or uri:match("^data:") or uri:match("^blob:") then return true end
    local host = uri:lower():match("^https?://([^/%?#]+)")
    if not host then return false end
    host = host:gsub("^.*@", ""):gsub(":%d+$", "")
    if host:match("^%[") or not host:match("%.") or host:match("%.local$") or host:match("%.localhost$") or host:match("%.lan$")
       or host:match("^%d+$") or host:match("^127%.") or host:match("^10%.") or host:match("^192%.168%.") or host:match("^169%.254%.")
       or host:match("^0%.") then return false end
    local b = tonumber(host:match("^172%.(%d+)%.%d+%.%d+$"))
    return not (b and b >= 16 and b <= 31)
end

local web_bar = string.format([[
(function () {
    if (window.top !== window || document.getElementById('penny-bar')) return;
    var home = function () { location.href = 'penny-home:'; };
    var idle = 0;
    var poke = function () { clearTimeout(idle); idle = setTimeout(home, %d); };
    ['pointerdown', 'touchstart', 'keydown', 'wheel'].forEach(function (e) { window.addEventListener(e, poke, true); });
    window.addEventListener('scroll', poke, true);
    poke();
    // No zooming with two fingers and no browser menu on a resting finger, like on Penny's own screens.
    var no = function (e) { if (e.cancelable) e.preventDefault(); };
    window.addEventListener('contextmenu', no, true);
    ['touchstart', 'touchmove'].forEach(function (t) {
        window.addEventListener(t, function (e) { if (e.touches.length > 1) no(e); }, { capture: true, passive: false });
    });
    var make = function () {
        var host = document.createElement('div');
        host.id = 'penny-bar';
        host.style.cssText = 'all:initial;position:fixed;left:0;right:0;bottom:0;z-index:2147483647;display:block';
        var root = host.attachShadow({ mode: 'closed' });
        var bar = document.createElement('div');
        bar.style.cssText = 'display:flex;align-items:center;gap:12px;padding:10px 14px 12px;background:rgba(11,16,32,.96);border-top:1px solid rgba(255,255,255,.14);font:600 18px Inter,sans-serif;color:#eaf0ff;box-shadow:0 -8px 30px rgba(0,0,0,.35)';
        var button = function (text, blue, act) {
            var b = document.createElement('button');
            b.textContent = text;
            b.style.cssText = 'font:600 18px Inter,sans-serif;color:#fff;height:58px;padding:0 24px;border-radius:18px;white-space:nowrap;cursor:pointer;border:1px solid ' + (blue ? 'rgba(147,197,253,.42);background:#1d4ed8' : 'rgba(255,255,255,.12);background:rgba(255,255,255,.1)');
            b.addEventListener('click', function (e) { e.stopPropagation(); act(); }, true);
            bar.appendChild(b);
        };
        button('\u2039 Back to Penny', true, home);
        if (history.length > 1) button('Previous page', false, function () { history.back(); });
        var site = document.createElement('div');
        site.textContent = location.hostname.replace(/^www\./, '');
        site.style.cssText = 'flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;text-align:right;padding-right:8px;font:500 17px Inter,sans-serif;color:#94a3b8';
        bar.appendChild(site);
        root.appendChild(bar);
        document.documentElement.appendChild(host);
        document.documentElement.style.setProperty('padding-bottom', '96px', 'important');  // The last lines clear the bar
    };
    make();
    // Some pages rebuild themselves and throw it out.
    setInterval(function () { if (!document.getElementById('penny-bar')) make(); }, 1500);
})();
]], WEB_IDLE * 1000)

-- On Wayland nothing brings up the keyboard by itself: this tells when a text field is touched and left, in the page and in the pages
-- of the same house inside it (Beacon is one, in Home Assistant).
local keyboard_js = [[
(function () {
    if (window.top !== window || window.pennyKeyboard) return;
    window.pennyKeyboard = true;
    var tell = function (what) {
        var f = document.createElement('iframe');  // Asks without the page itself going anywhere
        f.style.display = 'none';
        f.src = 'penny-keyboard:' + what;
        document.documentElement.appendChild(f);
        setTimeout(function () { f.remove(); }, 500);
    };
    var on = false, late = 0;
    var set = function (want) { if (want !== on) { on = want; tell(on ? 'show' : 'hide'); } };
    var typed = function (e) {
        var t = (e.composedPath && e.composedPath()[0]) || e.target;
        if (!t || !t.tagName || t.readOnly || t.disabled || t.inputMode === 'none') return false;
        if (t.isContentEditable || t.tagName === 'TEXTAREA') return true;
        return t.tagName === 'INPUT' && /^(text|search|email|url|tel|number|password)$/.test(t.type);
    };
    var watch = function (w) {
        try {
            if (w.pennyKeyboardOn) return;
            w.pennyKeyboardOn = true;
            // Touching the field again brings it back after it was put away
            ['focusin', 'click'].forEach(function (n) { w.document.addEventListener(n, function (e) { if (typed(e)) { clearTimeout(late); if (n === 'click') on = false; set(true); } }, true); });
            w.document.addEventListener('focusout', function () { clearTimeout(late); late = setTimeout(function () { set(false); }, 300); }, true);
        } catch (e) { /* a page of somebody else */ }
    };
    var frames = function (root, w) {
        watch(w);
        root.querySelectorAll('*').forEach(function (e) {
            if (e.shadowRoot) frames(e.shadowRoot, w);
            if (e.tagName === 'IFRAME') { try { if (e.contentWindow && e.contentDocument) watch(e.contentWindow); } catch (x) { /* not ours */ } }
        });
    };
    var look = function () { frames(document, window); };
    look();
    setInterval(look, 5000);
})();
]]

local web_file = [[<!doctype html><meta charset="utf-8"><title>A file</title><body style="margin:0;height:100vh;display:grid;place-content:center;
text-align:center;background:#0b1020;color:#eaf0ff;font:22px Inter,sans-serif"><h1 style="font:600 40px Fraunces,serif;margin:0 0 12px">This one is a file</h1>
<p style="margin:0;color:#94a3b8">The wall can't show it. Open it on a phone or a computer.</p></body>]]

webview.add_signal("init", function(view)
    local quiet = 0
    local watch = nil  -- For a page that never loads, or hangs: the bar's own clock doesn't run there
    local shown = false  -- Something has been on the screen in this tab

    local function start_watch(v)
        if watch then return end
        watch = timer { interval = 30000 }
        watch:add_signal("timeout", function()
            if not v.is_alive then
                if watch then watch:stop() end
                return
            end
            v:eval_js("!!document.getElementById('penny-bar')", {
                callback = function(ok) quiet = ok and 0 or quiet + 1 end,
                error_callback = function() quiet = quiet + 1 end,
            })
            if quiet >= 4 then penny_home(webview.window(v)) end
        end)
        watch:start()
    end

    view:add_signal("navigation-request", function(v, uri)
        local key = uri:match("^penny%-keyboard:(%a+)")
        if key then
            if wayland then keyboard(key == "show") end
            return false
        end
        if uri:match("^penny%-home:") then
            penny_home(webview.window(v))
            return false
        end
        if not is_web(v) then return end
        start_watch(v)
        if not web_may_open(uri) then
            msg.info("Penny: a web page may not open %s", uri)
            if not shown then penny_home(webview.window(v)) end  -- Don't leave an empty screen
            return false
        end
    end)

    view:add_signal("mime-type-decision", function(v, uri, mime)
        if not is_web(v) or not mime then return end
        if mime:match("^text/") or mime:match("^image/") or mime:match("html") or mime:match("xml") or mime:match("json") then return end
        if mime:match("^video/") or mime:match("^audio/") or mime == "" then return end
        msg.info("Penny: not a page: %s (%s)", uri, mime)
        luakit.idle_add(function()
            if v.is_alive then v:load_string(web_file, "about:blank") end
            return false
        end)
        return false
    end)

    view:add_signal("load-status", function(v, status)
        if not is_web(v) then return end
        start_watch(v)
        if status == "committed" or status == "finished" then
            shown = true
            webview.window(v):set_mode("passthrough")
            v.zoom_level = zoom_level / 100 * WEB_ZOOM
            v:eval_js(web_bar, { source = "penny_bar.js", no_return = true })
            if wayland then v:eval_js(keyboard_js, { source = "penny_keyboard.js", no_return = true }) end
        end
    end)

    view:add_signal("destroy", function() if watch then watch:stop() watch = nil end end)
end)

-- -----------------------------------------------------------------------

-- Auto-login to homeassistant (if on HA url) and set 'sidebar settings

local ha_settings_applied = setmetatable({}, { __mode = "k" }) -- Flag to track if HA settings have already been applied in this session

webview.add_signal("init", function(view)
    ha_settings_applied[view] = false  -- Set theme and sidebar settings once  per view

    -- Listen for page load status events
    view:add_signal("load-status", function(v, status)  -- Note do NOT used "load-finished" since doesn't handle redirects properly

        if is_web(v) then return end  -- Penny: none of this is for pages from the web

        -- Restart luakit if consecutive_load_failures > MAX_LOAD_FAILURES
        if status == "failed" then
            consecutive_load_failures[v] = (consecutive_load_failures[v] or 0) + 1

            if consecutive_load_failures[v] < MAX_LOAD_FAILURES then
                msg.warn("Page load failed (%d/%d): %s", consecutive_load_failures[v], MAX_LOAD_FAILURES, v.uri or "unknown")
             else
                local ffi = require("ffi")
                ffi.cdef("int getpid(void);")
                local luakit_pid = ffi.C.getpid()

                local url = v.uri or ha_url
                msg.error("RESTARTING Luakit (PID=%d) after %d page load failures: %s", luakit_pid, MAX_LOAD_FAILURES, url)
                -- Send kill signal to current luakit pid, wait to complete kill, wait for dbus to fully disconnect, remove /tmp ipc file, launch new luakit, echo PID
                local cmd = string.format([[
                  (kill %d;
                   while kill -0 %d 2>/dev/null; do sleep 0.1; done;
                   sleep 2;
                   rm -f /tmp/luakit-%d-* 2>/dev/null;
                   luakit '%s' &
                   echo "New Luakit PID=$!") &
                ]], luakit_pid, luakit_pid, luakit_pid, url)
                os.execute(cmd)
            end

        elseif status ~= "finished" then return end  -- Only proceed when the page is fully loaded
            consecutive_load_failures[v] = 0  -- Reset consecutive load failures counter

         -- Print RSS  memory consumption
        local mem_file = io.open("/proc/self/statm", "r")
        local rss_mb = "NA"
        if mem_file then
            local rss_pages = tonumber(mem_file:read("*a"):match("%S+%s+(%S+)"))
            mem_file:close()
            if rss_pages then
                rss_mb = math.floor(rss_pages * 4 / 1024)  -- Approximate MB (page size ~4kB on most systems)
            end
        end
        msg.info("URL: %s (RSS: %s MB)", v.uri, rss_mb) -- DEBUG

        -- Hide onscreen keyboard (if enabled) after page (re)load
        -- NOTE: this is needed since 'onboard' doesn't always hide keyboard unless focus explicitly lost
        if onscreen_keyboard then
            msg.info("Hiding onscreen keyboard...")
            hide_keyboard()
        end

        if wayland then v:eval_js(keyboard_js, { source = "penny_keyboard.js", no_return = true }) end

        -- Force passthrough mode on every page load so don't inadvertently type commands in kiosk
        webview.window(v):set_mode("passthrough")

        -- Set up auto-login for Home Assistant
        -- Check if current URL matches the Home Assistant auth page
        if v.uri:match("^" .. ha_url_base .. "/auth/authorize%?response_type=code") then
            msg.info("Authorizing: %s", v.uri) -- DEBUG
            -- JavaScript to auto-fill and submit the login form
            local js_auto_login = string.format([[
                setTimeout(function() {
                    try {
                        // 2026.4+ working version uses shadowRoot; preserve backward-compatibility
                        const haInputs = document.querySelectorAll('ha-input');
                        const usernameField = haInputs[0]?.shadowRoot?.querySelector('wa-input')?.shadowRoot?.querySelector('input[autocomplete="username"]')
                            || document.querySelector('input[autocomplete="username"]');
                        const passwordField = haInputs[1]?.shadowRoot?.querySelector('wa-input')?.shadowRoot?.querySelector('input[autocomplete="current-password"]')
                            || document.querySelector('input[autocomplete="current-password"]');
                        const haCheckbox = document.querySelector('ha-checkbox');
                        const submitButton = document.querySelector('ha-button');

                        if (usernameField && passwordField) {  // Note post 2026.4 requires 'change' event oo
                            usernameField.value = '%s';
                            usernameField.dispatchEvent(new Event('input', { bubbles: true }));
                            usernameField.dispatchEvent(new Event('change', { bubbles: true }));

                            passwordField.value = '%s';
                            passwordField.dispatchEvent(new Event('input', { bubbles: true }));
                            passwordField.dispatchEvent(new Event('change', { bubbles: true }));

                            console.log('Auto-login: fields filled + events dispatched');
                        } else {
                            console.log('Auto-login failed: missing elements', {
                                username: !!usernameField,
                                password: !!passwordField,
                                submit: !!submitButton
                            });
                        }

                        if (haCheckbox) {
                            haCheckbox.setAttribute('checked', '');
                            haCheckbox.dispatchEvent(new Event('change', { bubbles: true }));
                        }

                        if (submitButton) submitButton.click();
                    } catch(e) { console.warn('Auto-login JS error:', e); }
                }, %d);
            ]], single_quote_escape(username), single_quote_escape(password), login_delay * 1000)

            msg.info("Logging in: (username: %s): %s", username, v.uri) -- DEBUG
            v:eval_js(js_auto_login, { source = "auto_login.js", no_return = true })  -- Execute the login script
        end

        -- Set Home Assistant theme and sidebar visibility after dashboard load
        if not ha_settings_applied[v] -- Check if not set yet and current URL starts with ha_url but not an auth page
           and (v.uri .. "/"):match("^" .. ha_url_base .. "/") -- Note ha_url was stripped of trailing slashes
           and not v.uri:match("^" .. ha_url_base .. "/auth/") then

            local js_settings = string.format([[
                try {
                    // Set browser_mod browser ID to "haos_kiosk"
                    localStorage.setItem('browser_mod-browser-id', 'haos_kiosk');

                    // Penny: pin the View Assist browser ID too. View Assist makes a random ID
                    // and keeps it in localStorage, which this kiosk loses on restart, so the
                    // wall screen would show up as a new display every time. If View Assist
                    // already picked a random ID for this load, switch it and reload once.
                    if (localStorage.getItem('view_assist_browser_id') !== 'va-haos_kiosk') {
                        localStorage.setItem('view_assist_browser_id', 'va-haos_kiosk');
                        setTimeout(() => location.reload(), 500);
                    }

                    // Set sidebar visibility
                    const sidebar = '%s';
                    const currentSidebar = localStorage.getItem('dockedSidebar') || '';

                    if (sidebar !== currentSidebar) {
                        if (sidebar !== "") {
                            localStorage.setItem('dockedSidebar', sidebar);
                        } else {
                            localStorage.removeItem('dockedSidebar');
                        }
                    }

                    // Set theme if specified
                    const theme = '%s';
                    const currentTheme = localStorage.getItem('selectedTheme') || '';

                    if (theme !== currentTheme) {
                        if (theme !== "") {
                            localStorage.setItem('selectedTheme', theme);
                        } else {
                            localStorage.removeItem('selectedTheme');
                        }
                    }
//                    console.log("Setting sidebar: " + currentSidebar + " -> " + sidebar + " [Result=" + localStorage.getItem('dockedSidebar') +
//		                "]; theme: " + currentTheme + " -> " + theme + " [Result=" + localStorage.getItem('selectedTheme') + "]"); // DEBUG

//                  localStorage.setItem('DebugLog', "Setting sidebar: " + currentSidebar + " -> " + sidebar + " [Result=" + localStorage.getItem('dockedSidebar') +
//		                                     "]; theme: " + currentTheme + " -> " + theme + "[Result=" + localStorage.getItem('selectedTheme') + "]"); // DEBUG
                } catch (err) {
                    console.error(err);
                    console.log("FAILED to set: Sidebar: " + sidebar + "  Theme: " + theme + " [" + err + "]"); // DEBUG
                    localStorage.setItem('DebugLog', "FAILED to set: Sidebar: " + sidebar + "  Theme: " + theme); // DEBUG
                }
            ]], single_quote_escape(sidebar), single_quote_escape(theme))

            v:eval_js(js_settings, { source = "ha_settings.js", no_return = true })
            msg.info("Applying HA settings on dashboard %s: theme=%s sidebar=%s", v.uri, theme, sidebar) -- DEBUG

            ha_settings_applied[v] = true   -- Mark in Lua session as settings applied
        end

        -- Suppress known harmless unhandled promise rejections in kiosk environment
        --   - Service worker / script load failures during reloads
        --   - View transition errors when monitor/document is hidden (common when screen off)
        -- Prevents page aborts/504s while keeping real errors visible
        local js_suppress_errors = [[
            window.addEventListener('unhandledrejection', function(e) {
                const reason = e.reason;
                let suppress = false;

                if (reason) {
                    const msg = typeof reason.message === 'string' ? reason.message : '';
                    const name = (reason.name || '').toLowerCase();

                    if (msg.includes('sw-modern.js') ||
                        msg.includes('load failed') ||
                        msg.includes('service worker') ||
                        name === 'invalidstateerror' &&
                            (msg.includes('document visibility state is hidden') ||
                             msg.includes('view transition')) ||
                        reason === '[object Object]' ||
                        msg === '' ||                    // Empty message common in HA reconnect bugs
                        typeof reason === 'object') {    // Catch generic objects
                        suppress = true;
                    }
                }

                if (suppress) {
                    console.warn('Suppressed known kiosk-safe unhandled rejection:', reason);
                    e.preventDefault(); // Prevent abort, potential load failure or error cascade
                }
            });
        ]]

        -- Inject suppress_errors script into the webview (once per load-finished)
        v:eval_js(js_suppress_errors, { source = "suppress_kiosk_errors.js", no_return = true })

        -- Add HA websocket recovery monitor and force reload if dead (common after reconnect failures)
        local js_ws_recovery = [[
            (function() {
                if (window.ha_ws_recovery_interval) return;  // Only once
                window.ha_ws_recovery_interval = setInterval(function() {
                    if (window.APP && window.APP.connection && !window.APP.connection.connected) {
                        console.warn('HA websocket dead >10s - forcing reload for recovery');
                        location.reload();
                    }
                }, 10000);  // Check every 10 seconds
            })();
        ]]

        -- Inject websocket recovery monitor script into the webview (once per load-finished)
        v:eval_js(js_ws_recovery, { source = "ws_recovery.js", no_return = true })

    end)

    -- If browser_refresh set, then refresh browser every browser_refresh seconds after page finished/loaded/reloaded
    if browser_refresh > 0 then

       -- Check page visibility and set per-view flag so can skip refreshing non-visible pages
        --[=[  COMMENT-OUT FOR NOW since kiosks typically have only a single visible page
        local page_visible = true  -- Per-view visibility (optimistic default to 'true')

        -- Inject JS on every load-finished
        view:add_signal("load-status", function(v, status)
            if status ~= "finished" then return end

            -- Evaluate document.visibilityState and update page_visible
            v:eval_js([[
                (function() {
                    return document.visibilityState;
                })();
            ]], {
                callback = function(state)
                    page_visible = (state == "visible")
                    msg.info("DEBUG: page visibility set to '%s': %s", state, v.uri) -- DEBUG
                end,
                error_callback = function(err)
                    msg.warn("ERROR: Couldn't determine page visibility: %s (%s)", v.uri, err)
                end,
            })
        end)
	]=]

	-- Refresh browser logic
        local refresh_timer = nil  -- Per-view refresh timer
        local hard_reload_count = 0
        local function reset_refresh_timer()
            if not view.uri or view.uri == "about:blank" then return end -- Invalid or blank URL
            if is_web(view) then return end  -- Penny: only Home Assistant's own page is refreshed

            if refresh_timer then  -- Refresh existing timer
                msg.info("Restarting refresh timer (%ds): %s", browser_refresh, view.uri)
		refresh_timer:stop()   -- Stop current countdown
		refresh_timer:start()  -- Restart from full interval
            else  -- Initialize new timer
                msg.info("Initializing refresh timer (%ds): %s", browser_refresh, view.uri)
                refresh_timer = timer { interval = browser_refresh * 1000 }
                refresh_timer:add_signal("timeout", function(t)
                    if not view.is_alive then
                        msg.info("DEBUG: Skipping reload - webview not alive [shouldn't happen]")
                        return
                    end

		    if not view.uri or view.uri == "about:blank" then return end

		    --[=[ COMMENT-OUT if not testing visibility
		    if not page_visible then
		        msg.info("Skipping reload - page not visible")
			return
                    end
		    ]=]

                    local function reload()
                        if not view.is_alive then return end
                        hard_reload_count = hard_reload_count + 1
                        local bypass_cache = (hard_reload_count % HARD_RELOAD_FREQ == 0)  -- Hard reload  every 10th
                        msg.info("RELOADING%s: %s", bypass_cache and " [HARD]" or "", view.uri)
                        view:reload(bypass_cache)
                    end
                    -- Penny: not while somebody is using it (a recipe open, a timer panel, Penny talking). The page says so itself.
                    view:eval_js("(function(){try{return !!(window.pennyHold&&window.pennyHold())}catch(e){return false}})()", {
                        callback = function(hold)
                            if hold then msg.info("Penny: in use, not reloading now") else reload() end
                        end,
                        error_callback = reload,
                    })
                end)
                refresh_timer:start()
            end
        end

        -- Initial set refresh timer (in case already loaded)
        reset_refresh_timer()

        -- Start/restart on finished loads when URI is valid
        view:add_signal("load-status", function(v, status)
            if status ~= "finished" then return end
	    reset_refresh_timer()
        end)

        -- Also on manual reloads
        view:add_signal("reload", function()
            reset_refresh_timer()
        end)

        -- *** CLEANUP: Stop and delete refresh timer when this webview is destroyed ***
        view:add_signal("destroy", function()
            if refresh_timer then
                msg.info("DEBUG: Webview destroyed - stopping and discarding refresh timer")
                refresh_timer:stop()
                refresh_timer = nil  -- Allow garbage collection
            end
        end)

    end
end)
-- -----------------------------------------------------------------------
-- Tab and Window functions


-- Close window unless last window (to avoid quitting luakit)
local function close_win_not_last(w)
    if #luakit.windows > 1 then
        w:close_win()
    else
        msg.warn("WARNING: This is the last window — not closing.")
    end
end

-- -----------------------------------------------------------------------
-- Redefine <Esc> to 'new_escape_key' (e.g., Ctl+Alt+Esc>) to exit current mode and enter normal mode
--
modes.remove_binds({"passthrough"}, {"<Escape>"})

modes.add_binds("all", {   -- Add to all modes (note  modes other than 'passhtrough' still accept Escape too)
    {new_escape_key, "Switch to normal mode", function(w)
        w:set_prompt()
        w:set_mode() -- Use this if not redefining 'default_mode' since defaults to "normal"
     end },
})

-- Clear the command line when entering passthrough instead of typing '-- PASS THROUGH --'
modes.get_modes()["passthrough"].enter = function(w)
    w:set_prompt()            -- Clear the command line prompt
    w:set_input()             -- Activate the input field (e.g., URL bar or form)
    w.view.can_focus = true   -- Ensure the webview can receive focus
    w.view:focus()            -- Focus the webview for keyboard input
end

-- -----------------------------------------------------------------------
modes.add_binds("all", {
    -- Browser history and reload
    { "<Control-r>",                    "Reload page",                          function(w) w:reload() end },
    { "<Control-Left>",                 "Go back in the browser history",       function(w, m) w:back(m.count) end },
    { "<Control-Right>",                "Go forward in the browser history",    function(w, m) w:forward(m.count) end },

    -- New/Close tab and window
    { "<Control-Mod1-t>",               "Open new tab",                         function(w) w:new_tab() end },
    { "<Control-Mod1-Shift-t>",         "Close current tab",                    function(w) w:close_tab() end },
    { "<Control-Mod1-w>",               "Open new window",                      function() window.new() end },
--    { "<Control-Mod1-Shift-w>",         "Close current window",                 function(w) w:close_win() end },
    { "<Control-Mod1-Shift-w>",         "Close current window",                 function(w) close_win_not_last(w) end },

    -- Tab navigation
    { "<Control-Mod1-Left>",            "Go to previous tab",                  function(w) w:prev_tab() end },
    { "<Control-Mod1-Right>",           "Go to next tab",                      function(w) w:next_tab() end },

    -- Window navigation (Use Window manager bindings)
    -- Ctrl+Alt+Shift+Left (or Shift+Alt+Tab) for "Go to previous window"
    -- Ctrl+Alt+Sift+Right (or Alt+Tab) for "Go to next window"
})

-- -----------------------------------------------------------------------
